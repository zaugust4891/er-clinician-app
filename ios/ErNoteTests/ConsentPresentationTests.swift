#if DEBUG
import XCTest
import ErNoteDesign
import ErNoteKit
@testable import ErNote

/// Tasks 5.5.1 and 5.5.2: the consent sheet shows one visit's own consent and mode, locks them
/// exactly when the core would refuse, and says before the tap which answer pauses a recording.
@MainActor
final class ConsentPresentationTests: XCTestCase {
    private func sheet(_ service: FixtureDeviceService, _ index: Int) -> ConsentPresentation {
        ConsentPresentation(service.snapshot.patients[index], in: service.snapshot, capabilities: service.capabilities)
    }

    // MARK: One visit

    func testANewVisitStartsUnaskedWithSoloOfferedAndRecordWaitingOnConsent() throws {
        let fixture = FixtureDeviceService(scenario: .emptyShift)
        _ = fixture.createPatient(displayLabel: "RM 9", chiefComplaint: "Synthetic ankle pain")
        let sheet = sheet(fixture, 0)
        XCTAssertEqual(sheet.label, "RM 9")
        XCTAssertEqual(sheet.complaint, "Synthetic ankle pain")
        XCTAssertEqual(sheet.consent, .unknown)
        XCTAssertEqual(sheet.recorded, "Not recorded for this visit")
        XCTAssertEqual(sheet.mode, .ambient)
        XCTAssertTrue(sheet.offersSolo)
        XCTAssertNil(sheet.consentLock)
        XCTAssertNil(sheet.modeLock)
        XCTAssertNil(sheet.pauses)
        let record = try XCTUnwrap(sheet.record)
        XCTAssertEqual(record.title, "Record")
        XCTAssertFalse(record.isEnabled)
        // The panel explains consent, so the dock only names the gap.
        XCTAssertEqual(sheet.caption, Copy.Action.pinnedConsent)
        XCTAssertEqual(sheet.pinnedCaption, Copy.Action.pinnedConsent)
    }

    func testAnAnswerIsStampedAndBelongsToThatVisitAlone() async throws {
        let fixture = FixtureDeviceService(scenario: .emptyShift)
        let first = fixture.createPatient(displayLabel: "RM 9", chiefComplaint: "Synthetic")
        _ = fixture.createPatient(displayLabel: "RM 2", chiefComplaint: "Synthetic")
        let model = WorkspaceModel(service: fixture)
        await model.setConsent(.granted, for: first)
        XCTAssertNil(model.errors[.consent(first)])
        XCTAssertEqual(model.snapshot.patients.map(\.consent), [.granted, .unknown], "consent never carries over")
        XCTAssertNotNil(model.snapshot.patients[0].consentRecordedAt)
        XCTAssertNil(model.snapshot.patients[1].consentRecordedAt)
        XCTAssertTrue(sheet(fixture, 0).recorded.hasPrefix("Recorded "))
        XCTAssertEqual(sheet(fixture, 1).recorded, "Not recorded for this visit")
        XCTAssertFalse(sheet(fixture, 0).offersSolo)
        XCTAssertTrue(sheet(fixture, 1).offersSolo)
    }

    func testSoloDictationRecordsWithoutConsentAndStopsOffering() async throws {
        let fixture = FixtureDeviceService(scenario: .emptyShift)
        let id = fixture.createPatient(displayLabel: "RM 9", chiefComplaint: "Synthetic")
        let model = WorkspaceModel(service: fixture)
        await model.setConsent(.declined, for: id)
        await model.setCaptureMode(.soloDictation, for: id)
        let sheet = sheet(fixture, 0)
        XCTAssertEqual(sheet.consent, .declined)
        XCTAssertEqual(sheet.mode, .soloDictation)
        XCTAssertFalse(sheet.offersSolo)
        XCTAssertEqual(sheet.record?.isEnabled, true)
        XCTAssertNil(sheet.caption)
    }

    // MARK: Another patient recording

