import ErNoteDesign
import ErNoteKit
import Foundation

enum WorkspaceTab: Hashable, CaseIterable {
    case overview, chart, note

    var title: String {
        switch self {
        case .overview: Copy.Workspace.overview
        case .chart: Copy.Workspace.chart
        case .note: Copy.Workspace.note
        }
    }

    /// Each count is the number of entries that tab lists. Zero is not drawn: an empty tab says
    /// so itself.
    static func items(_ patient: PatientView) -> [SegmentItem<WorkspaceTab>] {
        allCases.map { tab in
            let count: Int
            switch tab {
            case .overview: count = 0
            case .chart: count = patient.objectiveItems.count + patient.dataReviewed.count + patient.context.count
            case .note: count = patient.sections.count
            }
            return SegmentItem(tab, title: tab.title, count: count > 0 ? count : nil,
                               resultUpdate: tab == .chart ? patient.resultUpdate : nil)
        }
    }
}

/// Reading a chart never selects it. Only a running recorder on a different visit needs a warning.
struct RecordingMismatch: Equatable {
    let recordingID: UUID
    let recordingLabel: String
    let viewedLabel: String
    let switchDisabledReason: String?

    var title: String { Copy.Workspace.recording(recordingLabel) }
    var message: String { Copy.Workspace.reading(viewedLabel) }
    var announcement: String { title + ". " + message }
    var pauseTitle: String { Copy.Workspace.pause(recordingLabel) }
    var switchTitle: String { Copy.Workspace.switchRecording(to: viewedLabel) }

    init?(_ patient: PatientView, in snapshot: DeviceSnapshot, capabilities: DeviceCapabilities) {
        guard let live = RecorderPresentation.current(snapshot), live.id != patient.id else { return nil }
        let rows = RosterRow.rows(snapshot)
        guard let viewed = rows.first(where: { $0.id == patient.id }) else { return nil }
        // Room labels can be reused. Distinguish identical labels by the same roster positions
        // the board uses for unnamed patients, never by exposing a visit identifier.
        func label(_ row: RosterRow) -> String {
            guard live.label.localizedCaseInsensitiveCompare(viewed.label) == .orderedSame,
                  let index = rows.firstIndex(where: { $0.id == row.id }) else { return row.label }
            return Copy.Workspace.distinguish(row.label, position: index + 1)
        }
        recordingID = live.id
        recordingLabel = label(live)
        viewedLabel = label(viewed)
        let recorder = RecorderPresentation(patient, in: snapshot, capabilities: capabilities)
        switchDisabledReason = WorkspaceActions.recordDisabledReason(recorder, patient, capabilities)
    }
}

/// What the dock draws from `WorkspaceActions`: the primary action, the next one that fits, and
/// every reason the clinician needs beside them.
struct WorkspaceDock: Equatable {
    let primary: WorkspaceActions.Item
    let secondary: WorkspaceActions.Item?
    let caption: String?
    /// The few words that stay beside the primary action at accessibility text sizes.
    let pinnedCaption: String?

    init(_ patient: PatientView, in snapshot: DeviceSnapshot, capabilities: DeviceCapabilities) {
        let actions = WorkspaceActions(patient, in: snapshot, capabilities: capabilities)
        self.init(primary: actions.primary, secondary: actions.others.first, for: patient, in: snapshot)
    }

    /// A dock of two chosen actions, with the workspace's caption rules. The record screen
    /// picks its own pair.
    init(primary: WorkspaceActions.Item, secondary: WorkspaceActions.Item?, for patient: PatientView, in snapshot: DeviceSnapshot) {
        self.primary = Self.withScreen(primary)
        self.secondary = secondary.map(Self.withScreen)
        let primary = self.primary, secondary = self.secondary

        // "Switch and record" stops someone else's recording, so the caption names them.
        let live = RecorderPresentation.current(snapshot).flatMap { $0.id == patient.id ? nil : $0.label }
        func notice(_ item: WorkspaceActions.Item?) -> String? {
            guard let item else { return nil }
            if let reason = item.disabledReason { return reason }
            return item.action == .record ? live.map(Copy.Action.stopsRecording) : nil
        }
        var lines = [String]()
        for line in [notice(primary), notice(secondary)].compactMap({ $0 }) where !lines.contains(line) {
            lines.append(line)
        }
        caption = lines.isEmpty ? nil : lines.joined(separator: " ")

        if let reason = primary.disabledReason {
            pinnedCaption = Self.short(reason, snapshot)
        } else {
            pinnedCaption = notice(primary) == nil ? nil : live.map(Copy.Action.pinnedStops)
        }
    }

