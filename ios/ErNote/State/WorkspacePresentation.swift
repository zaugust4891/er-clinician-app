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
            return SegmentItem(tab, title: tab.title, count: count > 0 ? count : nil)
        }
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
        primary = Self.withScreen(actions.primary)
        secondary = actions.others.first.map(Self.withScreen)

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
    /// so instead of doing nothing: 5.7.2 generates, 5.7.6 signs, 5.7.7 copies and shares, 5.8
    /// runs prompts.
    private static func withScreen(_ item: WorkspaceActions.Item) -> WorkspaceActions.Item {
        let missing: String
        switch item.action {
        case .generateMDM: missing = Copy.Action.mdmNotInBuild
        case .sign: missing = Copy.Action.signingNotInBuild
        case .copyNote, .share: missing = Copy.Action.exportNotInBuild
        case .runPrompt: missing = Copy.Action.promptsNotInBuild
        case .record, .pause, .recover, .useSoloDictation, .switchPatient, .addData, .reviewDraft: return item
        }
        return WorkspaceActions.Item(item.action, item.title, disabled: item.disabledReason ?? missing)
    }

    private static func short(_ reason: String, _ snapshot: DeviceSnapshot) -> String {
        switch reason {
        case Copy.Recorder.consentHint: return Copy.Action.pinnedConsent
        case Copy.Action.mdmRunning: return Copy.Action.pinnedMDMRunning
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
    }

    struct Note: Equatable {
        let text: String?
        let source: String?
    }

    /// Nil before the first encounter, when `isEmpty` says why there is nothing to read.
    let note: Note?
    let tiles: [Tile]
    /// Newest first.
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
        encounters = patient.encounters.sorted { $0.number > $1.number }.map { encounter in
            Encounter(
                id: encounter.id, number: encounter.number, solo: encounter.solo,
                startedAt: Date(timeIntervalSince1970: Double(encounter.startedAtMs) / 1000),
                duration: encounter.stoppedAtMs.map { Self.duration(milliseconds: $0 - encounter.startedAtMs) }
            )
        }
    }

    /// "version 4 · from encounters 1–2".
    static func source(of section: NoteSectionDto, in patient: PatientView) -> String {
        let numbers = Dictionary(patient.encounters.map { ($0.id, $0.number) }, uniquingKeysWith: { first, _ in first })
        let known = section.sourceEncounterIds.compactMap { numbers[$0] }
        // Naming some of them would read as all of them.
        let sources = known.count == section.sourceEncounterIds.count
            ? Copy.Section.sources(known) : Copy.Section.sources(count: section.sourceEncounterIds.count)
        return [Copy.Section.version(section.version), sources].compactMap { $0 }.joined(separator: " · ")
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
