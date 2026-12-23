import ErNoteDesign
import ErNoteKit
import SwiftUI

/// Reading a section changes only its disclosure. Review is one event for the whole note.
struct ReviewNoteSheet: View {
    @ObservedObject var model: WorkspaceModel
    let patientID: UUID
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var expanded: String?
    @State private var submitting = false

    var body: some View {
        let patient = model.snapshot.patients.first { $0.id == patientID }
        let row = RosterRow.rows(model.snapshot).first { $0.id == patientID }
        SheetScaffold(
            title: row.map { Copy.Note.reviewTitle($0.label) } ?? Copy.Note.review,
            dock: patient.map(dock),
            onCancel: { dismiss() }, banner: { LiveStrip(model: model) }
        ) {
            if let row, let patient {
                Text(verbatim: row.label + " · " + row.complaint)
                    .typeRole(.headline)
                    .foregroundStyle(Palette.Ink.primary)
                    .accessibilityAddTraits(.isHeader)
                ActionErrors(model: model, actions: [.review(patientID)])
                if patient.mdmIsStale {
                    StatusBanner(.info, title: Copy.Note.stale, message: Copy.Note.preserved)
                }
                let sections = NotePresentation(patient).sections
                VStack(spacing: Metrics.Space.sm) {
                    ForEach(sections) { section in
                        NoteSectionCard(
                            section.title, text: section.text, source: section.source,
                            placeholder: section.placeholder, progress: section.progress,
                            isExpanded: Binding(
                                get: { expanded == section.id },
                                set: { expanded = $0 ? section.id : nil }
                            )
                        )
                    }
                }
                .onAppear { expanded = sections.first(where: { $0.text != nil })?.id }
            } else {
                StatusBanner(.caution, title: Copy.Note.reviewUnavailable)
            }
        }
        .disabled(submitting)
        .interactiveDismissDisabled(submitting)
    }

    private func dock(_ patient: PatientView) -> ActionDock {
        let block = NotePresentation.reviewBlock(patient, in: model.snapshot)
        return ActionDock(
            primary: DockAction(Copy.Note.markReady, isEnabled: block == nil, isWorking: submitting) {
                guard !submitting else { return }
                submitting = true
                Task {
                    await model.reviewReady(for: patientID)
                    if model.errors[.review(patientID)] == nil {
                        dismiss()
                    } else {
                        submitting = false
                    }
                }
            },
            // Keep the reason beside the disabled action even at accessibility sizes.
            caption: typeSize.isAccessibilitySize ? nil : block, pinnedCaption: block
        )
    }
}

#if DEBUG
#Preview("Review note") {
    let model = WorkspaceModel(service: FixtureDeviceService(scenario: .fivePatients))
    ReviewNoteSheet(model: model, patientID: model.snapshot.patients[2].id).designRoot()
}
#Preview("Review waiting for a transcript") {
    let model = WorkspaceModel(service: FixtureDeviceService(scenario: .reviewPendingTranscript))
    ReviewNoteSheet(model: model, patientID: model.snapshot.patients[2].id).designRoot(appearance: .dark)
}
#endif
