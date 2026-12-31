import SwiftUI
import ErNoteDesign
import ErNoteKit

/// Read the visit's note in clinical order. The scratch editor stays outside the note.
struct NoteTab: View {
    @ObservedObject var model: WorkspaceModel
    let patient: PatientView
    let setDisposition: () -> Void
    let compareMDM: (UUID) -> Void
    let reviewNote: () -> Void
    let runPrompt: () -> Void
    let openDocument: (UUID) -> Void

    var body: some View {
        let note = NotePresentation(patient)
        let comparison = NotePresentation.Comparison(patient, capabilities: model.capabilities)
        let canEdit = NotePresentation.saveBlock(patient, in: model.snapshot) == nil
        VStack(alignment: .leading, spacing: Metrics.Space.md) {
            if patient.phase == .signed {
                SignatureReceipt(confirmed: patient.signatureConfirmed)
                SignedNoteFacts()
            }
            if let changes = OverviewPresentation.changes(patient) {
                StatusBanner(
                    .info, title: Copy.Note.stale, message: note.changeMessage,
                    primaryAction: comparison.map { offer in
                        .init(Copy.Note.compare) { compareMDM(offer.candidate.id) }
                    }
                )
                .id(PatientWorkspace.Anchor.changes)
                if !changes.items.isEmpty {
                    DraftChangeRows(patientID: patient.id, changes: changes)
                }
            }
            if let message = note.emptyMessage {
                EmptyState(
                    symbol: .phaseFinalizing, title: Copy.Note.emptyTitle, message: message,
                    actionTitle: note.offerDisposition ? Copy.Note.setDisposition : nil, action: setDisposition
                )
                .disabled(!canEdit)
            } else if note.isDraft || note.offerDisposition {
                StatusBanner(
                    .info, title: note.isDraft ? Copy.Note.draft : Copy.Note.emptyTitle,
                    message: note.offerDisposition ? Copy.Note.missingMDM : nil,
                    primaryAction: note.offerDisposition
                        ? .init(Copy.Note.setDisposition, isEnabled: canEdit, action: setDisposition) : nil
                )
            }
            // Once reviewed, the dock offers Sign. Corrections still start in Review.
            if patient.phase == .pendingSignOff, model.capabilities.sectionEditing {
                ActionButton(Copy.Note.review, kind: .secondary, action: reviewNote)
            }
            documents(aboveNote: !note.sections.isEmpty)
            ForEach(note.sections) { section in
                let card = NoteSectionCard(
                    section.title, text: section.text, source: section.source, placeholder: section.placeholder,
                    progress: section.progress
                )
                if section.id == "mdm" {
                    card.id(PatientWorkspace.Anchor.draft)
                } else {
                    card
                }
            }
        }
        .onChange(of: patient.derivedDocuments.map(DocumentPresentation.init)) { old, new in
            for words in DocumentPresentation.news(old, new) {
                AccessibilityNotification.Announcement(words).post()
            }
        }
        .onChange(of: [
            patient.id.uuidString, patient.mdmJob?.status.rawValue ?? "", "\(NotePresentation.hasDraft(patient))"
        ]) { old, new in
            // The clinician may have left the card. Say where the request went, on this chart only.
            guard old.first == new.first, let job = patient.mdmJob else { return }
            let words = job.status == .done && NotePresentation.hasDraft(patient)
                ? Copy.Note.Job.done : NotePresentation.progress(patient)?.message
            if let words { AccessibilityNotification.Announcement(words).post() }
        }

        if patient.phase != .signed {
            ScratchNoteEditor(model: model, patientID: patient.id)
        } else if !patient.note.isEmpty {
            Text(Copy.Note.scratch).typeRole(.headline)
            Text(verbatim: patient.note).typeRole(.body)
        }
    }

    /// Run a saved prompt, then what saved prompts made. The note's own cards follow under a
    /// heading of their own, so a document is never read as one of its sections.
    @ViewBuilder private func documents(aboveNote: Bool) -> some View {
        let actions = WorkspaceActions(patient, in: model.snapshot, capabilities: model.capabilities)
        if let run = actions.others.first(where: { $0.action == .runPrompt }) {
            VStack(alignment: .leading, spacing: Metrics.Space.sm) {
                ActionButton(run.title, kind: .secondary, action: runPrompt).disabled(!run.isEnabled)
                if let reason = run.disabledReason {
                    Text(reason).typeRole(.meta).foregroundStyle(Palette.Ink.secondary)
                }
            }
        }
        if !patient.derivedDocuments.isEmpty {
            VStack(alignment: .leading, spacing: Metrics.Space.xs) {
                heading(Copy.Document.title)
                Text(Copy.Document.separate).typeRole(.body).foregroundStyle(Palette.Ink.primary)
            }
            .padding(.top, Metrics.Space.sm)
            .id(PatientWorkspace.Anchor.documents)
            ForEach(patient.derivedDocuments.map(DocumentPresentation.init)) { document in
                if let progress = document.progress {
                    NoteSectionCard(document.title, text: nil, progress: progress)
                } else {
                    ChoiceRow(title: document.title, detail: document.detail) {
                        openDocument(document.id)
                    }
                    .accessibilityIdentifier("derivedDocument")
                }
            }
            if aboveNote { heading(Copy.Document.note).padding(.top, Metrics.Space.sm) }
        }
    }

    private func heading(_ title: String) -> some View {
        Text(title)
            .typeRole(.sectionHeader)
            .foregroundStyle(Palette.Ink.secondary)
            .accessibilityAddTraits(.isHeader)
    }
}
