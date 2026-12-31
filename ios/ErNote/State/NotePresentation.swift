import ErNoteDesign
import ErNoteKit
import Foundation

/// Read the current note only. Chart context, unreviewed results and scratch text are separate.
struct NotePresentation {
    /// Only compare a proposal for the MDM currently on this visit. A stale proposal is
    /// still readable, but cannot be accepted.
    struct Comparison {
        let candidate: MdmCandidate
        let current: NoteSectionDto
        let currentSource: String
        let newSource: String

        init?(_ patient: PatientView, capabilities: DeviceCapabilities) {
            guard capabilities.mdmRefresh, patient.mdmIsStale, !patient.mdmRunning,
                  [.finalizing, .pendingSignOff].contains(patient.phase),
                  let candidate = patient.mdmCandidate,
                  let current = patient.sections.first(where: { $0.section == "mdm" }),
                  current.version == candidate.replacesVersion, candidate.draft.section == "mdm",
                  !current.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !candidate.draft.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            self.current = current
            self.candidate = candidate
            currentSource = OverviewPresentation.source(of: current, in: patient)
            newSource = OverviewPresentation.source(of: candidate.draft, in: patient)
        }
    }

    struct Section: Identifiable {
        let id: String
        let text: String?
        let source: String?
        /// The MDM request while it is in flight or after it failed. Only the MDM card has one.
        var progress: NoteSectionCard.Progress?
        var title: String { Copy.Section.title(id) }
        var placeholder: String { id == "disposition" ? Copy.Overview.dispositionNotSet : Copy.Note.missingSection }
    }

    let sections: [Section]
    let changeMessage: String
    let isDraft: Bool
    let emptyMessage: String?
    let offerDisposition: Bool

    init(_ patient: PatientView) {
        changeMessage = patient.manuallyEditedSections.contains("mdm") ? Copy.Note.checkEdits : Copy.Note.preserved
        var cards = NoteSectionRevision.order.map { key in
            let revision = NoteSectionRevision(key, in: patient)
            return Section(id: key, text: revision.text.isEmpty ? nil : revision.text, source: Self.source(for: revision, in: patient))
        }
        // While the MDM is requested, its card shows where the request is.
        let job = Self.progress(patient)
        if let job, let mdm = cards.firstIndex(where: { $0.id == "mdm" }) { cards[mdm].progress = job }
        sections = cards.contains { $0.text != nil } || job != nil ? cards : []
        let reviewed = patient.phase == .pendingSignOff || patient.phase == .signed
        isDraft = !reviewed && cards.contains { $0.source != nil }
        offerDisposition = patient.phase == .idle && !patient.mdmRunning && !Self.isArriving(patient)
            && patient.dispositionKind == nil && !cards.contains { $0.id == "disposition" && $0.text != nil }
            && !cards.contains { $0.id == "mdm" && $0.text != nil }
            && WorkspaceActions.canGenerateFrom(patient)

        if !sections.isEmpty {
            emptyMessage = nil
        } else if reviewed {
            emptyMessage = Copy.Note.emptyLocked
        } else if offerDisposition {
            emptyMessage = Copy.Note.missingMDM
        } else if patient.recorder == .recording {
            emptyMessage = Copy.Note.emptyRecording
        } else if !patient.encounters.isEmpty || patient.encounterCount > 0 {
            emptyMessage = Copy.Note.emptyProcessing
        } else {
            emptyMessage = Copy.Note.emptyMessage
        }
    }

    /// The request's steps and what they mean now. Nil when there is no request, or once it is
    /// done and the draft is here: the card then shows it, with its version and sources.
    /// A core that reports only `mdmRunning` is drawn as running, with no request time.
    static func progress(_ patient: PatientView) -> NoteSectionCard.Progress? {
        let status: MdmJob.Status? = patient.mdmJob?.status ?? (patient.mdmRunning ? .running : nil)
        guard let status else { return nil }
        let message: String
        switch status {
        case .waitingForConnection: message = Copy.Note.Job.waiting
        case .queued: message = Copy.Note.Job.queued
        case .running: message = Copy.Note.Job.running
        case .failed: message = Copy.Note.Job.failed
        case .done:
            // The server's result arrives as events, so "done" can come before the draft does.
            if hasDraft(patient) { return nil }
            message = Copy.Note.Job.arriving
        }
        return NoteSectionCard.Progress(
            stages(status), message: message,
            detail: patient.mdmJob.map { Copy.Note.Job.requested($0.requestedAt.formatted(date: .omitted, time: .shortened)) }
        )
    }

