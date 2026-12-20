#if DEBUG
import XCTest
import ErNoteDesign
import ErNoteKit
@testable import ErNote

/// Tasks 5.5.3–5.5.4: the pre-record check runs its steps in order and changes nothing before
/// the selection, and the record screen states what the recorder is doing from the snapshot.
@MainActor
final class RecordCheckTests: XCTestCase {
    private func check(_ snapshot: DeviceSnapshot, _ index: Int, expecting: UUID? = nil) -> RecordCheck.Outcome {
        let fixture = FixtureDeviceService(scenario: .fivePatients)
        return RecordCheck.before(
            snapshot.patients[index].id, in: snapshot, capabilities: fixture.capabilities, expecting: expecting
        )
    }

    // MARK: 5.5.3 The order of the checks

    func testShiftComesFirst() {
        var snapshot = FixtureDeviceService(scenario: .fivePatients).snapshot
        snapshot.shiftID = nil
        // RM 3 is awaiting sign-off and RM 4 lacks nothing: no shift outranks both.
        XCTAssertEqual(check(snapshot, 1), .refused(.noShift))
        XCTAssertEqual(check(snapshot, 3), .refused(.noShift))
        XCTAssertEqual(RecordRefusal.noShift.message, Copy.Recorder.noShift)
    }

    func testALockedNoteIsRefusedBeforeConsentIsAsked() {
        var snapshot = FixtureDeviceService(scenario: .fivePatients).snapshot
        snapshot.patients[4].consent = .revoked
        XCTAssertEqual(check(snapshot, 4), .refused(.ineligible(Copy.Recorder.signedHint)))
        XCTAssertEqual(check(snapshot, 3), .refused(.ineligible(Copy.Recorder.pendingSignOffHint)))
    }

    func testAmbientWithoutConsentAsksForConsentAndSoloDoesNot() {
        var snapshot = FixtureDeviceService(scenario: .fivePatients).snapshot
        snapshot.patients[1].consent = .declined
        XCTAssertEqual(check(snapshot, 1), .needsConsent)
        snapshot.patients[1].captureMode = .soloDictation
        XCTAssertEqual(check(snapshot, 1), .proceed)
    }

    func testATapForAnotherRecordingIsRefused() {
        let snapshot = FixtureDeviceService(scenario: .fivePatients).snapshot
        XCTAssertEqual(check(snapshot, 1, expecting: snapshot.patients[0].id), .proceed)
        XCTAssertEqual(check(snapshot, 1, expecting: snapshot.patients[2].id), .refused(.changed))
        XCTAssertEqual(RecordRefusal.changed.message, Copy.Recorder.changed)
    }

    func testEveryRefusalHasItsOwnMessage() {
        let refusals: [RecordRefusal] = [
            .noShift, .unknownPatient, .changed, .ineligible(Copy.Recorder.signedHint), .microphone
        ]
        XCTAssertEqual(Set(refusals.map(\.message)).count, refusals.count)
    }

    /// iOS refusing the microphone is checked before anyone is selected, so RM 7 keeps
    /// recording, and it is never worded like a patient declining.
    func testMicrophoneRefusalStopsNothingAndIsNotAboutConsent() async {
        let model = WorkspaceModel(service: FixtureDeviceService(scenario: .microphoneOff))
        let before = model.snapshot
        let target = before.patients[1].id
        let result = await model.startRecording(for: target, switchingFrom: before.patients[0].id)

        XCTAssertEqual(result, .notSwitched)
        XCTAssertEqual(model.snapshot, before, "nothing changed: no selection, no stop")
        XCTAssertEqual(RecorderPresentation.current(model.snapshot)?.label, "RM 7")
        XCTAssertEqual(model.failures[.recording(target)], .microphoneOff)
        XCTAssertEqual(model.errors[.recording(target)], Copy.Failure.microphoneOff.message)
        for words in [Copy.Microphone.title, Copy.Microphone.message, Copy.Microphone.recording,
                      Copy.Failure.microphoneOff.message] {
            for patientWord in ["consent", "declin", "patient"] {
                XCTAssertFalse(words.localizedCaseInsensitiveContains(patientWord), words)
            }
        }
    }

