#if DEBUG
import ErNoteDesign
import ErNoteKit
import XCTest
@testable import ErNote

@MainActor
final class SignPresentationTests: XCTestCase {
    func testAttestationAndReceiptBelongToTheViewedVersionOnly() async {
        let model = WorkspaceModel(service: FixtureDeviceService(scenario: .pendingSignOff))
        let before = model.snapshot
        let visit = before.patients[2]
        let sheet = SignPresentation(patientID: visit.id, version: visit.noteVersion, in: before)
        XCTAssertEqual(sheet.state, .ready)
        XCTAssertEqual(Copy.Sign.version(sheet.version), "Note version 3")
        XCTAssertEqual(sheet.sources.map(\.title), ["HPI", "Medical decision making"])
        XCTAssertEqual(sheet.sources.map(\.detail), ["version 1 · from encounter 1", "version 2 · from encounter 1"])
        XCTAssertEqual(sheet.block(attested: false), Copy.Sign.confirm)
        XCTAssertNil(sheet.block(attested: true))
        await model.sign(for: visit.id, version: sheet.version, attested: false)
        XCTAssertEqual(model.snapshot, before)
        await model.sign(for: visit.id, version: sheet.version, attested: true)
        XCTAssertNil(model.errors[.sign(visit.id)])
        let signed = model.snapshot
        XCTAssertEqual(signed.patients[2].phase, .signed)
        XCTAssertEqual(signed.patients[2].noteVersion, visit.noteVersion + 1)
        XCTAssertEqual(signed.patients[2].sections, visit.sections)
        XCTAssertEqual(signed.patients[0], before.patients[0])
        XCTAssertEqual(signed.selectedPatientID, before.selectedPatientID)
        XCTAssertEqual(signed.patients[3], before.patients[3])
        XCTAssertEqual(SignPresentation(patientID: visit.id, version: sheet.version, in: signed).state,
                       .signed(confirmed: true))
        await model.sign(for: visit.id, version: sheet.version, attested: true)
        XCTAssertNotNil(model.errors[.sign(visit.id)])
        XCTAssertEqual(model.snapshot, signed)
    }

    func testOfflineSigningQueuesOnceAndDoesNotDowngradeAnotherSignature() async {
        let model = WorkspaceModel(service: FixtureDeviceService(scenario: .offlineQueue))
        let visit = model.snapshot.patients[3]
        let queued = model.snapshot.sync.queued
        await model.sign(for: visit.id, version: visit.noteVersion, attested: true)
        XCTAssertEqual(model.snapshot.sync.queued, queued + 1)
        XCTAssertEqual(model.snapshot.sync.status, "offline")
        let receipt = SignPresentation(patientID: visit.id, version: visit.noteVersion, in: model.snapshot)
        XCTAssertEqual(receipt.state, .signed(confirmed: false))
        let other = model.snapshot.patients[4]
        XCTAssertEqual(SignPresentation(patientID: other.id, version: other.noteVersion, in: model.snapshot).state,
                       .signed(confirmed: true))
    }

    func testLateChangeBlocksAnOpenSheetAndAStaleCommand() async throws {
        let service: any DeviceService = FixtureDeviceService(scenario: .pendingSignOff)
        let model = WorkspaceModel(service: service)
        let visit = model.snapshot.patients[2]
        try await service.updateNote("Scratch only", for: visit.id)
        try await service.recordDataReviewed("Another chart", for: model.snapshot.patients[1].id)
        XCTAssertEqual(service.snapshot.patients[2].noteVersion, visit.noteVersion)
        try await service.recordDataReviewed("New information", for: visit.id)
        let changed = service.snapshot
        XCTAssertEqual(SignPresentation(patientID: visit.id, version: visit.noteVersion, in: changed).state,
                       .unavailable(Copy.Sign.changed))
        await model.sign(for: visit.id, version: visit.noteVersion, attested: true)
        XCTAssertEqual(model.failures[.sign(visit.id)], .conflict)
        XCTAssertNil(model.errors[.sign(changed.patients[1].id)])
        XCTAssertEqual(model.snapshot, changed)
    }

    func testOnlyPendingNotesWithNoUnsavedStopCanSign() async {
        let service = FixtureDeviceService(scenario: .stopping)
        let model = WorkspaceModel(service: service)
        let before = model.snapshot
        for visit in before.patients {
            let sheet = SignPresentation(patientID: visit.id, version: visit.noteVersion, in: before)
            XCTAssertNotNil(sheet.block(attested: true))
            if visit.phase == .pendingSignOff {
                XCTAssertEqual(sheet.block(attested: true), Copy.SwitchPatient.stopping("RM 7"))
            }
            await model.sign(for: visit.id, version: visit.noteVersion, attested: true)
            XCTAssertNotNil(model.errors[.sign(visit.id)])
            XCTAssertEqual(model.snapshot, before)
        }
        XCTAssertEqual(SignPresentation(patientID: UUID(), version: 0, in: before).state,
                       .unavailable(Copy.Sign.unavailable))
    }

    func testSourcesIncludeManualEditsAndChartFallbacksWithoutScratchText() async throws {
        let service: any DeviceService = FixtureDeviceService(scenario: .fivePatients)
        let visit = service.snapshot.patients[2]
        try await service.updateNote("Private scratch text", for: visit.id)
        try await service.recordDataReviewed("Synthetic review", for: visit.id)
        try await service.setDisposition(.ama, for: visit.id)
        try await service.saveSection("Edited HPI", replacing: NoteSectionRevision("hpi", in: visit))
        try await service.reviewReady(for: visit.id)
        let ready = service.snapshot.patients[2]
        let sheet = SignPresentation(patientID: visit.id, version: ready.noteVersion, in: service.snapshot)
        XCTAssertEqual(sheet.sources.map(\.id), ["hpi", "results", "mdm", "disposition"])
        XCTAssertEqual(sheet.sources.map(\.detail), [
            "version 2 · edited by hand · from encounter 1", Copy.Sign.results,
            "version 2 · from encounter 1", Copy.Sign.disposition
        ])
    }
}
#endif