    /// The rules name the right action before its screen exists. Until it does, the action says
    /// so instead of doing nothing: 5.7.6 signs, 5.7.7 copies and shares, 5.8 runs prompts.
    /// Generate MDM (5.7.2) has its screen; the MDM capability alone gates it.
    private static func withScreen(_ item: WorkspaceActions.Item) -> WorkspaceActions.Item {
        let missing: String
        switch item.action {
        case .sign: missing = Copy.Action.signingNotInBuild
        case .copyNote, .share: missing = Copy.Action.exportNotInBuild
        case .runPrompt: missing = Copy.Action.promptsNotInBuild
        case .record, .pause, .recover, .useSoloDictation, .switchPatient, .addData, .reviewDraft, .generateMDM:
            return item
        }
        return WorkspaceActions.Item(item.action, item.title, disabled: item.disabledReason ?? missing)
    }

    /// The disabled reason in a few words, for the pinned caption. The consent sheet shares it.
    static func short(_ reason: String, _ snapshot: DeviceSnapshot) -> String {
        switch reason {
        case Copy.Recorder.consentHint: return Copy.Action.pinnedConsent
        case Copy.Action.mdmRunning: return Copy.Action.pinnedMDMRunning
        case Copy.Action.mdmWaiting: return Copy.Action.pinnedMDMWaiting
        case Copy.Action.mdmNotInBuild, Copy.Action.signingNotInBuild, Copy.Action.exportNotInBuild,
             Copy.Recorder.unavailable(buildSupportsRecording: false):
            return Copy.Action.pinnedNotInBuild
        default:
            for row in RosterRow.rows(snapshot) {
                if reason == Copy.SwitchPatient.stopping(row.label) { return Copy.SwitchPatient.pinnedStopping(row.label) }
                if reason == Copy.SwitchPatient.recover(row.label) { return Copy.SwitchPatient.pinnedRecover(row.label) }
            }
            return reason
        }
    }
}

/// The Overview tab: what the note says so far, what the MDM has to work from, and the
/// recordings behind it.
struct OverviewPresentation {
    struct Tile: Identifiable, Equatable {
        let label: String
        let value: String
        var detail: String?
        /// Something to look at before generating. Drawn with a symbol, never color alone.
        var needsAttention = false
        /// The value itself is the gap, as in "Not set".
        var valueIsGap = false
        var id: String { label }
    }

    struct Encounter: Identifiable, Equatable {
        let id: String
        let number: UInt32
        let solo: Bool
        let startedAt: Date
        /// Nil while the encounter is open.
        let duration: String?
        /// Nil for an audio code this build does not know. Nothing is guessed for it.
        let status: EncounterStatusToken?
        /// Which note sections used it, or what is wrong with its audio.
        let summary: String?
    }

    struct Note: Equatable {
        let text: String?
        let source: String?
    }

    /// "3 changes since this draft" and what arrived, as the core listed it (2a).
    struct Changes: Equatable {
        enum Row: Equatable {
            case data(DataCategoryToken, text: String, flag: DataFlagToken?)
            case encounter(Encounter)
        }

        struct Item: Identifiable, Equatable {
            let id: String
            let arrivedAt: Date
            let row: Row
        }

        let title: String
        /// Which draft: its version, time and sources. Nil when there is no MDM to name.
        let message: String?
        /// Newest first. Empty when the draft is stale but the core has not said why.
        let items: [Item]
    }

    /// Nil before the first encounter, when `isEmpty` says why there is nothing to read.
    let note: Note?
    let tiles: [Tile]
    /// Nil unless the draft is stale.
    let changes: Changes?
    /// "Before the draft" once the core has listed what came after it.
    let encountersTitle: String
    /// Newest first, without the ones listed as changes.
    let encounters: [Encounter]
    /// No encounter yet. Chart data entered by hand still shows its tiles.
    let isEmpty: Bool

