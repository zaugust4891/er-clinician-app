#if DEBUG
import ErNoteDesign
import ErNoteKit
import XCTest
@testable import ErNote

/// 5.8.2: the template and prompt list.
@MainActor
final class DefinitionsPresentationTests: XCTestCase {
    private func groups(_ definitions: [SavedPreference]) -> [DefinitionsPresentation.Group] {
        DefinitionsPresentation(definitions, availability: .localCore).groups
    }

    func testGroupsKeepTheirOrderWhateverTheCoreReturns() {
        let saved = FixtureDeviceService(scenario: .savedDefinitions).snapshot.preferences
        for definitions in [saved, saved.reversed(), saved.shuffled()] {
            let list = groups(definitions)
            XCTAssertEqual(list.map(\.title), ["Section templates", "Saved prompts"])
            XCTAssertEqual(
                list[0].rows.map(\.title),
                ["HPI", "Review of systems", "Physical exam", "Medical decision making", "Disposition"]
            )
            XCTAssertEqual(list[1].rows.map(\.title), ["Hospitalist handoff", "Discharge instructions", "Work note"])
        }
    }

    func testRowsShowVersionDefaultAndAKindTheNameDoesNotGive() {
        let list = groups(FixtureDeviceService(scenario: .savedDefinitions).snapshot.preferences)
        XCTAssertEqual(
            list[0].rows.map(\.detail), ["Version 2", "Version 1", "Version 1", "Version 4 · Default", "Version 1"]
        )
        XCTAssertEqual(list[1].rows.map(\.detail), [
            "Admission message · Version 3 · Default", "Version 2 · Default", "Custom prompt · Version 1"
        ])
    }

    func testEqualNamesNeverTradePlaces() {
        let twins = (0..<6).map { _ in SavedPreference(section: "HPI", instructions: "Synthetic", version: 1) }
        let expected = twins.map(\.id.uuidString).sorted()
        XCTAssertEqual(groups(twins)[0].rows.map(\.id.uuidString), expected)
        XCTAssertEqual(groups(twins.reversed())[0].rows.map(\.id.uuidString), expected)
    }

    func testEmptyGroupsSayWhatGoesThereAndAddTheirOwnKind() {
        let list = groups([])
        XCTAssertTrue(list.allSatisfy { $0.rows.isEmpty && !$0.empty.isEmpty })
        XCTAssertEqual(list.map(\.add), ["Add template", "Add prompt"])
        XCTAssertEqual(list.map(\.id.blank.kind), [.template, .custom])
        XCTAssertEqual(list.map(\.id.blank.version), [0, 0])
        // The editor can't save a prompt until it is named.
        XCTAssertEqual(list[1].id.blank.section, "")
    }

    func testOnlyAPreviewSaysChangesAreLost() {
        func storage(_ availability: ServiceAvailability) -> String {
            DefinitionsPresentation([], availability: availability).storage
        }
        XCTAssertEqual(storage(.localCore), Copy.Definitions.saved)
        XCTAssertTrue(storage(.localCore).hasPrefix("Saved on this phone."))
        XCTAssertFalse(storage(.syntheticPreview).contains("Saved on this phone"))
    }

    /// The fixture stands in for `save_definition` in the core.
    func testFixtureSavesAVersionAndMovesTheDefaultWithinItsKind() throws {
        let service = FixtureDeviceService(scenario: .savedDefinitions)
        let hpi = try XCTUnwrap(service.snapshot.preferences.first { $0.section == "HPI" })
        service.savePreference(SavedPreference(
            id: hpi.id, section: hpi.section, instructions: "Changed", isDefault: true, version: hpi.version
        ))
        let list = groups(service.snapshot.preferences)
        XCTAssertEqual(list[0].rows.first?.detail, "Version 3 · Default")
        XCTAssertEqual(list[0].rows[3].detail, "Version 5")
        XCTAssertEqual(list[1].rows.filter(\.definition.isDefault).count, 2, "other kinds keep their default")
    }

    /// The real core: what the list shows after a save, an edit and a reopen.
    func testCoreVersionsReachTheList() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let database = directory.appendingPathComponent("device.sqlite")
        let service = RustDeviceService(databaseURL: database, accountScope: "synthetic-definitions")
        try await service.load()
        let exam = SavedPreference(section: "Exam", instructions: "Synthetic", isDefault: true)
        try await service.savePreference(exam)
        try await service.savePreference(SavedPreference(
            section: "Admission message", instructions: "Synthetic", kind: .admissionMessage
        ))
        try await service.savePreference(SavedPreference(
            id: exam.id, section: "Exam", instructions: "Changed", isDefault: true, version: 1
        ))
        try await service.close()
        let reopened = RustDeviceService(databaseURL: database, accountScope: "synthetic-definitions")
        try await reopened.load()
        let list = groups(reopened.snapshot.preferences)
        XCTAssertEqual(list[0].rows.map(\.title), ["Physical exam"])
        XCTAssertEqual(list[0].rows.map(\.detail), ["Version 2 · Default"])
        XCTAssertEqual(list[1].rows.map(\.title), ["Admission message"])
        XCTAssertEqual(list[1].rows.map(\.detail), ["Version 1"])
        try await reopened.close()
    }
}
#endif
