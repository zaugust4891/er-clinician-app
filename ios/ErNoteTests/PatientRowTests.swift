#if DEBUG
import XCTest
import ErNoteKit
import ErNoteDesign
@testable import ErNote

@MainActor
final class PatientRowTests: XCTestCase {
    func testVisitAndRecordingClocksAreIndependent() throws {
        let now = Date(timeIntervalSince1970: 1_790_000_252)
        let snapshot = FixtureDeviceService(scenario: .fivePatients, referenceDate: now).snapshot
        let rows = RosterRow.rows(snapshot)
        let live = try XCTUnwrap(rows.first)
        XCTAssertEqual(live.elapsed(at: now), 342)
        XCTAssertEqual(live.status(at: now), "Recording 04:12")
        XCTAssertEqual(live.status(at: now.addingTimeInterval(3600)), "Recording 1:04:12")
        XCTAssertNil(live.elapsed(at: now.addingTimeInterval(-500)))
        XCTAssertEqual(live.status(at: now.addingTimeInterval(-500)), "Recording")
        XCTAssertEqual(rows.map(\.phase), [.encountering, .idle, .finalizing, .pendingSignOff, .signed])
        XCTAssertEqual(rows[2].status, "Draft awaiting review")
        XCTAssertEqual(rows[3].status, "Ready to sign")
        XCTAssertEqual(rows[4].status, "Note locked")
    }

    func testActiveDoesNotMeanRecordingAndComplaintStaysVerbatim() throws {
        let patient = PatientView(id: UUID(), displayLabel: "", chiefComplaint: "L ankle / 2 DAYS")
        let snapshot = DeviceSnapshot(selectedPatientID: patient.id, patients: [patient])
        let row = try XCTUnwrap(RosterRow.rows(snapshot).first)
        XCTAssertTrue(row.active)
        XCTAssertEqual(row.label, "Patient 1")
        XCTAssertEqual(row.complaint, patient.chiefComplaint)
        XCTAssertEqual(row.phase, .registered)
        XCTAssertEqual(row.encounterCount, 0)
        XCTAssertNil(row.elapsed(at: .now))
        XCTAssertEqual(row.status(at: .now), "No encounters yet")
    }

    func testDeviceQueueNeverBecomesAPatientCount() {
        var snapshot = FixtureDeviceService(scenario: .offlineQueue).snapshot
        snapshot.audio.awaitingUpload = 12
        snapshot.patients[1].encounters = [EncounterDto(
            id: UUID().uuidString, number: 1, solo: false, startedAtMs: 1000, stoppedAtMs: 2000,
            audioStatus: "recorded", transcriptReady: false, summarized: false
        )]
        let rows = RosterRow.rows(snapshot)
        XCTAssertEqual(rows[1].status, "Waiting to upload")
        XCTAssertEqual(rows.filter { $0.status == "Waiting to upload" }.map(\.id), [snapshot.patients[1].id])
        snapshot.patients[1].recorder = .interrupted
        XCTAssertEqual(RosterRow.rows(snapshot)[1].status, "Recording interrupted")
    }

    func testRecorderStatesSetTheStatusAndClockRate() {
        var patient = PatientView(id: UUID(), displayLabel: "RM 4", chiefComplaint: "Synthetic")
        patient.phase = .idle
        patient.recordingStartedAt = .now
        // A recorder that needs attention outranks the draft. A pause does not.
        for (recorder, status, stale, processing) in [
            (RecorderStatus.ready, "Between encounters", "New results", false),
            (.paused, "Recording paused", "New results", false),
            (.waiting, "Waiting", "New results", true),
            (.recording, "Recording", "Recording", false),
            (.pendingStop, "Stopping", "Stopping", false),
            (.interrupted, "Recording interrupted", "Recording interrupted", false)
        ] {
            patient.recorder = recorder
            patient.mdmIsStale = false
            let row = RosterRow.rows(DeviceSnapshot(patients: [patient]))[0]
            XCTAssertEqual(row.status, status)
            XCTAssertEqual(row.processing, processing, status)
            XCTAssertEqual(row.refreshInterval, recorder == .recording ? 1 : 60, status)
            patient.mdmIsStale = true
            XCTAssertEqual(RosterRow.rows(DeviceSnapshot(patients: [patient]))[0].status, stale, status)
        }
        patient.recorder = .ready
        patient.mdmIsStale = false
        patient.phase = .encountering
        XCTAssertEqual(RosterRow.rows(DeviceSnapshot(patients: [patient]))[0].status, "Encounter open")
    }

    func testDraftStateTakesPrecedenceOverPhaseFallback() {
        let running = FixtureDeviceService(scenario: .mdmRunning).snapshot
        let stale = FixtureDeviceService(scenario: .staleDraft).snapshot
        XCTAssertEqual(RosterRow.rows(running)[1].status, "MDM running")
        XCTAssertEqual(RosterRow.rows(stale)[2].status, "New results")
    }
}
#endif
