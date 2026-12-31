#if DEBUG
import ErNoteDesign
import ErNoteKit
import XCTest
@testable import ErNote

/// 5.8.3: what the editor may save, and what its version list says.
@MainActor
final class DefinitionDraftTests: XCTestCase {
    private let blank = DefinitionsPresentation.Group.ID.templates.blank
    private let saved = SavedPreference(name: "Concise HPI", section: .hpi, instructions: "Brief", version: 2)

    func testSaveSaysWhatIsMissingOrTooLong() {
        var draft = DefinitionDraft(blank)
        XCTAssertFalse(draft.isDirty(from: blank))
        XCTAssertEqual(draft.issue(from: blank), "Missing: name and instructions.")
        draft.name = "  "
        draft.instructions = "Brief"
        XCTAssertEqual(draft.issue(from: blank), "Missing: name.")
        XCTAssertTrue(draft.isDirty(from: blank))
        draft.name = String(repeating: "é", count: 64)
        XCTAssertNil(draft.issue(from: blank), "128 bytes, the core's limit")
        draft.name += "a"
        XCTAssertEqual(draft.issue(from: blank), draft.nameError)
        XCTAssertNotNil(draft.nameError)
        draft.name = "Concise HPI"
        draft.instructions = String(repeating: "a", count: 8_193)
        XCTAssertNotNil(draft.instructionsError)
        draft.instructions = "a\0b"
        XCTAssertNotNil(draft.issue(from: blank))
    }

    func testAnUnchangedVersionIsNotSavedAgain() {
        var draft = DefinitionDraft(saved)
        XCTAssertEqual(draft.issue(from: saved), "No changes to save.")
        draft.isDefault = true
        XCTAssertNil(draft.issue(from: saved))
        XCTAssertTrue(draft.isDirty(from: saved))
    }

    func testSavingKeepsTheSectionAndTheVersionThatWasOpened() {
        var draft = DefinitionDraft(saved)
        draft.name = " Short HPI "
        let command = draft.saving(saved)
        XCTAssertEqual(command.id, saved.id)
        XCTAssertEqual(command.name, "Short HPI")
        XCTAssertEqual(command.section, .hpi)
        XCTAssertEqual(command.version, 2)
    }

    /// Only a default for the same section, or the same kind of prompt, is replaced.
    func testTheDefaultSwitchNamesWhatItReplaces() {
        let others = [
            SavedPreference(name: "Exam", section: .exam, instructions: "", isDefault: true, version: 1),
            SavedPreference(name: "Handoff", instructions: "", isDefault: true, version: 1, kind: .admissionMessage)
        ]
        var draft = DefinitionDraft(saved)
        draft.isDefault = true
        XCTAssertEqual(draft.defaultDetail(saved, among: others + [saved]), "One default per section.")
        let trauma = SavedPreference(name: "Trauma HPI", section: .hpi, instructions: "", isDefault: true, version: 1)
        XCTAssertEqual(draft.defaultDetail(saved, among: others + [trauma]), "Replaces Trauma HPI as the default.")
        draft.isDefault = false
        XCTAssertEqual(draft.defaultDetail(saved, among: [trauma]), "One default per section.")

        let prompt = DefinitionsPresentation.Group.ID.prompts.blank
        var message = DefinitionDraft(prompt)
        message.isDefault = true
        XCTAssertEqual(message.defaultDetail(prompt, among: others), "One default per kind of prompt.")
        message.kind = .admissionMessage
        XCTAssertEqual(message.defaultDetail(prompt, among: others), "Replaces Handoff as the default.")
    }

    func testACopyGetsAFreeNameTheCoreAccepts() {
        XCTAssertEqual(DefinitionDraft.copyName(of: saved, among: [saved]), "Concise HPI copy")
        let copy = SavedPreference(name: "concise hpi copy", section: .hpi, instructions: "", version: 1)
        XCTAssertEqual(DefinitionDraft.copyName(of: saved, among: [saved, copy]), "Concise HPI copy 2")
        let long = SavedPreference(name: String(repeating: "🫀", count: 32), section: .hpi, instructions: "", version: 1)
        let name = DefinitionDraft.copyName(of: long, among: [])
        XCTAssertLessThanOrEqual(name.utf8.count, 128)
        XCTAssertTrue(name.hasSuffix("🫀 copy"), name)
    }

