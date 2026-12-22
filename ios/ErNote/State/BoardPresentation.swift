import Foundation
import ErNoteDesign
import ErNoteKit

struct BoardPresentation {
    enum Filter: String, CaseIterable {
        case all = "All"
        case needsReview = "Needs review"
        case signed = "Signed"

        var emptyTitle: String {
            switch self {
            case .all: "No patients yet"
            case .needsReview: "No notes need review"
            case .signed: "No signed notes"
            }
        }

        func rows(in roster: [RosterRow]) -> [RosterRow] {
            switch self {
            case .all: roster
            case .needsReview: roster.filter { $0.phase == .finalizing || $0.phase == .pendingSignOff }
            case .signed: roster.filter { $0.phase == .signed }
            }
        }
    }

    enum Action {
        case startShift, addPatient

        var title: String { self == .startShift ? "Start shift" : Copy.AddPatient.title }
        var symbol: Symbol? { self == .addPatient ? .add : nil }
    }

    enum Content {
        case empty(title: String, message: String)
        case roster(heading: String, rows: [RosterRow])
    }

    let content: Content
    let filters: [SegmentItem<Filter>]
    let primary: Action
    let starting: Bool
    let sync: SyncSummary
    let canSynchronize: Bool
    let canConfigureConnection: Bool
    let canClearSelection: Bool
    /// Any patient is enough. With only the active one, the sheet says so and offers Add patient.
    let canSwitch: Bool
    let canEndShift: Bool

    init(_ snapshot: DeviceSnapshot, availability: ServiceAvailability,
         capabilities: DeviceCapabilities, starting: Bool = false, filter: Filter = .all,
         synchronizing: Bool = false, now: Date = .now) {
        self.starting = starting
        canConfigureConnection = availability == .localCore
        // Both manual entry points obey the core's sync_can_connect guards.
        let recording = snapshot.patients.contains { $0.recorder == .recording || $0.recorder == .pendingStop }
        let waiting = snapshot.sync.retryAt.map { $0 > now } ?? false
        canSynchronize = canConfigureConnection && capabilities.sync && !synchronizing && !recording && !waiting
        sync = SyncSummary(snapshot, canSynchronize: canSynchronize, now: now)
        canEndShift = snapshot.shiftID != nil
        guard snapshot.shiftID != nil else {
            primary = .startShift
            filters = []
            content = .empty(title: "No open shift", message: "Start a shift to add patients and record encounters.")
            canClearSelection = false
            canSwitch = false
            return
        }

        primary = .addPatient
        canSwitch = !snapshot.patients.isEmpty
        canClearSelection = snapshot.selectedPatientID != nil && !snapshot.patients.contains { $0.recorder == .recording }
        let rows = RosterRow.rows(snapshot)
        let processing = rows.filter(\.processing).count
        if rows.isEmpty {
            filters = []
            content = .empty(title: Filter.all.emptyTitle, message: "Add a patient to start their note.")
        } else {
            // Keep the shift totals and fallback patient numbers stable across filters.
            filters = Filter.allCases.map { SegmentItem($0, title: $0.rawValue, count: $0.rows(in: rows).count) }
            var heading = rows.count == 1 ? "1 patient" : "\(rows.count) patients"
            if processing > 0 { heading += " · \(processing) processing" }
            content = .roster(heading: heading, rows: filter.rows(in: rows))
        }
    }
}

/// Only the encounter ledger can establish progress for a particular patient.
/// Uploaded chunks do not establish a finished encounter or a ready transcript.
struct RowPipeline {
    let stages: [PipelineStage]
    let detail: String?
    let status: (String, Symbol, Tone)
    let processing: Bool
    let needsAttention: Bool

    private enum Pending {
        case audioIssue, upload, transcript, merge

        init?(_ encounter: EncounterDto) {
            switch encounter.audioStatus {
            case "failed", "missing", "unfinished": self = .audioIssue
            default:
                guard encounter.stoppedAtMs != nil, !encounter.summarized else { return nil }
                if encounter.transcriptReady { self = .merge }
                else if encounter.audioStatus == "recorded" { self = .upload }
                else if ["uploaded", "transcribed"].contains(encounter.audioStatus) { self = .transcript }
                else { return nil }
            }
        }
    }

    init?(_ patient: PatientView) {
        let pending = patient.encounters.compactMap { encounter in
            Pending(encounter).map { (number: encounter.number, step: $0) }
        }
        processing = patient.mdmRunning || pending.contains { $0.step != .audioIssue }
        let first = pending.min { a, b in
            if (a.step == .audioIssue) != (b.step == .audioIssue) { return a.step == .audioIssue }
            return a.number < b.number
        }
        needsAttention = first?.step == .audioIssue
        // A request still on the phone is not running anywhere.
        let mdm = patient.mdmJob?.status == .waitingForConnection ? "MDM waiting for connection" : "MDM running"
        if patient.mdmRunning && first == nil {
            let sent = patient.mdmJob?.status != .waitingForConnection
            stages = [.init("Request", sent ? .done : .blocked), .init("MDM", sent ? .active : .waiting),
                      .init("Draft", .waiting)]
            detail = nil
            status = (mdm, .phaseIdle, .info)
            return
        }
        guard let first else { return nil }
        var context = [String]()
        if patient.encounters.count > 1 { context.append("Encounter \(first.number)") }
        if pending.count > 1 { context.append("\(pending.count - 1) more pending") }
        if patient.mdmRunning { context.append(mdm) }
        detail = context.isEmpty ? nil : context.joined(separator: " · ")

        switch first.step {
        case .audioIssue:
            status = ("Check audio", .caution, .caution)
            stages = [.init("Audio", .failed), .init("Upload", .blocked), .init("Transcript", .blocked)]
        case .upload:
            status = Self.token(.waitingToUpload)
            stages = [.init("Audio", .done), .init("Upload", .waiting), .init("Transcript", .waiting)]
        case .transcript:
            status = Self.token(.awaitingTranscript)
            stages = [.init("Audio", .done), .init("Upload", .done), .init("Transcript", .waiting)]
        case .merge:
            status = Self.token(.awaitingMerge)
            stages = [.init("Audio", .done), .init("Transcript", .done), .init("Merge", .waiting)]
        }
    }

    /// The encounter row says the same words for the same audio (`OverviewPresentation.status`).
    static func token(_ status: EncounterStatusToken) -> (String, Symbol, Tone) {
        (status.title, status.symbol, status.tone)
    }
}
