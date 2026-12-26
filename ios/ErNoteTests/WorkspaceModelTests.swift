import Foundation
import XCTest
import ErNoteKit
#if DEBUG
@testable import ErNote

final class WorkspaceModelTests: XCTestCase {
    @MainActor
    func testFailedEditsSurviveRefreshSwitchAndRetry() async throws {
        let fixture = FixtureDeviceService()
        let first = fixture.createPatient(
            displayLabel: "Synthetic first", chiefComplaint: ""
        )
        let second = fixture.createPatient(
            displayLabel: "Synthetic second", chiefComplaint: ""
        )
        try fixture.updateNote("Original", for: first)
        let service = FailingNoteService(backing: fixture)
        let model = WorkspaceModel(service: service)

        await model.updateNote("Unsaved revision", for: first)
        await model.selectPatient(second)
        model.refresh()
        XCTAssertEqual(model.noteText(for: first), "Unsaved revision")
        XCTAssertEqual(model.noteText(for: second), "")
        XCTAssertEqual(fixture.snapshot.patients[0].note, "Original")
        XCTAssertNotNil(model.noteErrors[first])

        service.failNotes = false
        await model.retryNoteSave(for: first)
        XCTAssertEqual(fixture.snapshot.patients[0].note, "Unsaved revision")
        XCTAssertNil(model.noteErrors[first])

        service.failNotes = true
        await model.updateNote("", for: first)
        try fixture.preview(.staleMdm, for: first)
        model.refresh()
        XCTAssertEqual(model.noteText(for: first), "")
        XCTAssertEqual(fixture.snapshot.patients[0].note, "Unsaved revision")

        service.failNotes = false
        await model.retryNoteSave(for: first)
        XCTAssertEqual(fixture.snapshot.patients[0].note, "")
        XCTAssertNil(model.noteErrors[first])
    }

    @MainActor
    func testModelKeepsNoteEditableAcrossEveryPreview() async throws {
        let fixture = FixtureDeviceService()
        let patient = fixture.createPatient(
            displayLabel: "Synthetic patient", chiefComplaint: ""
        )
        let model = WorkspaceModel(service: fixture)
        await model.updateNote("Manual note", for: patient)

        for scenario in FixtureDeviceService.PreviewScenario.allCases {
            let previous = model.noteText(for: patient)
            model.preview(scenario, for: patient)
            XCTAssertEqual(model.noteText(for: patient), previous)
            await model.updateNote("Edited after \(scenario)", for: patient)
            XCTAssertEqual(
                fixture.snapshot.patients[0].note, "Edited after \(scenario)"
            )
            XCTAssertNil(model.noteErrors[patient])
        }
    }

    func testStorageDirectoryHasRequiredAttributes() throws {
        let database = try ProtectedStorage.databaseURL()
        let directory = database.deletingLastPathComponent()
        XCTAssertEqual(database.lastPathComponent, "device.sqlite")
        XCTAssertEqual(directory.lastPathComponent, "ClinicalData")

        let resources = try directory.resourceValues(
            forKeys: [.isExcludedFromBackupKey, .isDirectoryKey]
        )
        XCTAssertEqual(resources.isDirectory, true)
        XCTAssertEqual(resources.isExcludedFromBackup, true)
        // The Simulator stores files on the Mac's file system, which has no iOS
        // Data Protection, so `.protectionKey` reads back as nil there even though
        // ProtectedStorage sets it. The device-only test below checks the class.
        #if !targetEnvironment(simulator)
        let attributes = try FileManager.default.attributesOfItem(
            atPath: directory.path
        )
        XCTAssertEqual(
            attributes[.protectionKey] as? String,
            FileProtectionType.completeUntilFirstUserAuthentication.rawValue
        )
        #endif
    }

