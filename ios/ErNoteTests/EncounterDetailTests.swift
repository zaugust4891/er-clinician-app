import ErNoteDesign
import ErNoteKit
import XCTest
@testable import ErNote

@MainActor
final class EncounterDetailTests: XCTestCase {
    private func detail(
        _ status: String, open: Bool = false, transcript: Bool = false, merged: Bool = false,
        recorder: RecorderStatus = .paused, reason: String? = nil
    ) -> EncounterDetailPresentation {
        var patient = PatientView(id: UUID(), displayLabel: "RM 7", chiefComplaint: "Synthetic", recorder: recorder)
        let encounter = EncounterDto(
            id: "segment", number: 1, solo: false, startedAtMs: 0, stoppedAtMs: open ? nil : 2000,
            audioStatus: status, transcriptReady: transcript, summarized: merged
        )
        patient.encounters = [encounter]
        patient.pauseReason = reason
        return EncounterDetailPresentation(encounter, in: patient)
    }

    func testPipelineUsesASeparateFactForEachMilestone() {
        XCTAssertEqual(detail("recorded").stages.map(\.state), [.done, .waiting, .waiting, .waiting])
        XCTAssertEqual(detail("uploaded").stages.map(\.state), [.done, .done, .waiting, .waiting])
        XCTAssertEqual(detail("transcribed").stages.map(\.state), [.done, .done, .waiting, .waiting])
        XCTAssertEqual(detail("transcribed", transcript: true).stages.map(\.state), [.done, .done, .done, .waiting])
        XCTAssertEqual(detail("transcribed", transcript: true, merged: true).stages.map(\.state),
                       [.done, .done, .done, .done])
        XCTAssertEqual(detail("recorded", reason: "patient_switch").pauseLine,
                       Copy.Recorder.paused(reason: "patient_switch"))
    }

    func testPartialTranscriptAndMergeRemainVisibleAlongsideAGap() {
        let partial = detail("failed", transcript: true, merged: true)
        XCTAssertEqual(partial.notices, [.gap])
        XCTAssertEqual(partial.stages.map(\.state), [.done, .failed, .done, .done])
        XCTAssertEqual(detail("missing").notices, [.noAudio])
        XCTAssertEqual(detail("missing").stages.map(\.state), [.failed, .blocked, .blocked, .blocked])
    }

    func testRecoveryUsesConfirmedAudioAndPreservesTheNoAudioResult() {
        let withChunks = detail("uploaded", open: true, recorder: .interrupted)
        XCTAssertEqual(withChunks.notices, [.interrupted])
        XCTAssertTrue(withChunks.hasSavedAudio)
        XCTAssertFalse(detail("unfinished", open: true, recorder: .interrupted).hasSavedAudio)
        XCTAssertEqual(detail("missing", reason: "reconciled_interruption").notices, [.recovered, .noAudio])
    }

    func testUnknownAudioDoesNotClaimUpload() {
        let detail = detail("unknown", transcript: true, merged: true)
        XCTAssertEqual(detail.notices, [.otherDevice])
        XCTAssertEqual(detail.stages.map(\.state), [.unconfirmed, .unconfirmed, .done, .done])
    }

    func testStartingFromAnEncounterReplacesTheDetailAboveTheSameChart() {
        let id = UUID()
        let router = Router(path: [.patient(id), .encounter(id, encounterID: "segment")])
        router.setTab(.note, for: id)
        XCTAssertEqual(router.viewedPatientID, id)
        router.showRecorder(id)
        XCTAssertEqual(router.path, [.patient(id), .recorder(id)])
        XCTAssertEqual(router.tab(for: id), .note)
    }
}
