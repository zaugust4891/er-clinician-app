import ErNoteDesign
import ErNoteKit
import Foundation

/// The Sync and activity screen (5.7.8): what this phone still has to send, what it is waiting
/// for, and what needs the clinician. Counts are for the whole phone, as the core reports them.
struct SyncActivityPresentation {
    struct Notice: Equatable {
        let kind: StatusBanner.Kind
        let title: String
        let message: String?
    }

    /// One visit with held changes. It can belong to a shift that has ended.
    struct HeldVisit: Identifiable, Equatable {
        let id: UUID
        let title: String
        let detail: String
        fileprivate let onShift: Bool
    }

    /// An encounter on this shift whose audio has a problem, with the words its own screen uses.
    struct AudioIssue: Identifiable, Equatable {
        /// The encounter.
        let id: String
        let patientID: UUID
        let title: String
        let detail: String
    }

    let notice: Notice
    let held: [HeldVisit]
    let changes: [KeyValueItem]
    let audio: [KeyValueItem]
    let audioIssues: [AudioIssue]
    /// False where there is nothing to sync with: a preview, or no connection set up.
    let offersSync: Bool
    /// Why Sync now is disabled. The core refuses a sync in the same two cases.
    let syncBlock: String?

    init(_ snapshot: DeviceSnapshot, availability: ServiceAvailability, capabilities: DeviceCapabilities, now: Date = .now) {
        let sync = snapshot.sync
        let summary = SyncSummary(snapshot, now: now)
        let kind: StatusBanner.Kind = switch summary.tone {
        case .ok: .success
        case .caution: .caution
        default: .info
        }
        if let banner = summary.banner {
            notice = Notice(kind: kind, title: banner.title, message: banner.message)
        } else {
            notice = Notice(kind: kind, title: summary.statement, message: nil)
        }

        let rows = RosterRow.rows(snapshot)
        var order = [UUID]()
        for change in snapshot.conflicts where !order.contains(change.patientID) { order.append(change.patientID) }
        let visits = order.map { id -> HeldVisit in
            let visit = HeldChangesPresentation.Visit(id, in: snapshot, rows: rows)
            let count = snapshot.conflicts.filter { $0.patientID == id }.count
            return HeldVisit(
                id: id, title: visit.heading,
                detail: [Copy.Sync.conflicts(UInt64(count)), visit.onShift ? nil : Copy.Held.earlierShift]
                    .compactMap { $0 }.joined(separator: " · "),
                onShift: visit.onShift
            )
        }
        held = visits.filter(\.onShift) + visits.filter { !$0.onShift }

        var items = [
            KeyValueItem(Copy.Sync.Activity.queued, sync.queued.formatted(), isMeasured: true),
            KeyValueItem(Copy.Sync.Activity.awaiting, sync.awaitingConfirmation.formatted(), isMeasured: true),
            KeyValueItem(
                Copy.Sync.Activity.last,
                sync.lastSuccessAt.map { ChartDataPresentation.time($0, now: now) } ?? Copy.Sync.Activity.never,
                isMeasured: sync.lastSuccessAt != nil
            )
        ]
        if let retry = sync.retryAt, retry > now {
            items.append(KeyValueItem(Copy.Sync.Activity.next, ChartDataPresentation.time(retry, now: now), isMeasured: true))
        }
        changes = items
        audio = [
            KeyValueItem(Copy.Sync.Activity.audioUpload, snapshot.audio.awaitingUpload.formatted(), isMeasured: true),
            KeyValueItem(Copy.Sync.Activity.audioTranscript, snapshot.audio.awaitingTranscript.formatted(), isMeasured: true),
            KeyValueItem(Copy.Sync.Activity.audioAttention, snapshot.audio.needsAttention.formatted(), isMeasured: true)
        ]
        audioIssues = zip(rows, snapshot.patients).flatMap { row, patient in
            patient.encounters.compactMap { encounter in
                guard ["failed", "missing", "unfinished"].contains(encounter.audioStatus),
                      let status = OverviewPresentation.status(of: encounter, in: patient) else { return nil }
                return AudioIssue(
                    id: encounter.id, patientID: patient.id,
                    title: row.label + " · " + Copy.Overview.encounter(encounter.number), detail: status.title
                )
            }
        }

        offersSync = availability == .localCore && capabilities.sync
        syncBlock = Self.syncBlock(snapshot, now: now)
    }