    func testAnotherPatientsRecordingLocksNothingAndIsNamedBeforeItStops() throws {
        let fixture = FixtureDeviceService(scenario: .fivePatients)
        let sheet = sheet(fixture, 1)
        XCTAssertEqual(sheet.label, "RM 4")
        XCTAssertNil(sheet.consentLock)
        XCTAssertNil(sheet.modeLock, "other patients can be prepared while one records")
        XCTAssertNil(sheet.pauses, "RM 4's answers never pause RM 7")
        let record = try XCTUnwrap(sheet.record)
        XCTAssertEqual(record.title, "Switch and record")
        XCTAssertTrue(record.isEnabled)
        XCTAssertEqual(sheet.caption, "Switch and record stops the RM 7 recording.")
        XCTAssertEqual(sheet.pinnedCaption, "Stops RM 7.")
        XCTAssertEqual(sheet.stopsRecordingID, fixture.snapshot.patients[0].id)
    }

    // MARK: This patient recording

    func testTheRecordedPatientsModeIsFixedAndTheirWithdrawalNamesThePause() {
        let fixture = FixtureDeviceService(scenario: .fivePatients)
        let sheet = sheet(fixture, 0)
        XCTAssertEqual(sheet.pauses, "RM 7")
        XCTAssertEqual(sheet.modeLock, Copy.Mode.lockedRecording("RM 7"))
        XCTAssertNil(sheet.consentLock, "withdrawing consent must stay possible while recording")
        XCTAssertNil(sheet.record, "the sheet is about consent alone while this patient records")
        XCTAssertEqual(sheet.recorderLine, Copy.Recorder.recording(soloDictation: false))
    }

    func testRevokingWhileRecordingPausesThatRecordingLikeTheCore() async throws {
        let fixture = FixtureDeviceService(scenario: .fivePatients)
        let model = WorkspaceModel(service: fixture)
        let live = model.snapshot.patients[0].id
        await model.setConsent(.revoked, for: live)
        XCTAssertNil(model.errors[.consent(live)])
        let patient = model.snapshot.patients[0]
        XCTAssertEqual(patient.recorder, .paused)
        XCTAssertEqual(patient.pauseReason, "consent_changed")
        XCTAssertNil(RecorderPresentation.current(model.snapshot))
        let sheet = sheet(fixture, 0)
        XCTAssertNil(sheet.pauses)
        XCTAssertNil(sheet.modeLock)
        XCTAssertEqual(sheet.record?.isEnabled, false, "ambient now needs consent again")
        XCTAssertTrue(sheet.offersSolo)
    }

    func testDecliningPausesASoloRecordingToo() async throws {
        let fixture = FixtureDeviceService(scenario: .emptyShift)
        let id = fixture.createPatient(displayLabel: "RM 9", chiefComplaint: "Synthetic")
        let model = WorkspaceModel(service: fixture)
        await model.setCaptureMode(.soloDictation, for: id)
        let started = await model.startRecording(for: id)
        XCTAssertEqual(started, .switched)
        XCTAssertEqual(sheet(fixture, 0).pauses, "RM 9", "the answer would pause it, so it says so")
        await model.setConsent(.declined, for: id)
        XCTAssertEqual(model.snapshot.patients[0].recorder, .paused)
        XCTAssertEqual(model.snapshot.patients[0].pauseReason, "consent_changed")
    }

    // MARK: Refusals

