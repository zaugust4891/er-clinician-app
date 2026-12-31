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
                [
                    "Concise HPI", "Trauma HPI", "Review of systems", "Physical exam", "Medical decision making",
                    "Disposition"
                ]
            )
            XCTAssertEqual(list[1].rows.map(\.title), ["Hospitalist handoff", "Discharge instructions", "Work note"])
        }
    }

    func testRowsShowVersionDefaultAndAKindTheNameDoesNotGive() {
        let list = groups(FixtureDeviceService(scenario: .savedDefinitions).snapshot.preferences)
        XCTAssertEqual(list[0].rows.map(\.detail), [
            "HPI · Version 2 · Default", "HPI · Version 1", "Version 1", "Version 1", "Version 4 · Default", "Version 1"
        ])
        XCTAssertEqual(list[1].rows.map(\.detail), [
            "Admission message · Version 3 · Default", "Version 2 · Default", "Custom prompt · Version 1"
        ])
    }

    func testEqualNamesNeverTradePlaces() {
        let twins = (0..<6).map { _ in SavedPreference(name: "HPI", section: .hpi, instructions: "Synthetic", version: 1) }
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
        // The editor can't save either until it is named.
        XCTAssertEqual(list.map(\.id.blank.name), ["", ""])
        XCTAssertEqual(list.map(\.id.blank.section), [.hpi, nil])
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
    func testFixtureSavesAVersionAndMovesTheDefaultWithinItsSection() throws {
        let service = FixtureDeviceService(scenario: .savedDefinitions)
        let trauma = try XCTUnwrap(service.snapshot.preferences.first { $0.name == "Trauma HPI" })
        service.savePreference(SavedPreference(
            id: trauma.id, name: trauma.name, section: .hpi, instructions: "Changed", isDefault: true, version: 1
        ))
        let list = groups(service.snapshot.preferences)
        XCTAssertEqual(list[0].rows[0].detail, "HPI · Version 3", "it gave up the default")
        XCTAssertEqual(list[0].rows[1].detail, "HPI · Version 2 · Default")
        XCTAssertEqual(list[0].rows[4].detail, "Version 4 · Default", "another section keeps its default")
        XCTAssertEqual(list[1].rows.filter(\.definition.isDefault).count, 2, "other kinds keep their default")
    }

    /// The real core: name and section apart, one default per section, versions, a copy that can
    /// be saved again, a restore that leaves the default alone, and all of it after a reopen.
    func testCoreKeepsNamesVersionsAndOneDefaultPerSection() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let database = directory.appendingPathComponent("device.sqlite")
        let service = RustDeviceService(databaseURL: database, accountScope: "synthetic-definitions")
        try await service.load()
        let model = WorkspaceModel(service: service)

        // As 5.8.2 saved it: named by its section's code.
        let exam = await model.savePreference(
            SavedPreference(name: "Exam", section: .exam, instructions: "Synthetic", isDefault: true)
        )
        XCTAssertEqual(exam?.version, 1)
        await model.savePreference(
            SavedPreference(name: "Handoff", instructions: "Synthetic", kind: .admissionMessage)
        )
        let created = await model.savePreference(
            SavedPreference(name: "Concise HPI", section: .hpi, instructions: "First", isDefault: true)
        )
        let concise = try XCTUnwrap(created)
        var draft = DefinitionDraft(concise)
        draft.name = "Short HPI"
        draft.instructions = "Second"
        let edited = await model.savePreference(draft.saving(concise))
        let renamed = try XCTUnwrap(edited)
        XCTAssertEqual([renamed.name, renamed.instructions], ["Short HPI", "Second"])
        XCTAssertEqual(renamed.section, .hpi)

        // The stale version is refused, and nothing is saved.
        let refused = await model.savePreference(draft.saving(concise))
        XCTAssertNil(refused)
        XCTAssertEqual(model.failures[.preference(concise.id)], .conflict)

        let duplicated = await model.duplicatePreference(renamed, name: "Trauma HPI")
        let copy = try XCTUnwrap(duplicated)
        XCTAssertEqual([copy.name, copy.instructions], ["Trauma HPI", "Second"])
        XCTAssertFalse(copy.isDefault)
        var chosen = DefinitionDraft(copy)
        chosen.isDefault = true
        let savedCopy = await model.savePreference(chosen.saving(copy))
        XCTAssertEqual(savedCopy?.version, 2)

        // Short HPI gave up the default as version 3. Version 1, once the default, brings back
        // its name and text only.
        let demoted = try XCTUnwrap(model.snapshot.preferences.first { $0.id == concise.id })
        XCTAssertEqual(demoted.version, 3)
        let restored = await model.restorePreference(demoted, version: 1)
        XCTAssertEqual(restored?.version, 4)
        XCTAssertEqual(restored?.isDefault, false)
        try await service.close()

        let reopened = RustDeviceService(databaseURL: database, accountScope: "synthetic-definitions")
        try await reopened.load()
        let list = groups(reopened.snapshot.preferences)
        XCTAssertEqual(list[0].rows.map(\.title), ["Concise HPI", "Trauma HPI", "Physical exam"])
        XCTAssertEqual(list[0].rows.map(\.detail), [
            "HPI · Version 4", "HPI · Version 2 · Default", "Version 1 · Default"
        ])
        XCTAssertEqual(list[1].rows.map(\.detail), ["Admission message · Version 1"])
        let versions = try await reopened.definitionVersions(for: concise.id)
        XCTAssertEqual(versions.map(\.version), [1, 2, 3, 4])
        XCTAssertEqual(versions.map(\.name), ["Concise HPI", "Short HPI", "Short HPI", "Concise HPI"])
        XCTAssertEqual(versions.map(\.instructions), ["First", "Second", "Second", "First"])
        try await reopened.close()
    }
}
#endif
