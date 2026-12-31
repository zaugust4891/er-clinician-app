#if DEBUG
import ErNoteDesign
import ErNoteKit
import XCTest
@testable import ErNote

/// 5.8.4: running a saved prompt on a signed note. The result is a separate document.
@MainActor
final class RunPromptTests: XCTestCase {
    private typealias Scenario = FixtureDeviceService.Scenario

    private func prompt(_ kind: PreferenceKind, _ snapshot: DeviceSnapshot) throws -> SavedPreference {
        try XCTUnwrap(snapshot.preferences.first { $0.kind == kind })
    }

    private func document(_ status: DerivedDocument.Status, text: String? = nil) -> DerivedDocument {
        let prompt = SavedPreference(name: "Work note", instructions: "Synthetic", version: 2, kind: .custom)
        return DerivedDocument(
            prompt: prompt, noteVersion: 4, requestedAt: Date(timeIntervalSince1970: 1_790_000_000), status: status, text: text
        )
    }

    func testRunningAPromptChangesOnlyTheDocuments() async throws {
        let fixture = FixtureDeviceService(scenario: .derivedDocumentFailed)
        let model = WorkspaceModel(service: fixture)
        let before = model.snapshot
        let hall = before.patients[4]
        let export = try await fixture.exportNote(for: hall.id)
        let handoff = try prompt(.admissionMessage, before)

        let requested = await model.runPrompt(handoff, noteVersion: hall.noteVersion, for: hall.id)
        XCTAssertTrue(requested)
        let document = try XCTUnwrap(model.snapshot.patients[4].derivedDocuments.first)
        XCTAssertEqual(document.promptID, handoff.id)
        XCTAssertEqual(document.promptVersion, handoff.version)
        XCTAssertEqual(document.noteVersion, hall.noteVersion)
        XCTAssertEqual(document.status, .queued)
        XCTAssertNil(document.text, "a request is never shown as a result")
        XCTAssertEqual(model.snapshot.patients[4].derivedDocuments.count, 2, "another prompt's failure stays")

        var after = model.snapshot
        after.patients[4].derivedDocuments = hall.derivedDocuments
        XCTAssertEqual(after, before, "the note, the selection and RM 7's recording are the same")
        let same = try await fixture.exportNote(for: hall.id)
        XCTAssertEqual(same, export)
    }

    func testADocumentKeepsTheVersionItWasMadeWith() async throws {
        let fixture = FixtureDeviceService(scenario: .derivedDocumentReady)
        let before = fixture.snapshot.patients[4].derivedDocuments
        let old = try prompt(.dischargeInstructions, fixture.snapshot)
        fixture.savePreference(SavedPreference(
            id: old.id, name: "Renamed", instructions: "Other", version: old.version, kind: old.kind
        ))
        XCTAssertEqual(fixture.snapshot.patients[4].derivedDocuments, before)
        XCTAssertEqual(before.first?.promptName, "Discharge instructions")

        // The sheet's copy of the prompt is now out of date, so it is refused.
        let model = WorkspaceModel(service: fixture)
        let id = fixture.snapshot.patients[4].id
        let stale = await model.runPrompt(old, noteVersion: 4, for: id)
        XCTAssertFalse(stale)
        XCTAssertEqual(model.errors[.runPrompt(id)], Copy.Failure.conflict.message)
        let wrongNote = await model.runPrompt(try prompt(.custom, fixture.snapshot), noteVersion: 3, for: id)
        XCTAssertFalse(wrongNote)
        XCTAssertEqual(model.snapshot.patients[4].derivedDocuments, before)
    }