    func testAnUnsavedStopLocksBothEverywhereUntilItLands() async throws {
        let fixture = FixtureDeviceService(scenario: .stopping)
        let stopping = Copy.SwitchPatient.stopping("RM 7")
        for index in [0, 1] {
            let sheet = sheet(fixture, index)
            XCTAssertEqual(sheet.consentLock, stopping, "\(index)")
            XCTAssertEqual(sheet.modeLock, stopping, "\(index)")
            XCTAssertFalse(sheet.offersSolo)
        }
        XCTAssertNil(sheet(fixture, 0).record)
        XCTAssertEqual(sheet(fixture, 1).record?.disabledReason, stopping)
        XCTAssertEqual(sheet(fixture, 1).pinnedCaption, Copy.SwitchPatient.pinnedStopping("RM 7"))
        // The fixture refuses as the core does.
        let other = fixture.snapshot.patients[1].id
        XCTAssertThrowsError(try fixture.setConsent(.revoked, for: other))
        XCTAssertThrowsError(try fixture.setCaptureMode(.soloDictation, for: other))
        XCTAssertEqual(fixture.snapshot.patients[1].consent, .granted)
    }

    func testAnInterruptedRecordingLocksOnlyItsOwnVisit() {
        let fixture = FixtureDeviceService(scenario: .interrupted)
        let own = sheet(fixture, 0)
        XCTAssertEqual(own.consentLock, Copy.SwitchPatient.recover("RM 7"))
        XCTAssertEqual(own.modeLock, Copy.SwitchPatient.recover("RM 7"))
        XCTAssertNil(own.record)
        XCTAssertEqual(own.recorderLine, Copy.Recorder.interrupted)
        let other = sheet(fixture, 1)
        XCTAssertNil(other.consentLock)
        XCTAssertNil(other.modeLock)
        XCTAssertEqual(other.record?.disabledReason, Copy.SwitchPatient.recover("RM 7"))
        XCTAssertThrowsError(try fixture.setConsent(.revoked, for: fixture.snapshot.patients[0].id))
    }

    func testASignedNoteFixesConsentAndMode() throws {
        let fixture = FixtureDeviceService(scenario: .fivePatients)
        let sheet = sheet(fixture, 4)
        XCTAssertEqual(sheet.consentLock, Copy.Consent.lockedSigned)
        XCTAssertEqual(sheet.modeLock, Copy.Recorder.signedHint)
        XCTAssertEqual(sheet.record?.disabledReason, Copy.Recorder.signedHint)
        let signed = fixture.snapshot.patients[4].id
        XCTAssertThrowsError(try fixture.setConsent(.revoked, for: signed))
        XCTAssertThrowsError(try fixture.setCaptureMode(.soloDictation, for: signed))
    }

    func testAResumeSaysWhyTheLastRecordingStopped() async throws {
        let fixture = FixtureDeviceService(scenario: .fivePatients)
        let model = WorkspaceModel(service: fixture)
        await model.selectPatient(model.snapshot.patients[1].id)
        let sheet = sheet(fixture, 0)
        XCTAssertEqual(sheet.record?.title, "Resume")
        XCTAssertEqual(sheet.caption, "Stopped when you switched patients")
    }

    // MARK: Device core

    /// The real core stamps the answer and stores it against the named policy version.
    func testRealCoreStampsTheAnswer() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let service = RustDeviceService(databaseURL: folder.appendingPathComponent("device.sqlite"), accountScope: "synthetic-consent")
        let model = WorkspaceModel(service: service)
        await model.load()
        await model.startShift()
        let created = await model.createPatient(displayLabel: "RM 1", chiefComplaint: "Synthetic")
        let id = try XCTUnwrap(created)
        XCTAssertNil(model.snapshot.patients[0].consentRecordedAt)
        let before = Date().addingTimeInterval(-1)
        await model.setConsent(.declined, for: id)
        XCTAssertNil(model.errors[.consent(id)])
        let stamped = try XCTUnwrap(model.snapshot.patients[0].consentRecordedAt)
        XCTAssertGreaterThanOrEqual(stamped, before)
        XCTAssertLessThanOrEqual(stamped, Date().addingTimeInterval(1))
        XCTAssertEqual(model.snapshot.patients[0].consent, .declined)
        XCTAssertFalse(ConsentPolicy.version.isEmpty)
        XCTAssertLessThanOrEqual(ConsentPolicy.version.utf8.count, 128, "the core's limit")
        try await service.close()
    }
}
#endif
