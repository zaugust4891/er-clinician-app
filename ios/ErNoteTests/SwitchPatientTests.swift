#if DEBUG
import XCTest
import ErNoteDesign
import ErNoteKit
@testable import ErNote

@MainActor
final class SwitchPatientTests: XCTestCase {
    private func sheet(
        _ snapshot: DeviceSnapshot, viewing: UUID? = nil, recording: Bool = true
    ) -> SwitchPresentation {
        var capabilities = DeviceCapabilities()
        capabilities.recording = recording
        return SwitchPresentation(snapshot, capabilities: capabilities, order: .init(snapshot, viewing: viewing))
    }

    private func labels(_ sheet: SwitchPresentation) -> [[String]] {
        sheet.sections.map { $0.rows.map(\.label) }
    }

    // MARK: Order

    func testThreeMostRecentThenEveryoneElseInRosterOrder() {
        var snapshot = FixtureDeviceService(scenario: .fivePatients).snapshot
        let base = Date(timeIntervalSince1970: 1_790_000_000)
        // RM 7 is active. A new patient has no activity yet, so registration counts.
        var new = PatientView(id: UUID(), displayLabel: "", chiefComplaint: "Synthetic", recorder: .ready)
        new.createdAt = base.addingTimeInterval(50)
        snapshot.patients.append(new)
        for (index, seconds) in [(0, 900.0), (1, 10), (2, 40), (3, 20), (4, 60)] {
            snapshot.patients[index].lastActivityAt = base.addingTimeInterval(seconds)
        }
        let result = sheet(snapshot)
        XCTAssertEqual(result.sections.map(\.title), ["Recent", "Everyone else"])
        XCTAssertEqual(labels(result), [["Hall 2", "Patient 6", "RM 12"], ["RM 4", "RM 3"]])
    }

    func testEqualTimesKeepRosterOrderAndAShortListHasNoHeadings() {
        var snapshot = FixtureDeviceService(scenario: .fivePatients).snapshot
        for index in snapshot.patients.indices { snapshot.patients[index].lastActivityAt = .distantPast }
        snapshot.patients.removeLast()
        let result = sheet(snapshot)
        XCTAssertEqual(result.sections.map(\.title), [nil])
        XCTAssertEqual(labels(result), [["RM 4", "RM 12", "RM 3"]])
    }

    func testTheOpenChartComesFirst() {
        let snapshot = FixtureDeviceService(scenario: .fivePatients).snapshot
        let result = sheet(snapshot, viewing: snapshot.patients[4].id)
        XCTAssertEqual(labels(result), [["Hall 2", "RM 4", "RM 12"], ["RM 3"]])
        // Reading the active patient's own chart doesn't add them to the choices.
        XCTAssertEqual(labels(sheet(snapshot, viewing: snapshot.patients[0].id)), [["RM 4", "RM 12", "RM 3"], ["Hall 2"]])
    }

    /// A row that moves under a finger selects the wrong patient.
    func testNewActivityDoesNotReorderAnOpenSheet() {
        var snapshot = FixtureDeviceService(scenario: .fivePatients).snapshot
        let order = SwitchPresentation.Order(snapshot)
        let before = labels(SwitchPresentation(snapshot, capabilities: DeviceCapabilities(), order: order))
        snapshot.patients[4].lastActivityAt = .distantFuture
        snapshot.patients[4].mdmIsStale = true
        XCTAssertEqual(labels(SwitchPresentation(snapshot, capabilities: DeviceCapabilities(), order: order)), before)
        XCTAssertEqual(labels(sheet(snapshot)).first?.first, "Hall 2")
    }

    // MARK: What each choice can do

