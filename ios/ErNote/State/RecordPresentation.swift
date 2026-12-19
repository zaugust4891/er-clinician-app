import Foundation
import ErNoteDesign
import ErNoteKit

/// The record screen for one visit (5.5.4): whose audio, what the microphone is doing, and the
/// two actions that matter while it runs. A pure function of the snapshot.
///
/// The status is the recorder's, never the note phase's. The clock comes from the segment's
/// start time in the snapshot, so it exists only while the core says the patient is recording.
struct RecordPresentation: Equatable {
    let label: String
    let complaint: String
    let mode: CaptureModeToken
    /// The encounter being recorded, or the last one.
    let encounter: UInt32?
    let status: RecorderView.Status
    let dock: WorkspaceDock

    /// A switch can select a different chart after pausing the microphone. Use the latest
    /// stop, never roster order or the most recently edited note. Imported history without
    /// a local stop reason does not establish a shift-wide recording.
    static func stripPatient(in snapshot: DeviceSnapshot) -> PatientView? {
        guard snapshot.shiftID != nil else { return nil }
        if let live = snapshot.patients.first(where: { $0.recorder == .recording }) { return live }
        guard !snapshot.patients.contains(where: { [.pendingStop, .interrupted].contains($0.recorder) })
        else { return nil }
        // A rapid switch and pause can share a millisecond. The later start wins that tie.
        return snapshot.patients.compactMap { patient -> (patient: PatientView, times: (Int64, Int64))? in
            guard patient.recorder == .paused, patient.pauseReason != nil,
                  let last = patient.encounters.last, let stop = last.stoppedAtMs else { return nil }
            return (patient, (stop, last.startedAtMs))
        }.max { $0.times < $1.times }?.patient
    }

    init(_ patient: PatientView, in snapshot: DeviceSnapshot, capabilities: DeviceCapabilities) {
        label = RosterRow.rows(snapshot).first { $0.id == patient.id }?.label ?? patient.displayLabel
        complaint = patient.chiefComplaint
        mode = patient.captureMode == .soloDictation ? .soloDictation : .ambient
        encounter = patient.encounters.last?.number

        let recorder = RecorderPresentation(patient, in: snapshot, capabilities: capabilities)
        switch patient.recorder {
        case .recording: status = .recording(since: patient.recordingStartedAt)
        case .pendingStop: status = .stopping
        case .interrupted: status = .interrupted
        case .paused:
            // "Paused", then why, when the core gave a reason this build has words for.
            let title = Copy.Recorder.paused(reason: nil)
            status = .stopped(title: title, reason: recorder.line == title ? nil : recorder.line)
        case .ready, .waiting, .unavailable:
            status = .stopped(title: recorder.line, reason: nil)
        }

        if [.recording, .pendingStop, .interrupted].contains(patient.recorder) {
            // Pause and Switch patient, or Recover recording: the workspace's own rules.
            dock = WorkspaceDock(patient, in: snapshot, capabilities: capabilities)
        } else {
            // Stopped: lead with Resume, never with the note's next step. The one-tap solo
            // dictation follows when consent is what blocks it.
            let actions = WorkspaceActions(patient, in: snapshot, capabilities: capabilities)
            let all = [actions.primary] + actions.others
            let record = all.first { $0.action == .record } ?? WorkspaceActions.Item(
                .record, recorder.action,
                disabled: WorkspaceActions.recordDisabledReason(recorder, patient, capabilities)
            )
            dock = WorkspaceDock(
                primary: record, secondary: all.first { $0.action == .useSoloDictation },
                for: patient, in: snapshot
            )
        }
    }

    /// What VoiceOver says when the status changes while the screen is open.
    var announcement: String {
        switch status {
        case .recording: Copy.Recorder.spokenFor(label)
        case .stopping: Copy.Recorder.stopping
        case .interrupted: Copy.Recorder.interrupted
        case let .stopped(title, reason): [title, reason].compactMap { $0 }.joined(separator: ". ")
        }
    }
}