    func testVersionsAreNewestFirstAndSayWhyOneCannotBeRestored() throws {
        let service = FixtureDeviceService(scenario: .savedDefinitions)
        let mdm = try XCTUnwrap(service.snapshot.preferences.first { $0.section == .mdm })
        let versions = try service.definitionVersions(for: mdm.id)
        let rows = DefinitionVersions(versions, isDirty: false).rows
        XCTAssertEqual(rows.map(\.title), ["Version 4", "Version 3", "Version 2", "Version 1"])
        XCTAssertEqual(rows.map(\.detail), ["Current · Only the default changed", nil, nil, nil])
        XCTAssertEqual(rows.map(\.isCurrent), [true, false, false, false])
        XCTAssertEqual(rows.map(\.restoreBlock), [nil, "The current version says the same.", nil, nil])
        let dirty = DefinitionVersions(versions, isDirty: true).rows
        XCTAssertEqual(dirty.map { $0.restoreBlock != nil }, [false, true, true, true])
        XCTAssertTrue(DefinitionVersions([], isDirty: false).rows.isEmpty)
    }

    func testAVersionFromBeforeARenameShowsItsName() {
        let first = SavedPreference(id: saved.id, name: "HPI", section: .hpi, instructions: "Brief", version: 1)
        XCTAssertEqual(DefinitionVersions([first, saved], isDirty: false).rows.map(\.detail), ["Current", "HPI"])
    }

    /// Editing a template named by its section's code writes the full title. That is no rename.
    func testATemplateSavedBeforeTheEditorIsNotShownAsRenamed() {
        let old = SavedPreference(name: "MDM", section: .mdm, instructions: "Brief", version: 1)
        var draft = DefinitionDraft(old)
        XCTAssertFalse(draft.isDirty(from: old))
        draft.isDefault = true
        let command = draft.saving(old)
        XCTAssertEqual(command.name, "Medical decision making")
        let saved = SavedPreference(
            id: old.id, name: command.name, section: .mdm, instructions: "Brief", isDefault: true, version: 2
        )
        let rows = DefinitionVersions([old, saved], isDirty: false).rows
        XCTAssertEqual(rows.map(\.detail), ["Current · Only the default changed", nil])
        XCTAssertEqual(rows.last?.restoreBlock, "The current version says the same.")
    }

    /// The fixture stands in for `restore_definition` and `duplicate_definition` in the core.
    func testFixtureRestoresTextButNotTheDefaultAndCopiesWithoutIt() async throws {
        let model = WorkspaceModel(service: FixtureDeviceService(scenario: .savedDefinitions))
        let mdm = try XCTUnwrap(model.snapshot.preferences.first { $0.section == .mdm })
        let restored = await model.restorePreference(mdm, version: 1)
        XCTAssertEqual(restored?.version, 5)
        XCTAssertEqual(restored?.isDefault, true)
        XCTAssertEqual(restored?.instructions.contains("wording 1"), true)
        let stale = await model.restorePreference(mdm, version: 2)
        XCTAssertNil(stale)
        XCTAssertEqual(model.failures[.preference(mdm.id)], .conflict)
        let copy = await model.duplicatePreference(mdm, name: "MDM copy")
        XCTAssertEqual(copy?.version, 1)
        XCTAssertEqual(copy?.isDefault, false)
        XCTAssertEqual(copy?.section, .mdm)
    }

    func testVersionsThatCannotBeReadLeaveAnError() async {
        let model = WorkspaceModel(service: UnavailableDeviceService())
        let versions = await model.preferenceVersions(for: saved.id)
        XCTAssertNil(versions)
        XCTAssertNotNil(model.errors[.preferenceVersions(saved.id)])
    }
}
#endif