    func testEligiblePatientNamesWhoStopsAndWhoStarts() throws {
        var snapshot = FixtureDeviceService(scenario: .fivePatients).snapshot
        let id = snapshot.patients[1].id
        let live = sheet(snapshot)
        XCTAssertEqual(live.notice, .stops("RM 7"))
        XCTAssertNil(live.choice(nil))
        XCTAssertNil(live.choice(snapshot.patients[0].id), "the active patient is not a choice")
        let choice = try XCTUnwrap(live.choice(id))
        XCTAssertTrue(choice.canSelect)
        XCTAssertEqual(choice.recording, .ready)
        XCTAssertEqual(choice.caption, "Either action stops RM 7. Switch and record starts RM 4.")
        XCTAssertEqual(choice.pinnedCaption, "Starts RM 4.")

        snapshot.patients[0].recorder = .paused
        let idle = sheet(snapshot)
        XCTAssertEqual(idle.notice, .idle(active: "RM 7"))
        XCTAssertEqual(idle.choice(id)?.caption, "Switch and record starts RM 4.")
        snapshot.selectedPatientID = nil
        XCTAssertEqual(sheet(snapshot).notice, .idle(active: nil))
    }

    func testMissingConsentOpensConsentUnlessSoloDictation() {
        var snapshot = FixtureDeviceService(scenario: .fivePatients).snapshot
        let id = snapshot.patients[1].id
        for consent in [ConsentStatus.unknown, .declined, .revoked] {
            snapshot.patients[1].consent = consent
            let choice = sheet(snapshot).choice(id)
            XCTAssertEqual(choice?.recording, .needsConsent)
            XCTAssertEqual(
                choice?.caption,
                "Switch and record opens consent for RM 4 first. Select only stops RM 7."
            )
            XCTAssertEqual(choice?.pinnedCaption, "Opens consent for RM 4.")
        }
        snapshot.patients[1].captureMode = .soloDictation
        XCTAssertEqual(sheet(snapshot).choice(id)?.recording, .ready)
    }

    func testLockedNotesCanBeSelectedButNotRecorded() {
        let snapshot = FixtureDeviceService(scenario: .fivePatients).snapshot
        for (index, label) in [(3, "RM 3"), (4, "Hall 2")] {
            let choice = sheet(snapshot).choice(snapshot.patients[index].id)
            XCTAssertEqual(choice?.canSelect, true)
            XCTAssertEqual(choice?.recording, .blocked)
            XCTAssertEqual(choice?.caption, "Recording is locked for \(label). Select only stops RM 7.")
            XCTAssertEqual(choice?.pinnedCaption, "Locked for \(label).")
        }
    }

    /// An encounter another device left open. Refusing only after the switch would already have
    /// stopped the live recording.
    func testOpenEncounterElsewhereIsBlockedBeforeAnythingStops() {
        var snapshot = FixtureDeviceService(scenario: .fivePatients).snapshot
        snapshot.patients[1].phase = .encountering
        snapshot.patients[1].recorder = .ready
        let choice = sheet(snapshot).choice(snapshot.patients[1].id)
        XCTAssertEqual(choice?.recording, .blocked)
        XCTAssertEqual(choice?.caption, "An encounter is still open on this note. Select only stops RM 7.")
    }

    func testEveryBlockedRecordingGivesAReason() {
        var snapshot = FixtureDeviceService(scenario: .fivePatients).snapshot
        let id = snapshot.patients[1].id
        snapshot.patients[1].recorder = .unavailable
        XCTAssertEqual(sheet(snapshot).choice(id)?.recording, .blocked)
        XCTAssertEqual(
            sheet(snapshot).choice(id)?.caption,
            Copy.Recorder.unavailable(buildSupportsRecording: true) + " Select only stops RM 7."
        )
        let noRecorder = sheet(snapshot, recording: false)
        XCTAssertFalse(noRecorder.recordingInBuild)
        XCTAssertEqual(
            noRecorder.choice(id)?.caption,
            Copy.Recorder.unavailable(buildSupportsRecording: false) + " Select only stops RM 7."
        )
        XCTAssertEqual(noRecorder.choice(id)?.canSelect, true)

        snapshot.patients[1].recorder = .paused
        snapshot.patients[0].recorder = .pendingStop
        let stopping = sheet(snapshot)
        // Selecting retries the stop, so it stays available. Recording waits for it.
        XCTAssertEqual(stopping.notice, .stops("RM 7"))
        XCTAssertEqual(stopping.choice(id)?.canSelect, true)
        XCTAssertEqual(stopping.choice(id)?.recording, .blocked)
        XCTAssertEqual(stopping.choice(id)?.caption, "The recording for RM 7 has not finished stopping.")
        XCTAssertEqual(stopping.choice(id)?.pinnedCaption, "RM 7 is stopping.")
    }