    /// Device only: opens a real store in an isolated protected directory and
    /// checks the protection class of the directory and every sibling the core
    /// creates (database, WAL, SHM, ownership lock, audio folder and its contents).
    /// It records a synthetic tone first, so the audio folder holds a finished
    /// `.m4a` chunk and the `.partial` being written (the G1 recheck for Step 4).
    @MainActor
    func testEveryStorageSiblingHasProtectionClassOnDevice() async throws {
        #if targetEnvironment(simulator)
        throw XCTSkip("File protection classes exist only on a physical device.")
        #else
        let manager = FileManager.default
        let database = try ProtectedStorage.databaseURL(
            directoryName: "ClinicalData-protection-test-\(UUID().uuidString)"
        )
        let directory = database.deletingLastPathComponent()
        defer { try? manager.removeItem(at: directory) }

        let recorder = ChunkRecorder(input: SyntheticAudioInput(), chunkDuration: 4)
        let service = RustDeviceService(
            databaseURL: database, accountScope: "synthetic-protection", recorder: recorder
        )
        try await service.load()
        try await service.startShift()
        let patient = try await service.createPatient(
            displayLabel: "Room 1", chiefComplaint: "Synthetic protection check"
        )
        try await service.selectPatient(patient)
        try await service.setCaptureMode(.soloDictation, for: patient)
        try await service.startRecording(for: patient)
        // One 4-second chunk finished, the next one being written until about 8 s,
        // so the `.partial` can't be renamed while it is inspected.
        try await Task.sleep(nanoseconds: 5_000_000_000)

        // Inspect while the core is open: SQLite may remove WAL/SHM on close.
        let name = database.lastPathComponent
        for sibling in [name, "\(name)-wal", "\(name)-shm", "\(name).lock", "\(name).audio"] {
            XCTAssertTrue(
                manager.fileExists(atPath: directory.appendingPathComponent(sibling).path),
                "Expected storage sibling \(sibling) to exist"
            )
        }
        var checked = [directory]
        let enumerator = try XCTUnwrap(manager.enumerator(at: directory, includingPropertiesForKeys: nil))
        for case let item as URL in enumerator { checked.append(item) }
        for item in checked {
            let attributes = try manager.attributesOfItem(atPath: item.path)
            XCTAssertEqual(
                attributes[.protectionKey] as? String,
                FileProtectionType.completeUntilFirstUserAuthentication.rawValue,
                "Wrong protection class on \(item.lastPathComponent)"
            )
        }
        let names = checked.map(\.lastPathComponent)
        XCTAssertTrue(names.contains { $0.hasSuffix(".m4a") }, "No finished chunk was checked")
        XCTAssertTrue(names.contains { $0.hasSuffix(".partial") }, "No chunk being written was checked")
        XCTAssertEqual(
            try directory.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup,
            true
        )
        try await service.pauseRecording(for: patient)
        try await service.close()
        #endif
    }

    @MainActor
    func testOnlyAcceptingTheCandidateReplacesTheMDM() async throws {
        for decision in [MdmCandidate.Decision.keepCurrent, .useNew] {
            let fixture = FixtureDeviceService(scenario: .staleDraft)
            let id = fixture.snapshot.patients[2].id
            try fixture.updateNote("Scratch", for: id)
            try fixture.preview(.dischargeDraft, for: id)
            let model = WorkspaceModel(service: fixture)
            var expected = model.snapshot
            let candidate = try XCTUnwrap(expected.patients[2].mdmCandidate)
            XCTAssertFalse(candidate.isStale)
            expected.patients[2].mdmCandidate = nil
            if decision == .useNew {
                let mdm = try XCTUnwrap(expected.patients[2].sections.firstIndex { $0.section == "mdm" })
                expected.patients[2].sections[mdm] = candidate.draft
                expected.patients[2].noteVersion += 1
                expected.patients[2].changesSinceDraft = []
                expected.patients[2].mdmIsStale = false
            }
            await model.resolveMDM(decision, candidateID: candidate.id, for: id)
            XCTAssertNil(model.errors[.resolveMDM(id)])
            XCTAssertEqual(model.snapshot, expected, "including the recording, scratch text and separate draft")
            XCTAssertEqual(model.snapshot.patients[2].resultUpdate == nil, decision == .useNew)
            await model.resolveMDM(.useNew, candidateID: candidate.id, for: id)
            XCTAssertNotNil(model.errors[.resolveMDM(id)])
            XCTAssertEqual(model.snapshot, expected)
        }
    }