    init(_ patient: PatientView) {
        isEmpty = patient.encounters.isEmpty && patient.encounterCount == 0 && patient.sections.isEmpty
        if isEmpty {
            note = nil
        } else if let hpi = patient.sections.first(where: { $0.section == "hpi" }),
                  !hpi.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            note = Note(
                text: hpi.content,
                source: Copy.Section.title(hpi.section) + " · " + Self.source(of: hpi, in: patient)
            )
        } else {
            note = Note(text: nil, source: nil)
        }

        let hasChartData = !patient.objectiveItems.isEmpty || patient.dispositionKind != nil
        tiles = isEmpty && !hasChartData ? [] : Self.tiles(patient)
        changes = Self.changes(patient)

        // The core decides what came after the draft. Everything else in the list came before.
        let listed = Set(patient.changesSinceDraft.compactMap { change -> String? in
            if case .encounter(let id) = change.item { return id }
            return nil
        })
        let after = changes.map { !$0.items.isEmpty } ?? false
        encountersTitle = after ? Copy.Overview.beforeDraft : Copy.Overview.encounters
        encounters = patient.encounters
            .filter { !after || !listed.contains($0.id) }
            .sorted { $0.number > $1.number }
            .map { Self.encounter($0, in: patient) }
    }

    static func encounter(_ encounter: EncounterDto, in patient: PatientView) -> Encounter {
        let status = Self.status(of: encounter, in: patient)
        let used = patient.sections
            .filter { $0.sourceEncounterIds.contains(encounter.id) }
            .map { Copy.Section.title($0.section) }
        return Encounter(
            id: encounter.id, number: encounter.number, solo: encounter.solo,
            startedAt: Date(timeIntervalSince1970: Double(encounter.startedAtMs) / 1000),
            duration: encounter.stoppedAtMs.map { Self.duration(milliseconds: $0 - encounter.startedAtMs) },
            status: status,
            summary: status == .gap ? Copy.Encounter.gapDetail : Copy.Encounter.usedIn(used)
        )
    }

    /// One status from the core's audio code, the transcript and merge flags, and, for the open
    /// encounter, the recorder. The words match the board's (`RowPipeline`).
    static func status(of encounter: EncounterDto, in patient: PatientView) -> EncounterStatusToken? {
        // No segment on this phone: another device holds the audio, so its recorder is not ours.
        if encounter.audioStatus == "unknown" {
            return encounter.summarized ? .merged : encounter.transcriptReady ? .awaitingMerge : .otherDevice
        }
        if encounter.stoppedAtMs == nil {
            // The audio code of an open encounter can still say "recording" after the app has
            // closed. Only a running recorder may draw the live state.
            switch patient.recorder {
            case .recording: return .recording
            case .pendingStop: return .stopping
            default: return .interrupted
            }
        }
        switch encounter.audioStatus {
        case "failed": return .gap
        case "missing": return .noAudio
        case "unfinished": return .interrupted
        default: break
        }
        if encounter.summarized { return .merged }
        if encounter.transcriptReady { return .awaitingMerge }
        switch encounter.audioStatus {
        case "recorded": return .waitingToUpload
        // "transcribed" without a transcript: every chunk is back, the encounter is not assembled.
        case "uploaded", "transcribed": return .awaitingTranscript
        default: return nil
        }
    }

    static func changes(_ patient: PatientView) -> Changes? {
        guard patient.mdmIsStale else { return nil }
        let items = patient.changesSinceDraft.compactMap { change -> Changes.Item? in
            let row: Changes.Row
            switch change.item {
            case .objective(let item):
                row = .data(category(item.category), text: item.summary, flag: flag(item.flag))
            case .dataReviewed(let text):
                row = .data(.dataReviewed, text: text, flag: nil)
            case .encounter(let id):
                // Read from the note's own list. An ID it does not hold is not drawn or counted.
                guard let encounter = patient.encounters.first(where: { $0.id == id }) else { return nil }
                row = .encounter(Self.encounter(encounter, in: patient))
            }
            return Changes.Item(id: change.id, arrivedAt: change.arrivedAt, row: row)
        }
        var message: String?
        let draft = patient.manuallyEditedSections.contains("mdm")
            ? patient.mdmBeforeEdits : patient.sections.first { $0.section == "mdm" }
        if let mdm = draft {
            let generated = Date(timeIntervalSince1970: Double(mdm.generatedAtMs) / 1000)
            message = Copy.Overview.changesDraft(
                version: mdm.version, time: generated.formatted(date: .omitted, time: .shortened),
                sources: sources(of: mdm, in: patient)
            )
        }
        return Changes(title: Copy.Overview.changesTitle(items.count), message: message, items: items)
    }

    static func category(_ category: ChartCategory) -> DataCategoryToken {
        switch category {
        case .lab: .lab
        case .imaging: .imaging
        case .vital: .vital
        case .medication: .medication
        case .diagnosis: .diagnosis
        case .history: .history
        case .treatment: .treatment
        }
    }

    /// Only the two flags the core names. Anything else, including none, draws no flag.
    static func flag(_ code: String?) -> DataFlagToken? {
        switch code {
        case "critical": .critical
        case "abnormal": .abnormal
        default: nil
        }
    }

    /// "version 4 · from encounters 1–2".
    static func source(of section: NoteSectionDto, in patient: PatientView) -> String {
        let edited = patient.manuallyEditedSections.contains(section.section) && patient.sections.contains(section)
            ? Copy.Note.edited : nil
        return [Copy.Section.version(section.version), edited, sources(of: section, in: patient)]
            .compactMap { $0 }.joined(separator: " · ")
    }

    /// "from encounters 1–2". Nil when the section names none.
    static func sources(of section: NoteSectionDto, in patient: PatientView) -> String? {
        let numbers = Dictionary(patient.encounters.map { ($0.id, $0.number) }, uniquingKeysWith: { first, _ in first })
        let known = section.sourceEncounterIds.compactMap { numbers[$0] }
        guard !section.sourceEncounterIds.isEmpty else { return nil }
        // Naming some of them would read as all of them.
        return known.count == section.sourceEncounterIds.count
            ? Copy.Section.sources(known) : Copy.Section.sources(count: section.sourceEncounterIds.count)
    }

    private static func tiles(_ patient: PatientView) -> [Tile] {
        func count(_ categories: ChartCategory...) -> Int {
            patient.objectiveItems.filter { categories.contains($0.category) }.count
        }
        func flagged(_ flag: String) -> Int { patient.objectiveItems.filter { $0.flag == flag }.count }

        // A missing flag is not a normal result, so nothing here says "normal".
        let (critical, abnormal) = (flagged("critical"), flagged("abnormal"))
        let flags = [
            critical > 0 ? Copy.Overview.critical(critical) : nil,
            abnormal > 0 ? Copy.Overview.abnormal(abnormal) : nil
        ].compactMap { $0 }

        let disposition: Tile
        if let kind = patient.dispositionKind {
            disposition = Tile(label: Copy.Overview.disposition, value: Copy.dispositionTitle(kind))
        } else if patient.phase == .signed {
            // Locked. There is nothing left to do about it.
            disposition = Tile(label: Copy.Overview.disposition, value: Copy.Overview.dispositionNotSet)
        } else {
            disposition = Tile(
                label: Copy.Overview.disposition, value: Copy.Overview.dispositionNotSet,
                detail: Copy.Overview.dispositionWhy, needsAttention: true, valueIsGap: true
            )
        }
        return [
            Tile(label: Copy.Overview.results, value: count(.lab, .imaging, .vital).formatted(),
                 detail: flags.isEmpty ? nil : flags.joined(separator: " · "), needsAttention: !flags.isEmpty),
            Tile(label: Copy.Overview.medications, value: count(.medication).formatted()),
            Tile(label: Copy.Overview.diagnoses, value: count(.diagnosis).formatted()),
            disposition
        ]
    }

    private static func duration(milliseconds: Int64) -> String {
        Duration.seconds(max(0, milliseconds / 1000))
            .formatted(.units(allowed: [.hours, .minutes, .seconds], width: .narrow))
    }
}

