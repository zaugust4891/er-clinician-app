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
}

@MainActor
private final class FailingNoteService: DeviceService {
    let backing: FixtureDeviceService
    var failNotes = true
    let availability = ServiceAvailability.syntheticPreview
    let supportsRecording = false
    let supportsGeneration = false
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