    func testANewRequestReplacesTheFailedOneAndCannotBeRepeatedWhileOpen() async throws {
        let model = WorkspaceModel(service: FixtureDeviceService(scenario: .derivedDocumentFailed))
        let id = model.snapshot.patients[4].id
        let discharge = try prompt(.dischargeInstructions, model.snapshot)
        func block() -> String? {
            PromptPresentation(model.snapshot.patients[4], in: model.snapshot, capabilities: model.capabilities).block(discharge.id)
        }
        XCTAssertEqual(model.snapshot.patients[4].derivedDocuments.map(\.status), [.failed])
        XCTAssertNil(block(), "a failure is final, so the prompt can run again")
        let first = await model.runPrompt(discharge, noteVersion: 4, for: id)
        XCTAssertTrue(first)
        XCTAssertEqual(model.snapshot.patients[4].derivedDocuments.map(\.status), [.queued])
        XCTAssertEqual(block(), Copy.Document.requested)
        let second = await model.runPrompt(discharge, noteVersion: 4, for: id)
        XCTAssertFalse(second)
        XCTAssertEqual(model.snapshot.patients[4].derivedDocuments.count, 1)
    }

    func testOnlyTheReadyFixtureFinishesARequest() async throws {
        let fixture = FixtureDeviceService(scenario: .derivedDocumentReady, documentStep: .milliseconds(20))
        let model = WorkspaceModel(service: fixture)
        let id = model.snapshot.patients[4].id
        let earlier = model.snapshot.patients[4].derivedDocuments
        let requested = await model.runPrompt(try prompt(.custom, model.snapshot), noteVersion: 4, for: id)
        XCTAssertTrue(requested)
        var seen = [DerivedDocument.Status]()
        for _ in 0..<500 {
            let status = try XCTUnwrap(model.snapshot.patients[4].derivedDocuments.first).status
            if seen.last != status { seen.append(status) }
            if status == .done { break }
            try await Task.sleep(for: .milliseconds(2))
        }
        XCTAssertEqual(seen.last, .done)
        XCTAssertEqual(seen.first, .queued)
        let documents = model.snapshot.patients[4].derivedDocuments
        XCTAssertTrue(documents[0].text?.hasPrefix("Synthetic") == true)
        XCTAssertEqual(Array(documents.dropFirst()), earlier, "the finished document stays")
        XCTAssertEqual(model.snapshot.patients[4].noteVersion, 4)
    }

    func testOfflineRequestWaitsAndSaysItIsStillOnThePhone() async throws {
        let fixture = FixtureDeviceService(scenario: .offlineQueue)
        let item = SavedPreference(name: "Work note", instructions: "Synthetic", kind: .custom)
        fixture.savePreference(item)
        let hall = fixture.snapshot.patients[4]
        try await fixture.runPrompt(item.id, version: 1, noteVersion: hall.noteVersion, for: hall.id)
        let request = try XCTUnwrap(fixture.snapshot.patients[4].derivedDocuments.first)
        XCTAssertEqual(request.status, .waitingForConnection)
        XCTAssertEqual(DocumentPresentation(request).progress?.stages.first, PipelineStage("On this phone", .blocked))
    }

    func testRefusalsLeaveNoDocument() async throws {
        func refused(_ fixture: FixtureDeviceService, _ index: Int, _ item: SavedPreference) async -> Bool {
            let visit = fixture.snapshot.patients[index]
            do {
                try await fixture.runPrompt(item.id, version: item.version, noteVersion: visit.noteVersion, for: visit.id)
                return false
            } catch { return fixture.snapshot.patients[index] == visit }
        }
        let fixture = FixtureDeviceService(scenario: .derivedDocumentFailed)
        let custom = try prompt(.custom, fixture.snapshot)
        for index in 0..<4 {
            let unsigned = await refused(fixture, index, custom)
            XCTAssertTrue(unsigned, "unsigned visit \(index)")
        }
        let template = await refused(fixture, 4, try prompt(.template, fixture.snapshot))
        XCTAssertTrue(template, "a template isn't a prompt")
        let unavailable = FixtureDeviceService(scenario: .derivedDocumentFailed, capabilities: DeviceCapabilities())
        let off = await refused(unavailable, 4, custom)
        XCTAssertTrue(off)

        // Hall 2 has a held change here.
        let held = FixtureDeviceService(scenario: .syncConflict)
        let item = SavedPreference(name: "Work note", instructions: "Synthetic", kind: .custom)
        held.savePreference(item)
        let blocked = await refused(held, 4, held.snapshot.preferences[0])
        XCTAssertTrue(blocked)
        let action = WorkspaceActions(held.snapshot.patients[4], in: held.snapshot, capabilities: held.capabilities)
            .others.first { $0.action == .runPrompt }
        XCTAssertEqual(action?.disabledReason, Copy.Held.blocked("Hall 2"))
    }

