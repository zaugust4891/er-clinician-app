import ErNoteDesign
import ErNoteKit

/// The one primary action for a patient's workspace, the other actions, and why any of them is
/// disabled. A pure function of the snapshot: it runs nothing and holds no state.
///
/// The rules follow the core's guards (`capture_phase`, `editable`, `set_mode`, `sign`) and the
/// worker's MDM guard, so an enabled action is one the core would accept. One refusal is not
/// visible here: a sync conflict on this patient, which the snapshot counts for the whole device.
struct WorkspaceActions: Equatable {
    enum Action: Hashable {
        /// Record, Resume, or Switch and record: the same command, named by the title.
        case record
        case pause, recover, useSoloDictation, switchPatient
        case addData, generateMDM, reviewDraft, sign
        case copyNote, share, runPrompt
    }

    struct Item: Equatable {
        let action: Action
        let title: String
        /// Shown beside the disabled action. Nil means the action is enabled.
        let disabledReason: String?
        var isEnabled: Bool { disabledReason == nil }

        init(_ action: Action, _ title: String, disabled reason: String? = nil) {
            self.action = action
            self.title = title
            disabledReason = reason
        }
    }

    let primary: Item
    /// In order of use. The dock has room for the first.
    let others: [Item]

    init(_ patient: PatientView, in snapshot: DeviceSnapshot, capabilities: DeviceCapabilities) {
        // What the recorder is doing outranks the phase: the microphone comes first.
        switch patient.recorder {
        case .interrupted:
            primary = Item(.recover, Copy.Action.recover)
            others = []
            return
        case .recording, .pendingStop:
            // After a stop that did not finish, a second Pause completes it.
            primary = Item(.pause, Copy.Action.pause)
            others = [Item(.switchPatient, Copy.SwitchPatient.title)]
            return
        case .unavailable, .ready, .paused, .waiting:
            break
        }

        // The core refuses every edit, on any note, until a pending stop is saved.
        let editBlock = zip(RosterRow.rows(snapshot), snapshot.patients)
            .first { $0.1.recorder == .pendingStop }.map { Copy.SwitchPatient.stopping($0.0.label) }
        let addData = Item(.addData, Copy.Action.addData, disabled: editBlock)

        let recorder = RecorderPresentation(patient, in: snapshot, capabilities: capabilities)
        let record = Item(.record, recorder.action, disabled: Self.recordDisabledReason(recorder, patient, capabilities))
        var recording = [record]
        if recorder.block == .consent {
            recording.append(Item(.useSoloDictation, Copy.Action.useSoloDictation, disabled: editBlock))
        }

        switch patient.phase {
        case .registered, .encountering:
            primary = record
            others = recording.dropFirst() + [addData]
        case .idle:
            let generate = Item(.generateMDM, Copy.Action.generateMDM,
                                disabled: Self.generateBlock(patient, capabilities))
            if patient.mdmRunning || Self.canGenerateFrom(patient) {
                primary = generate
                others = recording + [addData]
            } else {
                // Just paused, with no transcript yet. Offer what works now.
                primary = record
                others = recording.dropFirst() + [addData, generate]
            }
        case .finalizing:
            // Opens the draft to read. Marking it ready to sign has its own checks, there.
            primary = Item(.reviewDraft, Copy.Action.reviewDraft)
            others = recording + [addData]
        case .pendingSignOff:
            primary = Item(.sign, Copy.Action.sign, disabled: editBlock)
            others = [addData, record]
        case .signed:
            primary = Item(.copyNote, Copy.Action.copyNote)
            others = [
                Item(.share, Copy.Action.share),
                Item(.runPrompt, Copy.Action.runPrompt,
                     disabled: capabilities.derivedDocuments ? nil : Copy.Action.promptsNotInBuild)
            ]
        }
    }

    static func recordDisabledReason(
        _ recorder: RecorderPresentation, _ patient: PatientView, _ capabilities: DeviceCapabilities
    ) -> String? {
        if recorder.canStart { return nil }
        if let hint = recorder.hint { return hint }
        if capabilities.recording && patient.recorder == .waiting { return Copy.Recorder.unavailableHint }
        return Copy.Recorder.unavailable(buildSupportsRecording: capabilities.recording)
    }

    private static func generateBlock(_ patient: PatientView, _ capabilities: DeviceCapabilities) -> String? {
        if !capabilities.mdmRequest { return Copy.Action.mdmNotInBuild }
        if patient.mdmRunning { return Copy.Action.mdmRunning }
        return canGenerateFrom(patient) ? nil : Copy.Action.nothingToGenerate
    }

    /// The same test as the worker, which fails a job that has none of these. Pasted context and
    /// the scratch note stay on the phone, so they do not count.
    private static func canGenerateFrom(_ patient: PatientView) -> Bool {
        func hasText(_ text: String) -> Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        return patient.sections.contains { $0.section == "hpi" && hasText($0.content) }
            || !patient.objectiveItems.isEmpty || !patient.dataReviewed.isEmpty
            || patient.dispositionKind != nil
    }
}