    func testConsentIsAskedBeforeTheMicrophone() async throws {
        let fixture = FixtureDeviceService(scenario: .microphoneOff)
        let model = WorkspaceModel(service: fixture)
        let target = model.snapshot.patients[1].id
        try fixture.setConsent(.revoked, for: target)
        model.refresh()
        let result = await model.startRecording(for: target)
        XCTAssertEqual(result, .needsConsent)
        XCTAssertNil(model.errors[.recording(target)])
    }

    func testTheSwitchSheetReportsAMicrophoneRefusalWithoutSwitching() async {
        let model = WorkspaceModel(service: FixtureDeviceService(scenario: .microphoneOff))
        let active = model.snapshot.selectedPatientID
        let result = await model.switchPatient(to: model.snapshot.patients[1].id, recording: true)
        XCTAssertEqual(result, .notSwitched)
        XCTAssertEqual(model.snapshot.selectedPatientID, active)
    }

    func testAnotherAttemptClearsTheMicrophoneFailure() async {
        let model = WorkspaceModel(service: FixtureDeviceService(scenario: .microphoneOff))
        let target = model.snapshot.patients[1].id
        await model.startRecording(for: target)
        XCTAssertEqual(model.failures[.recording(target)], .microphoneOff)
        model.clearError(.recording(target))
        XCTAssertNil(model.failures[.recording(target)])
        XCTAssertNil(model.errors[.recording(target)])
    }

    // MARK: 5.5.4 The record screen

    private func screen(_ model: WorkspaceModel, _ index: Int) -> RecordPresentation {
        RecordPresentation(model.snapshot.patients[index], in: model.snapshot, capabilities: model.capabilities)
    }

    func testRecordingShowsTheClockFromTheSegmentStartAndPause() throws {
        let model = WorkspaceModel(service: FixtureDeviceService(scenario: .fivePatients))
        let recording = screen(model, 0)
        let start = try XCTUnwrap(model.snapshot.patients[0].recordingStartedAt)
        XCTAssertEqual(recording.label, "RM 7")
        XCTAssertEqual(recording.complaint, "Chest pressure")
        XCTAssertEqual(recording.mode, .ambient)
        XCTAssertEqual(recording.encounter, 1)
        XCTAssertEqual(recording.status, .recording(since: start))
        XCTAssertEqual(recording.dock.primary.action, .pause)
        XCTAssertEqual(recording.dock.secondary?.action, .switchPatient)
        XCTAssertEqual(recording.announcement, "Recording for RM 7")
    }

    func testAPausedRecorderHasNoClockAndOffersResume() async {
        let model = WorkspaceModel(service: FixtureDeviceService(scenario: .fivePatients))
        await model.pauseRecording(for: model.snapshot.patients[0].id)
        let paused = screen(model, 0)
        // The clinician's own pause needs no reason beside "Paused".
        XCTAssertEqual(paused.status, .stopped(title: Copy.Recorder.paused(reason: nil), reason: nil))
        XCTAssertEqual(paused.dock.primary.action, .record)
        XCTAssertEqual(paused.dock.primary.title, Copy.Action.resume)
        XCTAssertTrue(paused.dock.primary.isEnabled)

        // A pause the clinician did not ask for says why.
        let switched = WorkspaceModel(service: FixtureDeviceService(scenario: .fivePatients))
        await switched.selectPatient(switched.snapshot.patients[1].id)
        XCTAssertEqual(
            screen(switched, 0).status,
            .stopped(title: Copy.Recorder.paused(reason: nil), reason: Copy.Recorder.paused(reason: "patient_switch"))
        )
        XCTAssertEqual(screen(switched, 0).dock.primary.title, Copy.Action.resume)
    }

    /// 5.5.8: a stop the clinician did not ask for names its cause under "Paused".
    func testEveryCorePauseReasonIsWordedOnTheRecordScreen() {
        let fixture = FixtureDeviceService(scenario: .fivePatients)
        let codes = [
            "patient_switch", "consent_changed", "shift_ended", "closed", "audio_interrupted",
            "audio_route_changed", "media_services_reset", "recorder_failed",
            "reconciled_interruption", "confirmed_server_boundary"
        ]
        func status(_ code: String) -> RecorderView.Status {
            var snapshot = fixture.snapshot
            snapshot.patients[0].recorder = .paused
            snapshot.patients[0].pauseReason = code
            return RecordPresentation(snapshot.patients[0], in: snapshot, capabilities: fixture.capabilities).status
        }
        let paused = Copy.Recorder.paused(reason: nil)
        for code in codes {
            guard case let .stopped(title, reason) = status(code) else { return XCTFail(code) }
            XCTAssertEqual(title, paused, code)
            XCTAssertNotNil(reason, code)
            XCTAssertNotEqual(reason, paused, code)
        }
        XCTAssertEqual(status("clinician_pause"), .stopped(title: paused, reason: nil))
        XCTAssertEqual(status("a_reason_added_later"), .stopped(title: paused, reason: nil))
    }