extension PatientView {
    /// Pending sign-off locks recording, but chart data stays editable until signing.
    var chartLockReason: String? { phase == .signed ? Copy.Chart.locked : nil }

    /// Corrections take precedence. Only the service's change list establishes arrival,
    /// and only the three categories counted as results on Overview qualify.
    var resultUpdate: ResultUpdateToken? {
        if context.contains(where: \.isCorrected) { return .corrected }
        guard mdmIsStale else { return nil }
        let newResult = changesSinceDraft.contains { change in
            guard case .objective(let item) = change.item else { return false }
            return [.lab, .imaging, .vital].contains(item.category)
        }
        return newResult ? .newResults : nil
    }
}

/// The Chart data tab combines results and context under the same category headings.
struct ChartDataPresentation {
    struct Group: Identifiable {
        let id: DataCategoryToken
        let rows: [Row]
        var title: String { Copy.Chart.heading(id) }
    }

    struct Row: Identifiable, Equatable {
        let id: String
        let category: DataCategoryToken
        /// The entry as recorded, or only its name when `value` carries the figure.
        let text: String
        var value: String?
        var unit: String?
        var detail: String?
        /// When it was taken. Nil for an untimed result; "Time unverified" for untimed context.
        var time: String?
        var flag: DataFlagToken?
        var badges: [DataBadgeToken] = []
        var context: ContextItem?
    }

