#if DEBUG
import XCTest
import ErNoteKit
@testable import ErNote

@MainActor
final class CloseoutPresentationTests: XCTestCase {
    func testOutstandingAndDoneUseTheWholeShift() {
        let model = WorkspaceModel(service: FixtureDeviceService(scenario: .processing))
        model.boardFilter = .signed
        let closeout = CloseoutPresentation(model.snapshot)
        XCTAssertEqual(closeout.counts.signed, 1)
        XCTAssertEqual(closeout.counts.unsigned, 4)
        XCTAssertEqual(closeout.counts.processing, 3)
        XCTAssertEqual(closeout.outstanding.map(\.row.label), ["RM 7", "RM 4", "RM 12", "RM 3"])
        XCTAssertEqual(closeout.outstanding.map(\.row.status), [
            "Awaiting transcript", "Waiting to upload", "Awaiting merge", "Ready to sign"
        ])
        XCTAssertTrue(closeout.outstanding.allSatisfy { $0.tab == .note })
        XCTAssertEqual(closeout.done.map(\.label), ["Hall 2"])
        XCTAssertEqual(closeout.endTitle, "End shift with 4 unsigned notes")
    }

    func testSignedRowWithPendingWorkStaysOutstanding() {
        var snapshot = FixtureDeviceService(scenario: .processing).snapshot
        snapshot.patients[0].phase = .signed
        snapshot.patients[0].encounters = snapshot.patients[1].encounters
        let closeout = CloseoutPresentation(snapshot)
        XCTAssertEqual(closeout.counts.signed, 2)
        XCTAssertEqual(closeout.counts.processing, 3)
        XCTAssertEqual(closeout.outstanding.first?.row.label, "RM 7")
        XCTAssertEqual(closeout.done.map(\.label), ["Hall 2"])
    }

    func testCompleteEmptyAndSingular() {
        var snapshot = FixtureDeviceService(scenario: .closeoutComplete).snapshot
        let complete = CloseoutPresentation(snapshot)
        XCTAssertTrue(complete.outstanding.isEmpty)
        XCTAssertEqual(complete.done.count, 5)
        XCTAssertEqual(complete.endTitle, "End shift")
        XCTAssertFalse(complete.syncUnverified)

        snapshot.patients.removeAll()
        let empty = CloseoutPresentation(snapshot)
        XCTAssertTrue(empty.outstanding.isEmpty)
        XCTAssertTrue(empty.done.isEmpty)
        XCTAssertEqual(empty.endTitle, "End shift")

        snapshot.patients = [PatientView(id: UUID(), displayLabel: "", chiefComplaint: "Synthetic")]
        XCTAssertEqual(CloseoutPresentation(snapshot).endTitle, "End shift with 1 unsigned note")
    }

    func testOfflineCountsAndRecordingRecoveryShortcut() {
        let offline = CloseoutPresentation(FixtureDeviceService(scenario: .offlineQueue).snapshot)
        XCTAssertTrue(offline.syncUnverified)
        XCTAssertFalse(offline.localOnly)
        XCTAssertEqual(offline.recording?.label, "RM 7")
        XCTAssertEqual(offline.counts.unsigned, 4)

        let interrupted = CloseoutPresentation(FixtureDeviceService(scenario: .interrupted).snapshot)
        XCTAssertNil(interrupted.recording)
        XCTAssertEqual(interrupted.outstanding.first?.tab, .overview)
        XCTAssertEqual(interrupted.outstanding.first?.row.status, "Recording interrupted")
    }

    func testUnfinishedStopOpensRecordEvenWhenSigned() {
        var snapshot = FixtureDeviceService(scenario: .stopping).snapshot
        let stopping = CloseoutPresentation(snapshot)
        XCTAssertNil(stopping.recording)
        XCTAssertEqual(stopping.outstanding.first?.row.status, "Stopping")
        XCTAssertEqual(stopping.outstanding.first?.tab, .overview)
        XCTAssertEqual(stopping.outstanding.first?.action, "Open recording")
        XCTAssertEqual(stopping.outstanding.last?.tab, .note)
        XCTAssertEqual(stopping.outstanding.last?.action, "Review note")

        snapshot.patients[0].phase = .signed
        XCTAssertEqual(CloseoutPresentation(snapshot).outstanding.first?.tab, .overview)
    }