    /// The core's `sync_can_connect` guards, in words. Every manual sync obeys them.
    static func syncBlock(_ snapshot: DeviceSnapshot, now: Date) -> String? {
        if snapshot.patients.contains(where: { $0.recorder == .recording || $0.recorder == .pendingStop }) {
            return Copy.Sync.Activity.waitRecording
        }
        if let retry = snapshot.sync.retryAt, retry > now {
            return Copy.Sync.Activity.waitUntil(ChartDataPresentation.time(retry, now: now))
        }
        return nil
    }
}

/// One visit's held changes: what each was, why it no longer fits, and whether it can be
/// discarded. A pure function of the snapshot, so a change that is resolved leaves the list.
struct HeldChangesPresentation: Equatable {
    /// Who the changes belong to. A visit from an earlier shift is not on the roster, so its
    /// names come from the held change itself.
    struct Visit: Equatable {
        let label: String
        let complaint: String
        let onShift: Bool
        var heading: String { label + " · " + complaint }

        init(_ id: UUID, in snapshot: DeviceSnapshot, rows: [RosterRow]) {
            if let row = rows.first(where: { $0.id == id }) {
                (label, complaint, onShift) = (row.label, row.complaint, true)
            } else {
                let change = snapshot.conflicts.first { $0.patientID == id }
                let room = change?.room ?? ""
                (label, complaint, onShift) = (room.isEmpty ? Copy.Held.noRoom : room, change?.complaint ?? "", false)
            }
        }
    }

    struct Item: Identifiable, Equatable {
        let id: UUID
        let title: String
        let symbol: Symbol
        /// The entry as the note would have shown it.
        let summary: String?
        let time: String
        let reason: String
        let canDiscard: Bool
    }

    let visit: Visit
    let items: [Item]

    /// Nil when nothing is held for this visit.
    init?(_ id: UUID, in snapshot: DeviceSnapshot, now: Date = .now) {
        let changes = snapshot.conflicts.filter { $0.patientID == id }
        guard !changes.isEmpty else { return nil }
        visit = Visit(id, in: snapshot, rows: RosterRow.rows(snapshot))
        items = changes.map { change in
            Item(
                id: change.id, title: Copy.Held.kind(change.kind), symbol: Self.symbol(change.kind),
                summary: change.summary,
                time: ChartDataPresentation.time(change.occurredAt, now: now),
                reason: Copy.Held.reason(change.reason), canDiscard: change.canDiscard
            )
        }
    }

    /// Why nothing on this visit can be edited, recorded or signed: the core refuses each while
    /// any of its changes is held. Pause is never refused.
    static func block(_ patient: PatientView, in snapshot: DeviceSnapshot) -> String? {
        guard snapshot.conflicts.contains(where: { $0.patientID == patient.id }) else { return nil }
        let row = RosterRow.rows(snapshot).first { $0.id == patient.id }
        return Copy.Held.blocked(row?.label ?? patient.displayLabel)
    }

    private static func symbol(_ kind: String) -> Symbol {
        switch kind {
        case "recording_started", "recording_stopped": .phaseEncountering
        case "lab": .lab
        case "imaging": .imaging
        case "vital": .vital
        case "medication": .medication
        case "diagnosis": .diagnosis
        case "data_reviewed": .dataReviewed
        case "disposition": .disposition
        case "review_ready": .needsReview
        case "sign": .phasePendingSignOff
        default: .edit
        }
    }
}