    let groups: [Group]

    init(_ patient: PatientView, now: Date = .now) {
        let rows = patient.objectiveItems.map { Self.row($0, now: now) }
            + patient.dataReviewed.enumerated().map { offset, text in
                Row(id: "reviewed-\(offset)", category: .dataReviewed, text: text)
            }
            + patient.context.map { Self.row($0, now: now) }
        // Keep core order within a category, with pasted context after structured entries.
        let byCategory = Dictionary(grouping: rows, by: \.category)
        groups = DataCategoryToken.allCases.compactMap { category in
            byCategory[category].map { Group(id: category, rows: $0) }
        }
    }

    static func row(_ item: ObjectiveDto, now: Date) -> Row {
        let reading = reading(item)
        return Row(
            id: item.id, category: OverviewPresentation.category(item.category),
            text: reading?.name ?? item.summary, value: reading?.value, unit: reading?.unit,
            time: item.clinicalAtMs.map { time(Date(timeIntervalSince1970: Double($0) / 1000), now: now) },
            flag: OverviewPresentation.flag(item.flag),
            // Only the core's "manual" is a claim about the source. "unspecified" says nothing.
            badges: item.source == "manual" ? [.enteredByHand] : []
        )
    }

    static func row(_ item: ContextItem, now: Date) -> Row {
        var badges: [DataBadgeToken] = []
        if item.isCorrected { badges.append(.corrected) }
        if item.needsReview { badges.append(.needsReview) }
        if item.isStale { badges.append(.stale) }
        return Row(
            id: item.id.uuidString, category: category(item.category), text: item.text,
            detail: item.source.isEmpty ? nil : item.source,
            // Pasted context may have no clinical time. Saying so keeps it from reading as current.
            time: item.observedAt.map { time($0, now: now) } ?? Copy.dataTimeUnverified, badges: badges,
            context: item
        )
    }

    /// The core writes a measured result as "name: value unit", with " abnormal" after a flagged
    /// lab. When the summary has exactly that shape, the name is drawn on its own and the figure
    /// in the value column, exactly as the core printed it, so nothing is reformatted or shown
    /// twice. Any other shape is drawn whole.
    static func reading(_ item: ObjectiveDto) -> (name: String, value: String, unit: String)? {
        guard let number = item.value, let unit = item.unit, !unit.isEmpty,
              let colon = item.summary.range(of: ": ") else { return nil }
        let name = item.summary[..<colon.lowerBound].trimmingCharacters(in: .whitespaces)
        let rest = item.summary[colon.upperBound...]
        guard !name.isEmpty, let space = rest.firstIndex(of: " ") else { return nil }
        let figure = String(rest[..<space])
        let tail = rest[rest.index(after: space)...]
        guard let parsed = Double(figure), parsed == number, tail.hasPrefix(unit) else { return nil }
        let after = tail.dropFirst(unit.count)
        // The flag word may go only when its badge is drawn. Anything else belongs to the entry.
        let flagged = OverviewPresentation.flag(item.flag).map { " " + $0.rawValue }
        guard after.isEmpty || String(after) == flagged else { return nil }
        return (name, figure, unit)
    }

    static func category(_ category: ContextCategory) -> DataCategoryToken {
        switch category {
        case .history: .history
        case .medication: .medication
        case .vital: .vital
        case .lab: .lab
        case .imaging: .imaging
        case .treatment: .treatment
        case .diagnosis: .diagnosis
        }
    }

    /// The time alone today; the date as well otherwise, so old history never reads as today's.
    static func time(_ date: Date, now: Date) -> String {
        Calendar.current.isDate(date, inSameDayAs: now)
            ? date.formatted(date: .omitted, time: .shortened)
            : date.formatted(date: .abbreviated, time: .shortened)
    }
}
