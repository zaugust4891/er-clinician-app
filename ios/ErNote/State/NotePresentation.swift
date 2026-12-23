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
    let isDraft: Bool
    let emptyMessage: String?
    let offerDisposition: Bool

    init(_ patient: PatientView) {
        func nonblank(_ text: String?) -> String? {
            guard let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            return text
        }

        // Only generated sections carry versions and source encounters. The device sends
        // reviewed entries and the formatted disposition separately.
        var cards = ["hpi", "ros", "exam", "results", "mdm", "disposition"].map { key in
            if let section = patient.sections.first(where: { $0.section == key }),
               let text = nonblank(section.content) {
                return Section(id: key, text: text, source: OverviewPresentation.source(of: section, in: patient))
            }
            let text: String?
            switch key {
            case "results": text = nonblank(patient.dataReviewed.compactMap(nonblank).joined(separator: "\n"))
            case "disposition": text = nonblank(patient.dispositionText) ?? nonblank(patient.disposition)
            default: text = nil
            }
            return Section(id: key, text: text, source: nil)
        }
        // While the MDM is requested, its card shows where the request is.
        let job = Self.progress(patient)
        if let job, let mdm = cards.firstIndex(where: { $0.id == "mdm" }) { cards[mdm].progress = job }
        sections = cards.contains { $0.text != nil } || job != nil ? cards : []
        let reviewed = patient.phase == .pendingSignOff || patient.phase == .signed
        isDraft = !reviewed && cards.contains { $0.source != nil }
        offerDisposition = patient.phase == .idle && !patient.mdmRunning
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
        let steps: (sent: PipelineStage.State, generating: PipelineStage.State, ready: PipelineStage.State, message: String)
        switch status {
        case .waitingForConnection: steps = (.blocked, .waiting, .waiting, Copy.Note.Job.waiting)
        case .queued: steps = (.done, .waiting, .waiting, Copy.Note.Job.queued)
        case .running: steps = (.done, .active, .waiting, Copy.Note.Job.running)
        case .failed: steps = (.done, .failed, .waiting, Copy.Note.Job.failed)
        case .done:
            // The server's result arrives as events, so "done" can come before the draft does.
            if hasDraft(patient) { return nil }
            steps = (.done, .done, .active, Copy.Note.Job.arriving)
        }
        return NoteSectionCard.Progress(
            [
                // Nothing has left the phone yet: the first step says where the request is.
                PipelineStage(status == .waitingForConnection ? Copy.Note.Job.onPhone : Copy.Note.Job.sent, steps.sent),
                PipelineStage(Copy.Note.Job.generating, steps.generating),
                PipelineStage(Copy.Note.Job.ready, steps.ready)
            ],
            message: steps.message,
            detail: patient.mdmJob.map { Copy.Note.Job.requested($0.requestedAt.formatted(date: .omitted, time: .shortened)) }
        )
    }

    /// Mirror review_ready and the device-wide edit lock. Only the current MDM counts.
    static func reviewBlock(_ patient: PatientView, in snapshot: DeviceSnapshot) -> String? {
        guard patient.phase == .finalizing else { return Copy.Note.reviewUnavailable }
        if let stopping = zip(RosterRow.rows(snapshot), snapshot.patients).first(where: { $0.1.recorder == .pendingStop }) {
            return Copy.SwitchPatient.stopping(stopping.0.label)
        }
        guard hasDraft(patient) else { return Copy.Note.reviewNeedsMDM }
        if let open = patient.encounters.first(where: { $0.stoppedAtMs == nil }) {
            return Copy.Note.reviewOpen(Copy.Overview.encounter(open.number))
        }
        if let pending = patient.encounters.first(where: { !$0.transcriptReady }) {
            return Copy.Note.reviewTranscript(Copy.Overview.encounter(pending.number))
        }
        return nil
    }

    static func hasDraft(_ patient: PatientView) -> Bool {
        patient.sections.contains { $0.section == "mdm" && !$0.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }
}