    func testInterruptedRecordingBlocksEveryChoice() async throws {
        let fixture = FixtureDeviceService(scenario: .interrupted)
        let model = WorkspaceModel(service: fixture)
        let result = sheet(model.snapshot)
        XCTAssertEqual(result.notice, .interrupted(id: model.snapshot.patients[0].id, label: "RM 7"))
        for patient in model.snapshot.patients.dropFirst() {
            let choice = try XCTUnwrap(result.choice(patient.id))
            XCTAssertFalse(choice.canSelect)
            XCTAssertEqual(choice.recording, .blocked)
            XCTAssertEqual(choice.caption, "Recover the recording for RM 7 first.")
            XCTAssertEqual(choice.pinnedCaption, "Recover RM 7 first.")
        }
        let before = model.snapshot
        let outcome = await model.switchPatient(to: before.patients[1].id, recording: false)
        XCTAssertEqual(outcome, .notSwitched)
        XCTAssertEqual(model.snapshot, before)
        XCTAssertEqual(model.errors[.select(before.patients[1].id)], Copy.Failure.recovery.message)
    }

    func testOnlyTheActivePatientLeavesNobodyToSwitchTo() throws {
        let fixture = FixtureDeviceService(scenario: .emptyShift)
        let id = fixture.createPatient(displayLabel: "", chiefComplaint: "Synthetic")
        XCTAssertNil(sheet(fixture.snapshot).onlyPatient, "a patient who isn't active can be selected")
        try fixture.selectPatient(id)
        let alone = sheet(fixture.snapshot)
        XCTAssertEqual(alone.onlyPatient, "Patient 1")
        XCTAssertTrue(alone.sections.isEmpty)
    }

    // MARK: Commands

    func testSelectOnlyStopsTheRecordingAndStartsNothing() async {
        let model = WorkspaceModel(service: FixtureDeviceService(scenario: .fivePatients))
        let target = model.snapshot.patients[1].id
        let result = await model.switchPatient(to: target, recording: false)
        XCTAssertEqual(result, .switched)
        XCTAssertEqual(model.snapshot.selectedPatientID, target)
        XCTAssertNil(RecorderPresentation.current(model.snapshot))
        XCTAssertEqual(model.snapshot.patients[0].recorder, .paused)
    }

    func testSwitchAndRecordMovesTheRecordingWithoutCopyingConsent() async {
        let fixture = FixtureDeviceService(scenario: .fivePatients)
        let model = WorkspaceModel(service: fixture)
        let target = model.snapshot.patients[1].id
        let consents = model.snapshot.patients.map(\.consent)
        let result = await model.switchPatient(to: target, recording: true)
        XCTAssertEqual(result, .switched)
        XCTAssertEqual(RecorderPresentation.current(model.snapshot)?.id, target)
        XCTAssertEqual(model.snapshot.patients.map(\.consent), consents)
    }

    func testConsentRevokedAfterChoosingKeepsCurrentRecording() async throws {
        let fixture = FixtureDeviceService(scenario: .fivePatients)
        let model = WorkspaceModel(service: fixture)
        let target = model.snapshot.patients[1].id
        let active = try XCTUnwrap(model.snapshot.selectedPatientID)
        XCTAssertEqual(sheet(model.snapshot).choice(target)?.recording, .ready)

        try fixture.setConsent(.revoked, for: target)
        let result = await model.switchPatient(to: target, recording: true)

        XCTAssertEqual(result, .needsConsent)
        XCTAssertEqual(model.snapshot.selectedPatientID, active)
        XCTAssertEqual(RecorderPresentation.current(model.snapshot)?.id, active)
    }

    func testAStartThatFailsAfterSelectingIsNotReportedAsASwitch() async {
        let model = WorkspaceModel(service: FixtureDeviceService(scenario: .storageLow))
        let target = model.snapshot.patients[1].id
        let result = await model.switchPatient(to: target, recording: true)
        XCTAssertEqual(result, .notRecording)
        XCTAssertEqual(model.snapshot.selectedPatientID, target)
        XCTAssertNil(RecorderPresentation.current(model.snapshot))
        XCTAssertEqual(model.errors[.recording(target)], Copy.Failure.storageLow.message)
    }