    @MainActor
    func testCandidateRejectsAnotherVisitWrongOfferAndLaterInputs() async throws {
        let fixture = FixtureDeviceService(scenario: .staleDraft)
        let model = WorkspaceModel(service: fixture)
        let initial = model.snapshot
        let id = initial.patients[2].id
        let candidateID = try XCTUnwrap(initial.patients[2].mdmCandidate?.id)
        for (patient, offer) in [(initial.patients[4].id, candidateID), (initial.patients[3].id, candidateID), (id, UUID())] {
            await model.resolveMDM(.useNew, candidateID: offer, for: patient)
            XCTAssertNotNil(model.errors[.resolveMDM(patient)])
            XCTAssertEqual(model.snapshot, initial)
        }
        try await (fixture as any DeviceService).recordObjective(.lab(name: "Later lab", value: 2, unit: "mg", abnormal: false), for: id)
        let changed = fixture.snapshot
        XCTAssertEqual(changed.patients[2].mdmCandidate?.isStale, true)
        await model.resolveMDM(.useNew, candidateID: candidateID, for: id)
        XCTAssertNotNil(model.errors[.resolveMDM(id)])
        XCTAssertEqual(model.snapshot, changed)
        await model.resolveMDM(.keepCurrent, candidateID: candidateID, for: id)
        XCTAssertNil(model.errors[.resolveMDM(id)])
        XCTAssertNil(model.snapshot.patients[2].mdmCandidate)
        XCTAssertEqual(model.snapshot.patients[2].sections, initial.patients[2].sections)
    }

    @MainActor
    func testReviewAdvancesOnlyTheViewedNoteAndNeverSigns() async {
        let model = WorkspaceModel(service: FixtureDeviceService(scenario: .fivePatients))
        let before = model.snapshot
        let id = before.patients[2].id
        await model.reviewReady(for: id)
        XCTAssertNil(model.errors[.review(id)])
        XCTAssertEqual(model.snapshot.patients[2].phase, .pendingSignOff)
        XCTAssertFalse(NotePresentation(model.snapshot.patients[2]).isDraft)
        XCTAssertEqual(model.snapshot.patients[2].sections, before.patients[2].sections)
        XCTAssertEqual(model.snapshot.selectedPatientID, before.selectedPatientID)
        XCTAssertEqual(model.snapshot.patients[0], before.patients[0])
        await model.reviewReady(for: id)
        XCTAssertNotNil(model.errors[.review(id)])
        XCTAssertEqual(model.snapshot.patients[2].phase, .pendingSignOff)
    }

    @MainActor
    func testRefusedReviewKeepsTheDraftAndScopesTheError() async {
        for scenario in [FixtureDeviceService.Scenario.reviewPendingTranscript, .stopping] {
            let model = WorkspaceModel(service: FixtureDeviceService(scenario: scenario))
            let before = model.snapshot
            let id = before.patients[2].id
            await model.reviewReady(for: id)
            XCTAssertNotNil(model.errors[.review(id)])
            XCTAssertNil(model.errors[.review(before.patients[0].id)])
            XCTAssertEqual(model.snapshot, before)
            XCTAssertFalse(model.isWorking)
        }
    }

