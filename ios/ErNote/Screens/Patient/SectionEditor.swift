import ErNoteDesign
import ErNoteKit
import SwiftUI

/// Keep typing local until Save. A snapshot refresh must never replace the draft or its base.
struct SectionEditor: View {
    @ObservedObject var model: WorkspaceModel
    let original: NoteSectionRevision
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var text: String
    @State private var saving = false
    @State private var confirmDiscard = false

    init(model: WorkspaceModel, original: NoteSectionRevision) {
        self.model = model
        self.original = original
        _text = State(initialValue: original.text)
    }

    var body: some View {
        let patient = model.snapshot.patients.first { $0.id == original.patientID }
        let row = RosterRow.rows(model.snapshot).first { $0.id == original.patientID }
        let block = saving ? nil : NotePresentation.editBlock(
            original, text: text, in: model.snapshot, capabilities: model.capabilities
        )
        SheetScaffold(
            title: Copy.Note.editTitle(row?.label ?? Copy.Section.title(original.id)),
            dock: ActionDock(
                primary: DockAction(Copy.Note.editSave, isEnabled: block == nil, isWorking: saving, action: save),
                caption: typeSize.isAccessibilitySize ? nil : block, pinnedCaption: block
            ),
            onCancel: {
                if text == original.text { dismiss() } else { confirmDiscard = true }
            }, banner: {
                LiveStrip(model: model, discardPrompt: text == original.text ? nil : Copy.Note.editDiscard)
            }
        ) {
            if let row {
                Text(verbatim: row.label + " · " + row.complaint)
                    .typeRole(.headline)
                    .foregroundStyle(Palette.Ink.primary)
                    .accessibilityAddTraits(.isHeader)
            }
            ActionErrors(model: model, actions: [.editSection(original.patientID)])
            MultilineField(
                Copy.Section.title(original.id), text: $text,
                helper: patient.flatMap { NotePresentation.source(for: original, in: $0) }
            )
        }
        .disabled(saving)
        .interactiveDismissDisabled(saving || text != original.text)
        .confirmationDialog(Copy.Note.editDiscard, isPresented: $confirmDiscard, titleVisibility: .visible) {
            Button(Copy.Clinical.discardAction, role: .destructive) { dismiss() }
        }
    }

    private func save() {
        guard !saving, original.accepts(text) else { return }
        saving = true
        Task {
            await model.saveSection(text, replacing: original)
            if model.errors[.editSection(original.patientID)] == nil {
                dismiss()
                AccessibilityNotification.Announcement(Copy.Note.editSaved).post()
            } else {
                saving = false
            }
        }
    }
}

#if DEBUG
@MainActor
private func editorPreview(_ section: String, _ scenario: FixtureDeviceService.Scenario = .fivePatients) -> some View {
    let model = WorkspaceModel(service: FixtureDeviceService(scenario: scenario))
    return SectionEditor(model: model, original: NoteSectionRevision(section, in: model.snapshot.patients[2]))
}

#Preview("Correct HPI") { editorPreview("hpi").designRoot() }
#Preview("Empty exam") { editorPreview("exam").designRoot(appearance: .dark) }
#Preview("Offline review") { editorPreview("mdm", .offlineQueue).designRoot() }
#Preview("Stop pending") { editorPreview("hpi", .stopping).designRoot() }
#Preview("Signed while editing") { editorPreview("hpi", .signed).designRoot() }
#endif
