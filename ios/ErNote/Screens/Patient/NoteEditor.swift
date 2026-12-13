import Foundation
import SwiftUI
import ErNoteDesign

@MainActor
struct NoteEditor: View {
    @ObservedObject var model: WorkspaceModel
    let patientID: UUID

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.Space.md) {
            Text("Scratch note")
                .typeRole(.headline)

            Text("Saved on this device. Excluded from the exported note.").typeRole(.meta)
            TextEditor(text: Binding(
                get: { model.noteText(for: patientID) },
                set: { value in model.editNote(value, for: patientID) }
            ))
            .frame(minHeight: 240)
            .accessibilityLabel("Editable patient note")
            .accessibilityIdentifier("patientNoteEditor")

            if let error = model.noteErrors[patientID] {
                StatusBanner(.critical, title: error)
                    .accessibilityIdentifier("noteSaveError")

                Button("Retry saving note") {
                    Task { await model.retryNoteSave(for: patientID) }
                }
            }
        }
    }
}
