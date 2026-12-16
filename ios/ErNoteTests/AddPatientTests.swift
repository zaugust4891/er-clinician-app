#if DEBUG
import XCTest
import ErNoteDesign
import ErNoteKit
@testable import ErNote

@MainActor
final class AddPatientTests: XCTestCase {
    func testComplaintIsRequiredAndRoomIsOptional() {
        for blank in ["", " \t\n", "\u{2003}"] {
            XCTAssertEqual(AddPatientDraft(complaint: blank, room: "4").issue, Copy.AddPatient.missing)
        }
        let draft = AddPatientDraft(complaint: "  Left wrist PAIN\n", room: "  \n")
        XCTAssertNil(draft.issue)
        XCTAssertEqual(draft.displayLabel, "")
        XCTAssertEqual(draft.complaint, "  Left wrist PAIN\n")
        XCTAssertEqual(AddPatientDraft(room: " RM 9 ").displayLabel, "RM 9")
    }

    func testUTF8BoundariesAndInvalidCharactersAreFieldSpecific() {
        var draft = AddPatientDraft(
            complaint: String(repeating: "é", count: 512),
            room: String(repeating: "🟦", count: 32)
        )
        XCTAssertNil(draft.issue)
        draft.complaint += "a"
        draft.room += "b"
        XCTAssertEqual(draft.complaintError, Copy.AddPatient.shortenComplaint)
        XCTAssertEqual(draft.roomError, Copy.AddPatient.shortenRoom)
        XCTAssertEqual(draft.complaint.utf8.count, 1_025)
        draft.complaint = "Pain"
        XCTAssertEqual(draft.issue, Copy.AddPatient.shortenRoom)
        draft.room = "A\0"
        XCTAssertEqual(draft.roomError, Copy.AddPatient.invalidCharacter)
        draft.complaint = "Pain\0"
        XCTAssertEqual(draft.complaintError, Copy.AddPatient.invalidCharacter)
    }

    func testOfflineCreationUsesReturnedVisitAndLeavesRecordingAlone() async throws {
        let model = WorkspaceModel(service: FixtureDeviceService(scenario: .offlineQueue))
        let live = try XCTUnwrap(RecorderPresentation.current(model.snapshot))
        model.boardFilter = .signed
        let id = await model.createPatient(displayLabel: live.label, chiefComplaint: live.complaint)
        let patient = try XCTUnwrap(model.snapshot.patients.last)
        XCTAssertEqual(patient.id, id)
        XCTAssertNotEqual(live.id, id)
        XCTAssertEqual(patient.consent, .unknown)
        XCTAssertEqual(patient.recorder, .ready)
        XCTAssertEqual(model.snapshot.selectedPatientID, live.id)
        XCTAssertEqual(RecorderPresentation.current(model.snapshot)?.id, live.id)
        XCTAssertEqual(model.boardFilter, .all)
        XCTAssertEqual(model.snapshot.sync.status, "offline")
    }

    func testRetryAtBothByteLimitsPersistsTheExactVisitWithoutSync() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("device.sqlite")
        let service = RustDeviceService(databaseURL: url, accountScope: "synthetic-add-patient")
        let model = WorkspaceModel(service: service)
        await model.load()
        let draft = AddPatientDraft(
            complaint: String(repeating: "é", count: 512),
            room: String(repeating: "R", count: 128)
        )
        XCTAssertNil(draft.issue)
        // A closed shift rejects the save. Retry the same draft after opening one.
        let rejected = await model.createPatient(displayLabel: draft.displayLabel, chiefComplaint: draft.complaint)
        XCTAssertNil(rejected)
        XCTAssertNotNil(model.errors[.createPatient])
        await model.startShift()
        let id = await model.createPatient(displayLabel: draft.displayLabel, chiefComplaint: draft.complaint)
        XCTAssertNotNil(id)
        XCTAssertNil(model.errors[.createPatient])
        try await service.close()

        let reopened = RustDeviceService(databaseURL: url, accountScope: "synthetic-add-patient")
        try await reopened.load()
        XCTAssertEqual(reopened.snapshot.patients.count, 1)
        let visit = try XCTUnwrap(reopened.snapshot.patients.first)
        XCTAssertEqual(visit.id, id)
        XCTAssertEqual(visit.chiefComplaint, draft.complaint)
        XCTAssertEqual(visit.displayLabel, draft.room)
        XCTAssertNil(reopened.snapshot.selectedPatientID)
        try await reopened.close()
    }

    func testLocalFailureReturnsNoIDAndKeepsFilter() async {
        let model = WorkspaceModel(service: UnavailableDeviceService())
        model.boardFilter = .signed
        let id = await model.createPatient(displayLabel: "", chiefComplaint: "Synthetic")
        XCTAssertNil(id)
        XCTAssertNotNil(model.errors[.createPatient])
        XCTAssertEqual(model.boardFilter, .signed)
        XCTAssertTrue(model.snapshot.patients.isEmpty)
    }
}
#endif