    func testStoppingAndInterruptedNeverShowAClock() {
        let stopping = WorkspaceModel(service: FixtureDeviceService(scenario: .stopping))
        XCTAssertEqual(screen(stopping, 0).status, .stopping)
        XCTAssertEqual(screen(stopping, 0).dock.primary.action, .pause, "a second Pause completes the stop")
        let interrupted = WorkspaceModel(service: FixtureDeviceService(scenario: .interrupted))
        XCTAssertEqual(screen(interrupted, 0).status, .interrupted)
        XCTAssertEqual(screen(interrupted, 0).dock.primary.action, .recover)
    }

    func testAStoppedVisitWithoutConsentOffersSoloWithTheReason() throws {
        let fixture = FixtureDeviceService(scenario: .fivePatients)
        try fixture.setConsent(.revoked, for: fixture.snapshot.patients[0].id)
        let model = WorkspaceModel(service: fixture)
        let revoked = screen(model, 0)
        XCTAssertEqual(revoked.status, .stopped(
            title: Copy.Recorder.paused(reason: nil), reason: Copy.Recorder.paused(reason: "consent_changed")
        ))
        XCTAssertFalse(revoked.dock.primary.isEnabled)
        XCTAssertEqual(revoked.dock.secondary?.action, .useSoloDictation)
        XCTAssertEqual(revoked.dock.caption, Copy.Recorder.consentHint)
    }

    func testALockedNoteSaysWhyItCannotResume() {
        let model = WorkspaceModel(service: FixtureDeviceService(scenario: .fivePatients))
        let signed = screen(model, 4)
        XCTAssertFalse(signed.dock.primary.isEnabled)
        XCTAssertEqual(signed.dock.caption, Copy.Recorder.signedHint)
    }

    func testAnotherPatientsRecordingIsNamedBeforeResumeStopsIt() {
        let model = WorkspaceModel(service: FixtureDeviceService(scenario: .fivePatients))
        let other = screen(model, 1)
        XCTAssertEqual(other.dock.primary.title, Copy.SwitchPatient.record)
        XCTAssertEqual(other.dock.caption, Copy.Action.stopsRecording("RM 7"))
    }

    /// 5.5.11: exercise the same start command as the dock and compare what it presents
    /// with the lifetime of the input, including a withdrawal during an open segment.
    func testAmbientStartAndRevocationOnDeviceCore() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let input = SyntheticAudioInput()
        let service = RustDeviceService(
            databaseURL: folder.appendingPathComponent("device.sqlite"),
            accountScope: "synthetic-record-check", recorder: ChunkRecorder(input: input)
        )
        let model = WorkspaceModel(service: service)
        await model.load()
        await model.startShift()
        let created = await model.createPatient(displayLabel: "RM 1", chiefComplaint: "Synthetic visit")
        let id = try XCTUnwrap(created)

        for consent in [ConsentStatus.unknown, .declined] {
            if consent == .declined { await model.setConsent(consent, for: id) }
            XCTAssertEqual(model.snapshot.patients[0].consent, consent)
            let result = await model.startRecording(for: id)
            XCTAssertEqual(result, .needsConsent)
            XCTAssertNil(model.snapshot.selectedPatientID)
            XCTAssertEqual(input.startCount, 0)
            XCTAssertNil(screen(model, 0).encounter)
            XCTAssertFalse(screen(model, 0).dock.primary.isEnabled)
            XCTAssertEqual(screen(model, 0).dock.secondary?.action, .useSoloDictation)
        }

