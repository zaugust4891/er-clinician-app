import ErNoteDesign
import ErNoteKit
import SwiftUI

/// The route pins the offer the clinician opened. A sync cannot silently swap in another one.
struct MdmComparisonSheet: View {
    @ObservedObject var model: WorkspaceModel
    let patientID: UUID
    let candidateID: UUID
    @Environment(\.dismiss) private var dismiss
    @State private var submitting: MdmCandidate.Decision?

    private var comparison: NotePresentation.Comparison? {
        guard let patient = model.snapshot.patients.first(where: { $0.id == patientID }),
              patient.mdmCandidate?.id == candidateID else { return nil }
        return NotePresentation.Comparison(patient, capabilities: model.capabilities)
    }

    var body: some View {
        let offer = comparison
        let row = RosterRow.rows(model.snapshot).first { $0.id == patientID }
        // The recording strip may name another visit. Keep this room beside the drafts
        // even after the complaint has scrolled away.
        SheetScaffold(
            title: row.map { Copy.Note.compareTitle($0.label) } ?? Copy.Note.compare,
            dock: offer.map(dock),
            onCancel: { dismiss() }, banner: { LiveStrip(model: model) }
        ) {
            if let row {
                Text(verbatim: row.label + " · " + row.complaint)
                    .typeRole(.headline)
                    .foregroundStyle(Palette.Ink.primary)
                    .accessibilityAddTraits(.isHeader)
            }
            ActionErrors(model: model, actions: [.resolveMDM(patientID)])
            if let offer {
                NoteSectionCard(Copy.Note.current, text: offer.current.content, source: offer.currentSource)
                NoteSectionCard(Copy.Note.newDraft, text: offer.candidate.draft.content, source: offer.newSource)
            } else if submitting == nil {
                StatusBanner(.caution, title: Copy.Note.unavailable)
            }
        }
        .disabled(submitting != nil)
        .interactiveDismissDisabled(submitting != nil)
    }

    private func dock(_ offer: NotePresentation.Comparison) -> ActionDock {
        let stopping = zip(RosterRow.rows(model.snapshot), model.snapshot.patients)
            .first { $0.1.recorder == .pendingStop }.map { Copy.SwitchPatient.stopping($0.0.label) }
        let block = stopping ?? (offer.candidate.isStale ? Copy.Note.outdated : nil)
        return ActionDock(
            primary: DockAction(Copy.Note.useNew, isEnabled: block == nil, isWorking: submitting == .useNew) {
                resolve(.useNew)
            },
            secondary: DockAction(
                Copy.Note.keep, kind: .secondary, isEnabled: stopping == nil, isWorking: submitting == .keepCurrent
            ) {
                resolve(.keepCurrent)
            },
            caption: block, stacked: true
        )
    }

    private func resolve(_ decision: MdmCandidate.Decision) {
        guard submitting == nil else { return }
        submitting = decision
        Task {
            await model.resolveMDM(decision, candidateID: candidateID, for: patientID)
            if model.errors[.resolveMDM(patientID)] == nil {
                dismiss()
            } else {
                submitting = nil
            }
        }
    }
}