    /// The three steps of an MDM or document request. Done here means its text hasn't synced yet.
    static func stages(_ status: MdmJob.Status) -> [PipelineStage] {
        let steps: (sent: PipelineStage.State, generating: PipelineStage.State, ready: PipelineStage.State) = switch status {
        case .waitingForConnection: (.blocked, .waiting, .waiting)
        case .queued: (.done, .waiting, .waiting)
        case .running: (.done, .active, .waiting)
        case .failed: (.done, .failed, .waiting)
        case .done: (.done, .done, .active)
        }
        return [
            // Nothing has left the phone yet: the first step says where the request is.
            PipelineStage(status == .waitingForConnection ? Copy.Note.Job.onPhone : Copy.Note.Job.sent, steps.sent),
            PipelineStage(Copy.Note.Job.generating, steps.generating),
            PipelineStage(Copy.Note.Job.ready, steps.ready)
        ]
    }

    static func source(for revision: NoteSectionRevision, in patient: PatientView) -> String? {
        guard let section = revision.section,
              !section.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return OverviewPresentation.source(of: section, in: patient)
    }

    static func canEdit(_ patient: PatientView, capabilities: DeviceCapabilities) -> Bool {
        capabilities.sectionEditing && [.finalizing, .pendingSignOff].contains(patient.phase)
    }

    static func editBlock(
        _ original: NoteSectionRevision, text: String, in snapshot: DeviceSnapshot, capabilities: DeviceCapabilities
    ) -> String? {
        guard let patient = snapshot.patients.first(where: { $0.id == original.patientID }),
              canEdit(patient, capabilities: capabilities) else { return Copy.Note.reviewUnavailable }
        if let block = saveBlock(patient, in: snapshot) { return block }
        guard original == NoteSectionRevision(original.id, in: patient) else { return Copy.Note.editChanged }
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return Copy.Note.editEmpty }
        return text == original.text ? Copy.Note.editUnchanged : nil
    }

    /// The core's `editable`: it saves nothing on any note while a stop is unsaved, and nothing
    /// on this one while a change of its own is held.
    static func saveBlock(_ patient: PatientView, in snapshot: DeviceSnapshot) -> String? {
        zip(RosterRow.rows(snapshot), snapshot.patients)
            .first { $0.1.recorder == .pendingStop }.map { Copy.SwitchPatient.stopping($0.0.label) }
            ?? HeldChangesPresentation.block(patient, in: snapshot)
    }

    /// Mirror review_ready and the core's edit lock. Only the current MDM counts.
    static func reviewBlock(_ patient: PatientView, in snapshot: DeviceSnapshot) -> String? {
        guard patient.phase == .finalizing else { return Copy.Note.reviewUnavailable }
        if let block = saveBlock(patient, in: snapshot) { return block }
        guard hasDraft(patient) else { return Copy.Note.reviewNeedsMDM }
        if let open = patient.encounters.first(where: { $0.stoppedAtMs == nil }) {
            return Copy.Note.reviewOpen(Copy.Overview.encounter(open.number))
        }
        if let pending = patient.encounters.first(where: { !$0.transcriptReady }) {
            return Copy.Note.reviewTranscript(Copy.Overview.encounter(pending.number))
        }
        return nil
    }

    /// The server finished this visit's MDM and it has not synced here yet. Asking again would
    /// make a second one.
    static func isArriving(_ patient: PatientView) -> Bool {
        patient.mdmJob?.status == .done && !hasDraft(patient)
    }

    static func hasDraft(_ patient: PatientView) -> Bool {
        patient.sections.contains { $0.section == "mdm" && !$0.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }
}