    // MARK: 5.5.9 Switch and record runs the pre-record check

    /// The chart that opens after the alert says what stopped, once, then why nothing started.
    func testAFailedStartNamesTheStoppedRecordingOnce() async throws {
        let model = WorkspaceModel(service: FixtureDeviceService(scenario: .storageLow))
        let live = try XCTUnwrap(RecorderPresentation.current(model.snapshot))
        let target = model.snapshot.patients[1].id
        let result = await model.switchPatient(to: target, recording: true, switchingFrom: live.id)

        XCTAssertEqual(result, .notRecording)
        XCTAssertEqual(model.snapshot.selectedPatientID, target)
        XCTAssertEqual(model.snapshot.patients[0].recorder, .paused, "RM 7 is already paused")
        XCTAssertEqual(
            model.errors[.recording(target)],
            Copy.SwitchPatient.stopped(live.label) + " " + Copy.Failure.storageLow.message
        )
    }

    /// The sheet named RM 7's recording. It paused before the tap, so nothing is selected.
    func testARecordingThatChangedUnderTheSheetIsRefusedBeforeSelecting() async throws {
        let fixture = FixtureDeviceService(scenario: .fivePatients)
        let model = WorkspaceModel(service: fixture)
        let shown = try XCTUnwrap(RecorderPresentation.current(model.snapshot)?.id)
        let active = model.snapshot.selectedPatientID
        let target = model.snapshot.patients[1].id
        try await fixture.pauseRecording(for: shown)
        model.refresh()

        let result = await model.switchPatient(to: target, recording: true, switchingFrom: shown)

        XCTAssertEqual(result, .notSwitched)
        XCTAssertEqual(model.snapshot.selectedPatientID, active)
        XCTAssertEqual(model.errors[.recording(target)], Copy.Recorder.changed)
    }

    /// The selection has paused RM 7 when RM 4 turns out not to be recordable. The words say
    /// both, and consent does not open over the stop.
    func testADestinationThatBecomesIneligibleAfterSelectingSaysWhy() async throws {
        let fixture = FixtureDeviceService(scenario: .fivePatients)
        let service = AfterSelection(fixture)
        let model = WorkspaceModel(service: service)
        let live = try XCTUnwrap(RecorderPresentation.current(model.snapshot))
        let target = model.snapshot.patients[1].id
        service.then = { try? fixture.setConsent(.revoked, for: target) }

        let result = await model.switchPatient(to: target, recording: true, switchingFrom: live.id)

        XCTAssertEqual(result, .notRecording)
        XCTAssertEqual(model.snapshot.selectedPatientID, target)
        XCTAssertNil(RecorderPresentation.current(model.snapshot))
        XCTAssertEqual(
            model.errors[.recording(target)],
            Copy.SwitchPatient.stopped(live.label) + " " + Copy.Recorder.consentHint
        )
        XCTAssertNotEqual(model.errors[.recording(target)], Copy.Failure.generic.message)
    }

    func testShowingAPatientReplacesTheChartAndClosesTheSheet() {
        let router = Router()
        let (first, second) = (UUID(), UUID())
        router.path = [.patient(first)]
        router.sheet = .switchPatient
        router.showPatient(second, consent: true)
        // The switch sheet gives way to their consent, over their own chart.
        XCTAssertEqual(router.path, [.patient(second)], "Done leaves their chart")
        XCTAssertEqual(router.viewedPatientID, second)
        XCTAssertEqual(router.sheet, .consent(second))
        // Asking again changes nothing, and asking for the chart closes only the consent sheet.
        router.showPatient(second, consent: true)
        XCTAssertEqual(router.path, [.patient(second)])
        XCTAssertEqual(router.sheet, .consent(second))
        router.showPatient(second)
        XCTAssertEqual(router.path, [.patient(second)])
        XCTAssertNil(router.sheet)
        router.showPatient(first)
        XCTAssertEqual(router.path, [.patient(first)], "one step from the board")
        // A chart opened from closeout keeps Back to closeout under the consent sheet.
        router.path = [.closeout, .patient(second)]
        router.showPatient(second, consent: true)
        XCTAssertEqual(router.path, [.closeout, .patient(second)])
    }

