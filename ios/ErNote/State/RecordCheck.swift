import Foundation
import ErNoteDesign
import ErNoteKit

/// Why the pre-record check stopped. Each step has its own words. None of them is a patient's
/// answer: a missing consent opens the consent sheet instead of failing.
enum RecordRefusal: Error, Equatable {
    /// No shift is open.
    case noShift
    /// The patient is no longer on the shift.
    case unknownPatient
    /// The tap was meant to stop one recording, and another is running now.
    case changed
    /// The note, the recorder or another recording rules out a start. The dock's own reason.
    case ineligible(String)
    /// iOS refuses this app the microphone. A setting on the phone, never a patient's answer.
    case microphone

    var message: String {
        switch self {
        case .noShift: Copy.Recorder.noShift
        case .unknownPatient: Copy.Workspace.patientUnavailable
        case .changed: Copy.Recorder.changed
        case .ineligible(let reason): reason
        case .microphone: Copy.Failure.microphoneOff.message
        }
    }
}

/// The pre-record check (5.5.3): the steps that need only the snapshot, in the order the start
/// takes them. Nothing here changes anything. `WorkspaceModel.startRecording` runs these, then
/// asks for the microphone, then selects, then starts, so a refusal at any step before the
/// selection leaves every recording as it was.
///
/// 1. A shift is open and the patient is on it.
/// 2. The tap still stops only the recording its screen named.
/// 3. The note can be recorded: not signed or awaiting sign-off, a recorder in the build, no
///    other recording interrupted or still stopping (`RecorderPresentation`, the dock's rules).
/// 4. For ambient, this visit's own consent is granted.
enum RecordCheck {
    enum Outcome: Equatable {
        case proceed
        /// Ambient without granted consent: open that visit's consent sheet.
        case needsConsent
        case refused(RecordRefusal)
    }

    /// - Parameter expected: The recording a Switch and record was shown to stop, if any.
    static func before(
        _ id: UUID, in snapshot: DeviceSnapshot, capabilities: DeviceCapabilities, expecting expected: UUID?
    ) -> Outcome {
        guard snapshot.shiftID != nil else { return .refused(.noShift) }
        guard let patient = snapshot.patients.first(where: { $0.id == id }) else { return .refused(.unknownPatient) }
        if let expected, RecorderPresentation.current(snapshot)?.id != expected { return .refused(.changed) }
        let recorder = RecorderPresentation(patient, in: snapshot, capabilities: capabilities)
        if recorder.block == .consent { return .needsConsent }
        guard recorder.canStart else {
            let reason = WorkspaceActions.recordDisabledReason(recorder, patient, capabilities)
                ?? Copy.Recorder.unavailableHint
            return .refused(.ineligible(reason))
        }
        return .proceed
    }
}
