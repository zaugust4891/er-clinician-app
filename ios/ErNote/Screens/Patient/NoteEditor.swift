import Foundation
import SwiftUI
import ErNoteDesign

@MainActor
struct NoteEditor: View {
    @ObservedObject var model: WorkspaceModel
    let patientID: UUID
    private let field = RoundedRectangle(cornerRadius: Metrics.Radius.field, style: .continuous)

    init(model: WorkspaceModel, patientID: UUID) {
        self.model = model
        self.patientID = patientID
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.Space.md) {
            Text("Scratch note")
                .typeRole(.title)
                .accessibilityAddTraits(.isHeader)

            Text("Saved on this device. Excluded from the exported note.").typeRole(.meta)
            TextEditor(text: Binding(
                get: { model.noteText(for: patientID) },
                set: { value in model.editNote(value, for: patientID) }
            ))
            .typeRole(.body)
            .scrollContentBackground(.hidden)
            .padding(Metrics.Space.sm)
            .frame(minHeight: 240)
            .background(Palette.Surface.inset, in: field)
            .overlay { field.strokeBorder(Palette.Line.strong, lineWidth: Metrics.Stroke.hairline) }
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