    func testSignedNoteWithMissingAudioStaysOutstanding() {
        var snapshot = FixtureDeviceService(scenario: .closeoutComplete).snapshot
        snapshot.patients[0].encounters = [EncounterDto(
            id: UUID().uuidString, number: 1, solo: false, startedAtMs: 1000, stoppedAtMs: 2000,
            audioStatus: "missing", transcriptReady: false, summarized: false
        )]
        let closeout = CloseoutPresentation(snapshot)
        XCTAssertEqual(closeout.outstanding.map(\.row.status), ["Check audio"])
        XCTAssertEqual(closeout.done.count, 4)
        XCTAssertEqual(closeout.counts.unsigned, 0)
        XCTAssertEqual(closeout.endTitle, "End shift")
    }

    func testIdleNoteIsIncompleteOnlyInCloseoutAndCountsStayLocal() {
        var patient = PatientView(id: UUID(), displayLabel: "RM 4", chiefComplaint: "Synthetic")
        patient.phase = .idle
        var snapshot = DeviceSnapshot(shiftID: UUID(), patients: [patient, patient])
        snapshot.sync.status = "not_connected"
        let closeout = CloseoutPresentation(snapshot)
        XCTAssertEqual(closeout.outstanding.map(\.row.status), ["Note incomplete", "Note incomplete"])
        XCTAssertEqual(RosterRow.rows(snapshot).map(\.status), ["Between encounters", "Between encounters"])
        XCTAssertTrue(closeout.localOnly)
        XCTAssertTrue(closeout.syncUnverified)
        XCTAssertEqual(closeout.endTitle, "End shift with 2 unsigned notes")
        XCTAssertEqual(closeout.shortEndTitle, "End shift with 2 unsigned")
    }

    func testEndFailureKeepsRosterAndStaysScopedToCloseout() async {
        let model = WorkspaceModel(service: FixtureDeviceService(scenario: .closeoutFailure))
        let openShift = model.snapshot.shiftID
        await model.endShift()
        XCTAssertEqual(model.snapshot.shiftID, openShift)
        XCTAssertEqual(CloseoutPresentation(model.snapshot).counts.unsigned, 4)
        XCTAssertNotNil(model.errors[.endShift])
        XCTAssertFalse(model.isWorking)
    }

    func testEndedLocalShiftStaysClosedAfterReopeningStore() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let database = directory.appendingPathComponent("device.sqlite")
        let account = "synthetic-closeout"
        let service = RustDeviceService(databaseURL: database, accountScope: account)
        let model = WorkspaceModel(service: service)
        await model.load()
        await model.startShift()
        XCTAssertNotNil(model.snapshot.shiftID)
        let first = await model.createPatient(displayLabel: "RM 9", chiefComplaint: "Synthetic")
        let second = await model.createPatient(displayLabel: "RM 2", chiefComplaint: "Synthetic")
        XCTAssertNotNil(first)
        XCTAssertNotNil(second)
        XCTAssertEqual(CloseoutPresentation(model.snapshot).counts.unsigned, 2)

        await model.endShift()
        XCTAssertNil(model.errors[.endShift])
        XCTAssertNil(model.snapshot.shiftID)
        try await service.close()

        let reopened = RustDeviceService(databaseURL: database, accountScope: account)
        try await reopened.load()
        XCTAssertNil(reopened.snapshot.shiftID)
        XCTAssertNil(reopened.snapshot.selectedPatientID)
        XCTAssertTrue(reopened.snapshot.patients.isEmpty)
        try await reopened.close()
    }
}
#endif
