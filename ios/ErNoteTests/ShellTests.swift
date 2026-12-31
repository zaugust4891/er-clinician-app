#if DEBUG
import XCTest
import ErNoteKit
@testable import ErNote

final class ShellTests: XCTestCase {
    @MainActor
    func testSeededScenariosAndCapabilities() {
        for scenario in FixtureDeviceService.Scenario.allCases {
            let fixture = FixtureDeviceService(scenario: scenario)
            XCTAssertEqual(fixture.snapshot, FixtureDeviceService(scenario: scenario).snapshot)
            XCTAssertNotNil(fixture.snapshot.shiftID)
            XCTAssertEqual(fixture.snapshot.patients.count, [.emptyShift, .savedDefinitions].contains(scenario) ? 0 : 5)
        }
        var capabilities = DeviceCapabilities()
        capabilities.reassignment = true
        XCTAssertEqual(FixtureDeviceService(scenario: .fivePatients, capabilities: capabilities).capabilities, capabilities)
        XCTAssertEqual(UnavailableDeviceService().capabilities, DeviceCapabilities())
        XCTAssertTrue(FixtureDeviceService(scenario: .derivedDocumentReady).snapshot.patients.contains { !$0.derivedDocuments.isEmpty })
    }

    @MainActor
    func testRosterAndNavigationPreserveRecording() async {
        let fixture = FixtureDeviceService(scenario: .fivePatients)
        let model = WorkspaceModel(service: fixture)
        let router = Router()
        let rows = RosterRow.rows(model.snapshot)
        XCTAssertEqual(rows.map(\.id), model.snapshot.patients.map(\.id))
        XCTAssertTrue(rows[0].active)
        XCTAssertEqual(rows[0].status, "Recording")
        router.path.append(.patient(rows[1].id))
        XCTAssertEqual(router.viewedPatientID, rows[1].id)
        XCTAssertEqual(RecorderPresentation.current(model.snapshot)?.id, rows[0].id)
        XCTAssertEqual(model.snapshot.selectedPatientID, rows[0].id)
        await model.startRecording(for: rows[1].id)
        XCTAssertEqual(RecorderPresentation.current(model.snapshot)?.id, rows[1].id)
        XCTAssertEqual(model.snapshot.patients[0].recorder, .paused)
        router.path.removeAll()
        XCTAssertNil(router.viewedPatientID)
    }

    @MainActor
    func testRecorderReasonsAndConsent() {
        let fixture = FixtureDeviceService(scenario: .fivePatients)
        var patient = fixture.snapshot.patients[1]
        patient.consent = .declined
        patient.pauseReason = "audio_interrupted"
        let blocked = RecorderPresentation(patient, in: fixture.snapshot, capabilities: fixture.capabilities)
        XCTAssertFalse(blocked.canStart)
        XCTAssertNotNil(blocked.hint)
        patient.pauseReason = "patient_switch"
        patient.captureMode = .soloDictation
        let solo = RecorderPresentation(patient, in: fixture.snapshot, capabilities: fixture.capabilities)
        XCTAssertTrue(solo.canStart)
        XCTAssertNotEqual(solo.line, blocked.line)
        XCTAssertEqual(solo.action, "Switch and record")
    }

    @MainActor
    func testSyncAndCloseoutCounts() {
        // 5.3.5: the counts moved into the offline banner (SyncSummaryTests).
        let queue = SyncSummary(FixtureDeviceService(scenario: .offlineQueue).snapshot)
        XCTAssertEqual(queue.label, "Offline")
        XCTAssertNil(queue.detail)
        XCTAssertTrue(queue.banner?.detail.contains("11 changes queued") == true)
        XCTAssertEqual(SyncSummary(FixtureDeviceService(scenario: .syncConflict).snapshot).label, "Sync conflict")
        let counts = CloseoutCounts(FixtureDeviceService(scenario: .mdmRunning).snapshot)
        XCTAssertEqual(counts.signed, 1)
        XCTAssertEqual(counts.unsigned, 4)
        XCTAssertEqual(counts.processing, 1)
        XCTAssertEqual(CloseoutCounts(FixtureDeviceService(scenario: .signed).snapshot).signed, 2)
        XCTAssertEqual(CloseoutCounts(DeviceSnapshot()).unsigned, 0)
    }

    @MainActor
    func testErrorsStayWithIssuingActionAndPatient() async {
        let model = WorkspaceModel(service: FixtureDeviceService())
        let unknown = UUID()
        await model.setConsent(.granted, for: unknown)
        XCTAssertNotNil(model.errors[.consent(unknown)])
        XCTAssertNil(model.errors[.consent(UUID())])
        let preference = SavedPreference(name: "Exam", section: .exam, instructions: "Synthetic")
        await model.savePreference(preference)
        XCTAssertNil(model.errors[.preference(preference.id)])
        XCTAssertNotNil(model.errors[.consent(unknown)])
        XCTAssertFalse(model.isWorking)
    }
}
#endif