        await model.setConsent(.granted, for: id)
        let started = await model.startRecording(for: id)
        XCTAssertEqual(started, .switched)
        XCTAssertTrue(input.isRunning)
        let live = screen(model, 0)
        let start = try XCTUnwrap(model.snapshot.patients[0].recordingStartedAt)
        XCTAssertEqual(live.status, .recording(since: start))
        XCTAssertEqual(live.encounter, 1)
        XCTAssertEqual(live.mode, .ambient)
        XCTAssertEqual(live.dock.primary.action, .pause)
        let level = try XCTUnwrap(model.levelReader(for: model.snapshot.patients[0]))
        for _ in 0..<50 where level() == nil { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertNotNil(level(), "wait for samples before withdrawing consent")

        await model.setConsent(.revoked, for: id)
        let paused = screen(model, 0)
        XCTAssertFalse(input.isRunning)
        XCTAssertEqual(input.releaseCount, 1)
        XCTAssertNil(level())
        XCTAssertNil(RecorderPresentation.current(model.snapshot))
        XCTAssertNotNil(model.snapshot.patients[0].encounters.first?.stoppedAtMs)
        XCTAssertEqual(paused.status, .stopped(
            title: Copy.Recorder.paused(reason: nil), reason: Copy.Recorder.paused(reason: "consent_changed")
        ))
        XCTAssertEqual(paused.dock.primary.title, Copy.Action.resume)
        XCTAssertFalse(paused.dock.primary.isEnabled)
        XCTAssertEqual(paused.dock.secondary?.action, .useSoloDictation)
        let retry = await model.startRecording(for: id)
        XCTAssertEqual(retry, .needsConsent)
        XCTAssertEqual(input.startCount, 1)
        XCTAssertEqual(model.snapshot.patients[0].encounterCount, 1)
        try await service.close()
    }

    // MARK: Navigation

    func testStripFollowsTheMicrophoneThroughSelectionAndResume() async throws {
        let model = WorkspaceModel(service: FixtureDeviceService(scenario: .fivePatients, referenceDate: .now))
        let first = model.snapshot.patients[0], second = model.snapshot.patients[1]
        XCTAssertEqual(RecordPresentation.stripPatient(in: model.snapshot)?.id, first.id)
        XCTAssertNil(model.levelReader(for: first), "a fixture has no input")
        await model.selectPatient(second.id)
        let paused = try XCTUnwrap(RecordPresentation.stripPatient(in: model.snapshot))
        XCTAssertEqual(paused.id, first.id)
        XCTAssertEqual(paused.pauseReason, "patient_switch")
        XCTAssertNil(paused.recordingStartedAt)
        XCTAssertNil(RecorderPresentation.current(model.snapshot), "paused is never live for the pre-record check")
        _ = await model.startRecording(for: second.id, switchingFrom: nil)
        XCTAssertEqual(RecordPresentation.stripPatient(in: model.snapshot)?.id, second.id)
        await model.pauseRecording(for: second.id)
        XCTAssertEqual(RecordPresentation.stripPatient(in: model.snapshot)?.id, second.id)
    }

    func testStripDoesNotReviveHistoricalAudio() {
        for scenario in [FixtureDeviceService.Scenario.processing, .interrupted, .stopping, .emptyShift] {
            XCTAssertNil(RecordPresentation.stripPatient(in: FixtureDeviceService(scenario: scenario).snapshot))
        }
        var snapshot = FixtureDeviceService(scenario: .fivePatients).snapshot
        snapshot.shiftID = nil
        XCTAssertNil(RecordPresentation.stripPatient(in: snapshot))
    }

    func testARecordingThatStartsOpensItsRecordScreenAboveItsChart() {
        let router = Router()
        let (first, second) = (UUID(), UUID())
        router.showRecorder(first)
        XCTAssertEqual(router.path, [.patient(first), .recorder(first)], "from the board")
        XCTAssertEqual(router.viewedPatientID, first)

        router.path = [.patient(second)]
        router.sheet = .consent(second)
        router.showRecorder(second)
        XCTAssertEqual(router.path, [.patient(second), .recorder(second)], "the open chart stays under it")
        XCTAssertNil(router.sheet)

        router.showRecorder(second)
        XCTAssertEqual(router.path, [.patient(second), .recorder(second)], "already there")

        router.cover = .gallery
        router.showRecorder(first)
        XCTAssertNil(router.cover)
        XCTAssertEqual(router.path, [.patient(first), .recorder(first)], "Back leads to that chart, then the board")
    }
}
#endif