    func testTheSheetListsPromptsOnlyAndSaysWhyRunIsOff() throws {
        let fixture = FixtureDeviceService(scenario: .derivedDocumentReady)
        let snapshot = fixture.snapshot
        func sheet(_ patient: PatientView?, _ capabilities: DeviceCapabilities? = nil) -> PromptPresentation {
            PromptPresentation(patient, in: snapshot, capabilities: capabilities ?? fixture.capabilities)
        }
        let signed = sheet(snapshot.patients[4])
        XCTAssertEqual(signed.rows.map(\.title), ["Hospitalist handoff", "Discharge instructions", "Work note"])
        let custom = try prompt(.custom, snapshot).id
        XCTAssertEqual(signed.block(nil), Copy.Document.choose)
        XCTAssertEqual(signed.block(UUID()), Copy.Document.choose, "a prompt removed under the sheet")
        XCTAssertNil(signed.block(custom))
        XCTAssertEqual(sheet(snapshot.patients[3]).block(custom), Copy.Document.unavailable)
        XCTAssertEqual(sheet(nil).block(custom), Copy.Document.unavailable)
        XCTAssertEqual(sheet(snapshot.patients[4], DeviceCapabilities()).block(custom), Copy.Action.promptsNotInBuild)
    }

    func testADocumentCardShowsEachStateWithItsVersions() {
        let expected: [(DerivedDocument.Status, [PipelineStage.State], String)] = [
            (.waitingForConnection, [.blocked, .waiting, .waiting], Copy.Note.Job.waiting),
            (.queued, [.done, .waiting, .waiting], Copy.Note.Job.queued),
            (.running, [.done, .active, .waiting], Copy.Note.Job.running),
            (.failed, [.done, .failed, .waiting], Copy.Document.failed),
            (.done, [.done, .done, .active], Copy.Document.arriving)
        ]
        for (status, states, message) in expected {
            let card = DocumentPresentation(document(status))
            XCTAssertNil(card.text)
            XCTAssertEqual(card.progress?.stages.map(\.state), states, "\(status)")
            XCTAssertEqual(card.progress?.message, message)
            XCTAssertEqual(card.progress?.detail, card.source)
            XCTAssertEqual(card.spoken, "Work note. " + message)
        }
        let ready = DocumentPresentation(document(.done, text: "Synthetic"))
        XCTAssertEqual(ready.title, "Work note")
        XCTAssertEqual(ready.text, "Synthetic")
        XCTAssertNil(ready.progress)
        XCTAssertTrue(ready.source.hasPrefix("Prompt version 2 · note version 4 · Requested "), ready.source)
        // Text from an unfinished job is never shown as the document.
        XCTAssertNil(DocumentPresentation(document(.running, text: "Synthetic")).text)
        XCTAssertNil(DocumentPresentation(document(.done, text: " \n")).text)
    }

    func testOnlyNewsIsAnnounced() {
        let first = document(.done, text: "Synthetic")
        var second = document(.queued)
        let old = [second, first].map(DocumentPresentation.init)
        XCTAssertEqual(DocumentPresentation.news(old, old), [])
        XCTAssertEqual(DocumentPresentation.news([old[1]], old), ["Work note. " + Copy.Note.Job.queued])
        second.status = .done
        second.text = "Synthetic"
        XCTAssertEqual(
            DocumentPresentation.news(old, [second, first].map(DocumentPresentation.init)), ["Work note. " + Copy.Document.ready]
        )
    }
}
#endif
