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
    @State private var editing: NoteSectionRevision?
    @State private var submitting = false

    var body: some View {
        let patient = model.snapshot.patients.first { $0.id == patientID }
        let row = RosterRow.rows(model.snapshot).first { $0.id == patientID }
        SheetScaffold(
            title: row.map { Copy.Note.reviewTitle($0.label) } ?? Copy.Note.review,
            dock: patient.flatMap { $0.phase == .pendingSignOff ? nil : dock($0) },
            onCancel: { dismiss() }, banner: { LiveStrip(model: model) }
        ) {
            if let row, let patient {
                Text(verbatim: row.label + " · " + row.complaint)
                    .typeRole(.headline)
                    .foregroundStyle(Palette.Ink.primary)
                    .accessibilityAddTraits(.isHeader)
                ActionErrors(model: model, actions: [.review(patientID)])
                let note = NotePresentation(patient)
                if patient.mdmIsStale {
                    StatusBanner(.info, title: Copy.Note.stale, message: note.changeMessage)
                }
                VStack(spacing: Metrics.Space.sm) {
                    ForEach(note.sections) { section in
                        NoteSectionCard(
                            section.title, text: section.text, source: section.source,
                            placeholder: section.placeholder, progress: section.progress,
                            isExpanded: Binding(
                                get: { expanded == section.id },
                                set: { expanded = $0 ? section.id : nil }
                            ),
                            onEdit: editAction(section.id, in: patient)
                        )
                    }
                }
                .onAppear {
                    if expanded == nil { expanded = note.sections.first(where: { $0.text != nil })?.id }
                }
            } else {
                StatusBanner(.caution, title: Copy.Note.reviewUnavailable)
            }
        }
        .sheet(item: $editing) { original in
            SectionEditor(model: model, original: original)
        }
        .disabled(submitting)
        .interactiveDismissDisabled(submitting)
    }

    private func editAction(_ key: String, in patient: PatientView) -> (() -> Void)? {
        guard NotePresentation.canEdit(patient, capabilities: model.capabilities),
              !model.snapshot.patients.contains(where: { $0.recorder == .pendingStop }) else { return nil }
        return {
            model.clearError(.editSection(patientID))
            editing = NoteSectionRevision(key, in: patient)
        }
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
