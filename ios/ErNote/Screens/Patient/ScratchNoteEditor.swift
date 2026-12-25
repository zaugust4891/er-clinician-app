import Foundation
import SwiftUI
import ErNoteDesign

@MainActor
struct ScratchNoteEditor: View {
    @ObservedObject var model: WorkspaceModel
    let patientID: UUID
    private let field = RoundedRectangle(cornerRadius: Metrics.Radius.field, style: .continuous)

    init(model: WorkspaceModel, patientID: UUID) {
        self.model = model
        self.patientID = patientID
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.Space.md) {
            Text(Copy.Note.scratch)
                .typeRole(.title)
                .accessibilityAddTraits(.isHeader)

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
            .accessibilityLabel(Copy.Note.scratchField)
            .accessibilityHint(Copy.Note.scratch)
            .accessibilityIdentifier("patientNoteEditor")

            if let error = model.noteErrors[patientID] {
                StatusBanner(.critical, title: error)
                    .accessibilityIdentifier("noteSaveError")

                Button(Copy.Note.scratchRetry) {
                    Task { await model.retryNoteSave(for: patientID) }
                }
            }
        }
    }
}
