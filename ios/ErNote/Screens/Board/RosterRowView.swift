import SwiftUI
import ErNoteDesign

/// One roster row with its running clocks, for the board and the switch sheet.
/// The enclosing link or button decides what a tap does.
struct RosterRowView: View {
    let row: RosterRow
    var variant = PatientRow.Variant.board
    var chosen: Bool?

    var body: some View {
        TimelineView(.periodic(from: .now, by: row.refreshInterval)) { tick in
            PatientRow(
                room: row.label, complaint: row.complaint, phase: row.phase,
                active: row.active, encounters: row.encounterCount, elapsed: row.elapsed(at: tick.date),
                status: row.status(at: tick.date), symbol: row.symbol, tone: row.tone, variant: variant,
                // The switcher keeps one line of status. The bar belongs to the board.
                pipeline: variant == .board ? row.pipeline?.stages ?? [] : [],
                pipelineDetail: variant == .board ? row.pipeline?.detail : nil,
                chosen: chosen
            )
        }
    }
}
