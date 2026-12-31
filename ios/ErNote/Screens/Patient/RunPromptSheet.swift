import ErNoteDesign
import ErNoteKit
import SwiftUI

/// Runs one saved prompt on a signed note (5.8.4). The result is a separate document on the Note
/// tab, where its card shows the request from here on.
struct RunPromptSheet: View {
    @ObservedObject var model: WorkspaceModel
    let patientID: UUID
    /// The prompt editor, in this sheet's place.
    let addPrompt: () -> Void
    /// Closes this sheet on the request's card.
    let showDocuments: () -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    /// Nothing is chosen at first: each kind of prompt can have its own default.
    @State private var chosen: UUID?
    @State private var submitting = false

    var body: some View {
        let patient = model.snapshot.patients.first { $0.id == patientID }
        let row = RosterRow.rows(model.snapshot).first { $0.id == patientID }
        let prompts = PromptPresentation(patient, in: model.snapshot, capabilities: model.capabilities)
        // A discarded signature reopens the note, even under this sheet.
        let signed = patient?.phase == .signed
        SheetScaffold(
            title: row.map { Copy.Document.runTitle($0.label) } ?? Copy.Action.runPrompt,
            dock: signed && !prompts.rows.isEmpty ? dock(prompts) : nil,
            onCancel: { dismiss() }, banner: { LiveStrip(model: model) }
        ) {
            if let patient, let row {
                VStack(alignment: .leading, spacing: Metrics.Space.xs) {
                    Text(verbatim: row.label + " · " + row.complaint)
                        .typeRole(.headline)
                        .foregroundStyle(Palette.Ink.primary)
                        .accessibilityAddTraits(.isHeader)
                    Text(Copy.Sign.version(patient.noteVersion))
                        .typeRole(.body)
                        .foregroundStyle(Palette.Ink.secondary)
                }
            }
            ActionErrors(model: model, actions: [.runPrompt(patientID)])
            if !signed {
                StatusBanner(.caution, title: Copy.Document.unavailable)
            } else if prompts.rows.isEmpty {
                EmptyState(
                    title: Copy.Definitions.prompts, message: Copy.Definitions.noPrompts,
                    actionTitle: Copy.Definitions.addPrompt, action: addPrompt
                )
            } else {
                Text(Copy.Document.effect)
                    .typeRole(.body)
                    .foregroundStyle(Palette.Ink.secondary)
                RowGroup(prompts.rows) { prompt in
                    ChoiceRow(
                        title: prompt.title, detail: prompt.detail,
                        accessory: .selection(isSelected: prompt.id == chosen), isGrouped: true
                    ) { chosen = prompt.id }
                        .accessibilityIdentifier("promptChoice")
                }
            }
        }
        .disabled(submitting)
        .interactiveDismissDisabled(submitting)
    }

    private func dock(_ prompts: PromptPresentation) -> ActionDock {
        let block = prompts.block(chosen)
        return ActionDock(
            primary: DockAction(Copy.Document.run, isEnabled: block == nil, isWorking: submitting, action: run),
            // Keep the reason beside the disabled action even at accessibility sizes.
            caption: typeSize.isAccessibilitySize ? nil : block, pinnedCaption: block
        )
    }

    private func run() {
        guard !submitting, let prompt = model.snapshot.preferences.first(where: { $0.id == chosen }),
              let patient = model.snapshot.patients.first(where: { $0.id == patientID }) else { return }
        submitting = true
        Task {
            if await model.runPrompt(prompt, noteVersion: patient.noteVersion, for: patientID) {
                showDocuments()
            } else {
                submitting = false
            }
        }
    }
}

#if DEBUG
@MainActor
private func promptPreview(_ scenario: FixtureDeviceService.Scenario, index: Int = 4) -> some View {
    let model = WorkspaceModel(service: FixtureDeviceService(scenario: scenario))
    return RunPromptSheet(model: model, patientID: model.snapshot.patients[index].id, addPrompt: {}, showDocuments: {})
}

#Preview("Choose a prompt") { promptPreview(.derivedDocumentReady).designRoot() }
#Preview("No prompts, dark") { promptPreview(.signed).designRoot(appearance: .dark) }
#Preview("Not signed") { promptPreview(.derivedDocumentReady, index: 3).designRoot() }
#Preview("Largest text") { promptPreview(.derivedDocumentReady).designRoot().dynamicTypeSize(.accessibility5) }
#endif