    /// 5.7.2: the request goes to the viewed visit only. It selects no one and stops nothing.
    @MainActor
    func testRequestingTheMDMLeavesTheRecordingAndSelectionAlone() async throws {
        let fixture = FixtureDeviceService(scenario: .fivePatients)
        let model = WorkspaceModel(service: fixture)
        let live = fixture.snapshot.patients[0].id
        let viewed = fixture.snapshot.patients[1].id
        await model.requestMDM(for: viewed)
        XCTAssertNil(model.errors[.mdm(viewed)])
        XCTAssertEqual(model.snapshot.selectedPatientID, live)
        XCTAssertEqual(model.snapshot.patients[0].recorder, .recording)
        XCTAssertEqual(model.snapshot.patients[1].mdmJob?.status, .queued)
        XCTAssertTrue(model.snapshot.patients[1].mdmRunning)
        XCTAssertEqual(model.snapshot.patients[1].phase, .idle, "nothing is generated on the phone")
        XCTAssertFalse(model.snapshot.patients[1].sections.contains { $0.section == "mdm" })

        // A second request while one is open is refused, and says so.
        await model.requestMDM(for: viewed)
        XCTAssertNotNil(model.errors[.mdm(viewed)])
        XCTAssertEqual(model.snapshot.patients[1].mdmJob?.status, .queued)
    }

    @MainActor
    func testRequestWaitsForTheConnectionOfflineAndRefusesWithoutTheCapability() async throws {
        let offline = FixtureDeviceService(scenario: .offlineQueue)
        let model = WorkspaceModel(service: offline)
        let viewed = offline.snapshot.patients[1].id
        await model.requestMDM(for: viewed)
        XCTAssertEqual(model.snapshot.patients[1].mdmJob?.status, .waitingForConnection)

        // A failed request is final, so the clinician can ask again.
        let failed = FixtureDeviceService(scenario: .mdmFailed)
        let retry = WorkspaceModel(service: failed)
        XCTAssertFalse(failed.snapshot.patients[1].mdmRunning)
        await retry.requestMDM(for: failed.snapshot.patients[1].id)
        XCTAssertEqual(retry.snapshot.patients[1].mdmJob?.status, .queued)

        var bare = DeviceCapabilities()
        bare.recording = true
        let release = FixtureDeviceService(scenario: .fivePatients, capabilities: bare)
        let refused = WorkspaceModel(service: release)
        let patient = release.snapshot.patients[1].id
        await refused.requestMDM(for: patient)
        XCTAssertNotNil(refused.errors[.mdm(patient)])
        XCTAssertNil(refused.snapshot.patients[1].mdmJob)

        // Services without the Step 7A command refuse instead of pretending.
        let unavailable = WorkspaceModel(service: UnavailableDeviceService())
        await unavailable.requestMDM(for: patient)
        XCTAssertNotNil(unavailable.errors[.mdm(patient)])
    }
}

@MainActor
private final class FailingNoteService: DeviceService {
    let backing: FixtureDeviceService
    var failNotes = true
    let availability = ServiceAvailability.syntheticPreview
    var snapshot: DeviceSnapshot { backing.snapshot }

    init(backing: FixtureDeviceService) {
        self.backing = backing
    }

    func startShift() throws { backing.startShift() }
    func createPatient(
        displayLabel: String, chiefComplaint: String
    ) throws -> UUID {
        backing.createPatient(
            displayLabel: displayLabel, chiefComplaint: chiefComplaint
        )
    }
    func selectPatient(_ id: UUID) throws {
        try backing.selectPatient(id)
    }
    func setConsent(_ consent: ConsentStatus, for id: UUID) throws {
        try backing.setConsent(consent, for: id)
    }
    func setCaptureMode(_ mode: CaptureMode, for id: UUID) throws {
        try backing.setCaptureMode(mode, for: id)
    }
    func replaceContext(_ context: [ContextItem], for id: UUID) throws {
        try backing.replaceContext(context, for: id)
    }
    func updateNote(_ text: String, for id: UUID) throws {
        if failNotes { throw DeviceServiceError.unavailable }
        try backing.updateNote(text, for: id)
    }
    func savePreference(_ preference: SavedPreference) throws {
        backing.savePreference(preference)
    }
}
#endif