    func testEachPatientKeepsTheirOwnTab() {
        let router = Router()
        let (first, second) = (UUID(), UUID())
        router.path = [.patient(first)]
        XCTAssertEqual(router.tab(for: first), .overview)
        router.setTab(.chart, for: first)
        router.showPatient(second)
        XCTAssertEqual(router.tab(for: second), .overview)
        router.path = []
        router.path = [.patient(first)]
        XCTAssertEqual(router.tab(for: first), .chart)

        // A link can ask for a tab. Coming back from a screen above the chart does not ask again.
        router.path = [.closeout, .patient(second, tab: .note)]
        XCTAssertEqual(router.tab(for: second), .note)
        router.setTab(.overview, for: second)
        router.path.append(.preferences)
        router.path.removeLast()
        XCTAssertEqual(router.tab(for: second), .overview)
        router.path.removeLast()
        router.path.append(.patient(second, tab: .note))
        XCTAssertEqual(router.tab(for: second), .note)
    }

    func testBoardOffersSwitchOnlyWithPatients() {
        func board(_ snapshot: DeviceSnapshot) -> BoardPresentation {
            BoardPresentation(snapshot, availability: .syntheticPreview, capabilities: DeviceCapabilities())
        }
        XCTAssertFalse(board(DeviceSnapshot()).canSwitch)
        XCTAssertFalse(board(FixtureDeviceService(scenario: .emptyShift).snapshot).canSwitch)
        XCTAssertTrue(board(FixtureDeviceService(scenario: .signed).snapshot).canSwitch)
    }

    /// The same rules on the device core: what the sheet promises is what Rust does.
    func testRealCoreSwitchesStopsAndRefusesWithoutConsent() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let service = RustDeviceService(
            databaseURL: folder.appendingPathComponent("device.sqlite"),
            accountScope: "synthetic-switch", recorder: ChunkRecorder(input: SyntheticAudioInput())
        )
        let model = WorkspaceModel(service: service)
        await model.load()
        await model.startShift()
        let firstID = await model.createPatient(displayLabel: "RM 1", chiefComplaint: "Synthetic first")
        let secondID = await model.createPatient(displayLabel: "RM 2", chiefComplaint: "Synthetic second")
        let (first, second) = (try XCTUnwrap(firstID), try XCTUnwrap(secondID))
        await model.setConsent(.granted, for: first)

        XCTAssertEqual(sheet(model.snapshot).choice(first)?.recording, .ready)
        let started = await model.switchPatient(to: first, recording: true)
        XCTAssertEqual(started, .switched)
        XCTAssertEqual(RecorderPresentation.current(model.snapshot)?.id, first)

        let live = sheet(model.snapshot)
        XCTAssertEqual(live.notice, .stops("RM 1"))
        XCTAssertEqual(live.choice(second)?.recording, .needsConsent, "consent does not carry over")

        let consentRequired = await model.switchPatient(to: second, recording: true)
        XCTAssertEqual(consentRequired, .needsConsent)
        XCTAssertEqual(model.snapshot.selectedPatientID, first)
        XCTAssertEqual(RecorderPresentation.current(model.snapshot)?.id, first)

        let selected = await model.switchPatient(to: second, recording: false)
        XCTAssertEqual(selected, .switched)
        XCTAssertNil(RecorderPresentation.current(model.snapshot))
        XCTAssertEqual(model.snapshot.patients.first { $0.id == first }?.pauseReason, "patient_switch")
        XCTAssertEqual(model.snapshot.patients.first { $0.id == second }?.consent, .unknown)

