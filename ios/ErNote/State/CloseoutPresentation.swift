import ErNoteDesign
import ErNoteKit
import Foundation

struct CloseoutPresentation {
    struct Item: Identifiable {
        let row: RosterRow
        /// The Note tab to review a note. Overview for a recording, whose action is in the dock.
        let tab: WorkspaceTab

        var id: UUID { row.id }
        var action: String { tab == .overview ? Copy.Closeout.openRecording : Copy.Closeout.reviewNote }
    }

    let counts: CloseoutCounts
    let outstanding: [Item]
    let done: [RosterRow]
    let localOnly: Bool
    let syncUnverified: Bool
    let recording: RosterRow?

    var endTitle: String { Copy.Closeout.endShift(unsigned: counts.unsigned) }
    var shortEndTitle: String { Copy.Closeout.endShift(unsigned: counts.unsigned, compact: true) }

    init(_ snapshot: DeviceSnapshot) {
        let roster = RosterRow.rows(snapshot, variant: .closeout)
        counts = CloseoutCounts(rows: roster)
        localOnly = snapshot.sync.status == "not_connected"
        syncUnverified = snapshot.sync.status != "up_to_date"
        let live = snapshot.patients.first { $0.recorder == .recording }
        recording = roster.first { $0.id == live?.id }

        var outstanding = [Item]()
        var done = [RosterRow]()
        for (row, patient) in zip(roster, snapshot.patients) {
            let unfinishedRecording = [.interrupted, .pendingStop].contains(patient.recorder)
            if row.phase == .signed && !row.processing && row.pipeline?.needsAttention != true && !unfinishedRecording {
                done.append(row)
            } else {
                outstanding.append(Item(row: row, tab: unfinishedRecording ? .overview : .note))
            }
        }
        self.outstanding = outstanding
        self.done = done
    }
}
