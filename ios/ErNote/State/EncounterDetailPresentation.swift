import ErNoteDesign
import ErNoteKit

/// The audio ledger and the note provide separate evidence for the four milestones.
struct EncounterDetailPresentation {
    enum Notice: Hashable {
        case interrupted, recovered, gap, noAudio, otherDevice
    }

    let encounter: OverviewPresentation.Encounter
    let stages: [PipelineStage]
    let notices: [Notice]
    let pauseLine: String?

    var hasSavedAudio: Bool { stages.first?.state == .done }

    init(_ audio: EncounterDto, in patient: PatientView) {
        encounter = OverviewPresentation.encounter(audio, in: patient)
        let isLatest = patient.encounters.last?.id == audio.id
        let interrupted = isLatest && patient.recorder == .interrupted && audio.stoppedAtMs == nil
        let recovered = isLatest && audio.stoppedAtMs != nil && patient.pauseReason == "reconciled_interruption"
        let gap = audio.audioStatus == "failed"
        let missing = audio.audioStatus == "missing"
        let otherDevice = audio.audioStatus == "unknown"
        pauseLine = isLatest && audio.stoppedAtMs != nil && !recovered
            ? patient.pauseReason.map { Copy.Recorder.paused(reason: $0) } : nil
        notices = [
            interrupted ? .interrupted : nil,
            recovered ? .recovered : nil,
            gap ? .gap : nil,
            missing ? .noAudio : nil,
            otherDevice ? .otherDevice : nil
        ].compactMap { $0 }

        let recorded: PipelineStage.State
        let uploaded: PipelineStage.State
        switch audio.audioStatus {
        case "recorded": (recorded, uploaded) = (.done, .waiting)
        case "uploaded", "transcribed": (recorded, uploaded) = (.done, .done)
        case "failed": (recorded, uploaded) = (.done, .failed)
        case "missing": (recorded, uploaded) = (.failed, .blocked)
        default: (recorded, uploaded) = (.unconfirmed, .unconfirmed)
        }

        // A partial transcript can still be assembled and merged. Keep those facts visible
        // even when the audio ledger reports a gap.
        let transcribed: PipelineStage.State = if audio.transcriptReady { .done }
            else if missing { .blocked }
            else if otherDevice { .unconfirmed }
            else { .waiting }
        let merged: PipelineStage.State = if audio.summarized { .done }
            else if missing && !audio.transcriptReady { .blocked }
            else { .waiting }
        stages = [
            PipelineStage(Copy.Encounter.recorded, recorded),
            PipelineStage(Copy.Encounter.uploaded, uploaded),
            PipelineStage(Copy.Encounter.transcribed, transcribed),
            PipelineStage(Copy.Encounter.merged, merged)
        ]
    }
}
