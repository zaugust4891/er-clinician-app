import Foundation
import ErNoteDesign
import ErNoteKit

/// The consent sheet for one visit: that visit's consent and mode, what locks them, and the
/// recording action in its dock. A pure function of the snapshot, read again on every change,
/// so nothing can carry over from another patient.
///
/// The locks follow the core's own refusals (`set_consent`, `set_mode`, `editable`):
/// - A signed note fixes both.
/// - An unsaved stop on any note fixes both, because the core saves nothing else until it lands.
/// - A held change on this visit fixes both until it is reviewed.
/// - An interrupted recording fixes both for that patient until it is recovered.
/// - A running recording fixes only its own patient's mode. Other patients can be prepared.
///
/// Any answer but Granted pauses this patient's own recording, in either mode (`set_consent`).
struct ConsentPresentation: Equatable {
    let label: String
    let complaint: String
    let consent: ConsentToken
    /// "Recorded 2:14 PM", or "Not recorded for this visit".
    let recorded: String
    let mode: CaptureModeToken
    /// Why no consent answer can be recorded now.
    let consentLock: String?
    /// Why the mode can't change now.
    let modeLock: String?
    /// This patient's label while their own recording runs: the answers that would pause it say so.
    let pauses: String?
    /// The one-tap switch to solo dictation, offered while ambient is the mode and unavailable.
    let offersSolo: Bool
    /// The recorder's line, for example why it last stopped.
    let recorderLine: String

    /// The dock's action: Record, Resume, or Switch and record. Nil while this patient's own
    /// recording is open, when the sheet is about consent alone.
    let record: WorkspaceActions.Item?
    let caption: String?
    /// The few words that stay beside the action at accessibility text sizes.
    let pinnedCaption: String?
    /// The recording a Switch and record stops. The tap stops only this one.
    let stopsRecordingID: UUID?

    init(_ patient: PatientView, in snapshot: DeviceSnapshot, capabilities: DeviceCapabilities, now: Date = .now) {
        let rows = RosterRow.rows(snapshot)
        label = rows.first { $0.id == patient.id }?.label ?? patient.displayLabel
        complaint = patient.chiefComplaint
        consent = RosterRow.token(patient.consent)
        recorded = Copy.Consent.recorded(patient.consentRecordedAt, now: now)
        mode = patient.captureMode == .soloDictation ? .soloDictation : .ambient

        let stopping = zip(rows, snapshot.patients).first { $0.1.recorder == .pendingStop }?.0.label
        let signed = patient.phase == .signed
        let interrupted = patient.recorder == .interrupted
        if signed {
            consentLock = Copy.Consent.lockedSigned
        } else if interrupted {
            consentLock = Copy.SwitchPatient.recover(label)
        } else if let stopping {
            consentLock = Copy.SwitchPatient.stopping(stopping)
        } else {
            consentLock = HeldChangesPresentation.block(patient, in: snapshot)
        }
        if signed {
            modeLock = Copy.Recorder.signedHint
        } else if interrupted {
            modeLock = Copy.SwitchPatient.recover(label)
        } else if let stopping {
            modeLock = Copy.SwitchPatient.stopping(stopping)
        } else if patient.recorder == .recording {
            modeLock = Copy.Mode.lockedRecording(label)
        } else {
            modeLock = HeldChangesPresentation.block(patient, in: snapshot)
        }
        pauses = patient.recorder == .recording ? label : nil
        offersSolo = consent != .granted && mode == .ambient && modeLock == nil

        let recorder = RecorderPresentation(patient, in: snapshot, capabilities: capabilities)
        recorderLine = recorder.line
        guard ![.recording, .pendingStop, .interrupted].contains(patient.recorder) else {
            (record, caption, pinnedCaption, stopsRecordingID) = (nil, nil, nil, nil)
            return
        }
        let reason = WorkspaceActions.recordDisabledReason(recorder, patient, capabilities)
        record = WorkspaceActions.Item(.record, recorder.action, disabled: reason)
        let live = RecorderPresentation.current(snapshot).flatMap { $0.id == patient.id ? nil : $0 }
        if let reason {
            // The consent panel above explains what consent allows. The dock names the gap.
            caption = recorder.block == .consent ? Copy.Action.pinnedConsent : reason
            pinnedCaption = WorkspaceDock.short(reason, snapshot)
            stopsRecordingID = nil
        } else if let live {
            caption = Copy.Action.stopsRecording(live.label)
            pinnedCaption = Copy.Action.pinnedStops(live.label)
            stopsRecordingID = live.id
        } else {
            // Why the last recording stopped, beside the action that resumes it.
            caption = patient.recorder == .paused && patient.pauseReason != nil ? recorder.line : nil
            pinnedCaption = nil
            stopsRecordingID = nil
        }
    }
}