        // Return to the first patient: a new encounter on the same note.
        let returned = await model.switchPatient(to: first, recording: true)
        XCTAssertEqual(returned, .switched)
        XCTAssertEqual(model.snapshot.patients.first { $0.id == first }?.encounterCount, 2)
        await model.pauseRecording(for: first)
        try await service.close()
    }

    /// Declining ambient consent leaves solo dictation. Choosing it can't depend on stopping
    /// the patient who is recording.
    func testRealCoreRecordsADeclinedPatientInSoloWhileAnotherRecords() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let service = RustDeviceService(
            databaseURL: folder.appendingPathComponent("device.sqlite"),
            accountScope: "synthetic-switch", recorder: ChunkRecorder(input: SyntheticAudioInput())
        )
        let model = WorkspaceModel(service: service)
        await model.load()
        await model.startShift()
        let firstID = await model.createPatient(displayLabel: "RM 1", chiefComplaint: "Synthetic first")
        let secondID = await model.createPatient(displayLabel: "RM 2", chiefComplaint: "Synthetic second")
        let (first, second) = (try XCTUnwrap(firstID), try XCTUnwrap(secondID))
        await model.setConsent(.granted, for: first)
        let started = await model.switchPatient(to: first, recording: true)
        XCTAssertEqual(started, .switched)

        await model.setConsent(.declined, for: second)
        XCTAssertEqual(sheet(model.snapshot).choice(second)?.recording, .needsConsent)
        await model.setCaptureMode(.soloDictation, for: second)
        XCTAssertNil(model.errors[.mode(second)])
        XCTAssertEqual(sheet(model.snapshot).choice(second)?.recording, .ready)
        XCTAssertEqual(RecorderPresentation.current(model.snapshot)?.id, first, "the recording is untouched")

        // The recorded patient's own mode is fixed until that recording stops.
        await model.setCaptureMode(.soloDictation, for: first)
        XCTAssertNotNil(model.errors[.mode(first)])
        XCTAssertEqual(model.snapshot.patients.first { $0.id == first }?.captureMode, .ambient)
        XCTAssertEqual(RecorderPresentation.current(model.snapshot)?.id, first)

        let switched = await model.switchPatient(to: second, recording: true)
        XCTAssertEqual(switched, .switched)
        XCTAssertEqual(RecorderPresentation.current(model.snapshot)?.id, second)
        XCTAssertEqual(model.snapshot.patients.first { $0.id == second }?.encounters.first?.solo, true)
        await model.pauseRecording(for: second)
        try await service.close()
    }

    /// Sample data follows the same rule, so a preview can't hide a refusal.
    func testSampleDataFixesOnlyTheRecordedPatientsMode() async {
        let model = WorkspaceModel(service: FixtureDeviceService(scenario: .fivePatients))
        let (live, other) = (model.snapshot.patients[0].id, model.snapshot.patients[1].id)
        await model.setCaptureMode(.soloDictation, for: live)
        XCTAssertNotNil(model.errors[.mode(live)])
        XCTAssertEqual(model.snapshot.patients[0].captureMode, .ambient)
        await model.setCaptureMode(.soloDictation, for: other)
        XCTAssertNil(model.errors[.mode(other)])
        XCTAssertEqual(model.snapshot.patients[1].captureMode, .soloDictation)
    }
}

/// The fixture, with something that happens right after a selection: the moment between the
/// selection and the start that the second check covers.
@MainActor
private final class AfterSelection: DeviceService {
    let backing: FixtureDeviceService
    var then: () -> Void = {}
    let availability = ServiceAvailability.syntheticPreview
    var capabilities: DeviceCapabilities { backing.capabilities }
    var snapshot: DeviceSnapshot { backing.snapshot }

    init(_ backing: FixtureDeviceService) { self.backing = backing }

    func selectPatient(_ id: UUID) throws {
        try backing.selectPatient(id)
        then()
    }
    func prepareMicrophone() async -> Bool { await backing.prepareMicrophone() }
    func startRecording(for id: UUID) async throws { try await backing.startRecording(for: id) }
    func startShift() throws { backing.startShift() }
    func createPatient(displayLabel: String, chiefComplaint: String) throws -> UUID {
        backing.createPatient(displayLabel: displayLabel, chiefComplaint: chiefComplaint)
    }
    func setConsent(_ consent: ConsentStatus, for id: UUID) throws { try backing.setConsent(consent, for: id) }
    func setCaptureMode(_ mode: CaptureMode, for id: UUID) throws { try backing.setCaptureMode(mode, for: id) }
    func replaceContext(_ context: [ContextItem], for id: UUID) throws { try backing.replaceContext(context, for: id) }
    func updateNote(_ text: String, for id: UUID) throws { try backing.updateNote(text, for: id) }
    func savePreference(_ preference: SavedPreference) throws { backing.savePreference(preference) }
}
#endif
