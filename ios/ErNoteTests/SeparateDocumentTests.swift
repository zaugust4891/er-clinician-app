#if DEBUG
import ErNoteDesign
import ErNoteKit
import UIKit
import XCTest
@testable import ErNote

/// 5.8.5: a separate document has its own review and export, and neither touches the note.
@MainActor
final class SeparateDocumentTests: XCTestCase {
    private func reader(_ snapshot: DeviceSnapshot, _ document: UUID? = nil) -> DocumentReaderPresentation {
        let hall = snapshot.patients[4]
        return DocumentReaderPresentation(
            patientID: hall.id, documentID: document ?? hall.derivedDocuments[0].id, in: snapshot
        )
    }

    func testReviewThenExportChangeOnlyThatDocument() async throws {
        let fixture = FixtureDeviceService(scenario: .derivedDocumentReady)
        let model = WorkspaceModel(service: fixture)
        let before = model.snapshot
        let hall = before.patients[4]
        let document = hall.derivedDocuments[0]
        let note = try await fixture.exportNote(for: hall.id)

        XCTAssertNil(reader(model.snapshot).exportText, "nothing leaves the app before review")
        XCTAssertTrue(reader(model.snapshot).canReview)
        await model.reviewDocument(document.id, for: hall.id)
        XCTAssertNil(model.errors[.reviewDocument(hall.id)])
        XCTAssertFalse(reader(model.snapshot).canReview)
        XCTAssertEqual(reader(model.snapshot).exportText, document.text, "the exact text")
        let reviewedAt = model.snapshot.patients[4].derivedDocuments[0].reviewedAt
        XCTAssertNotNil(reviewedAt)
        XCTAssertNil(model.snapshot.patients[4].derivedDocuments[0].lastExport, "a review is not an export")

        await model.recordExport(.copied, of: document.id, for: hall.id)
        XCTAssertEqual(model.snapshot.patients[4].derivedDocuments[0].lastExport?.kind, .copied)
        await model.recordExport(.shared, of: document.id, for: hall.id)
        XCTAssertEqual(model.snapshot.patients[4].derivedDocuments[0].lastExport?.kind, .shared)
        await model.reviewDocument(document.id, for: hall.id)
        XCTAssertEqual(model.snapshot.patients[4].derivedDocuments[0].reviewedAt, reviewedAt, "the first review stays")

        var after = model.snapshot
        after.patients[4].derivedDocuments = hall.derivedDocuments
        XCTAssertEqual(after, before, "the note, the selection and RM 7's recording are the same")
        let same = try await fixture.exportNote(for: hall.id)
        XCTAssertEqual(same, note)
    }

    func testExportIsRefusedBeforeReviewAndOnAnUnfinishedDocument() async throws {
        let model = WorkspaceModel(service: FixtureDeviceService(scenario: .derivedDocumentReady))
        let hall = model.snapshot.patients[4]
        await model.recordExport(.copied, of: hall.derivedDocuments[0].id, for: hall.id)
        XCTAssertNotNil(model.errors[.exportDocument(hall.id)])
        XCTAssertEqual(model.snapshot.patients[4], hall)

        let failed = WorkspaceModel(service: FixtureDeviceService(scenario: .derivedDocumentFailed))
        let visit = failed.snapshot.patients[4]
        await failed.reviewDocument(visit.derivedDocuments[0].id, for: visit.id)
        XCTAssertNotNil(failed.errors[.reviewDocument(visit.id)])
        XCTAssertEqual(failed.snapshot.patients[4], visit)
        XCTAssertEqual(reader(failed.snapshot).notice, Copy.Document.missing)
    }

    func testRunningThePromptAgainStartsUnreviewed() async throws {
        let fixture = FixtureDeviceService(scenario: .derivedDocumentReady, documentStep: .milliseconds(5))
        let model = WorkspaceModel(service: fixture)
        let hall = model.snapshot.patients[4]
        let first = hall.derivedDocuments[0]
        await model.reviewDocument(first.id, for: hall.id)
        let prompt = try XCTUnwrap(model.snapshot.preferences.first { $0.id == first.promptID })
        let requested = await model.runPrompt(prompt, noteVersion: hall.noteVersion, for: hall.id)
        XCTAssertTrue(requested)
        for _ in 0..<500 where model.snapshot.patients[4].derivedDocuments[0].finishedText == nil {
            try await Task.sleep(for: .milliseconds(5))
        }
        let documents = model.snapshot.patients[4].derivedDocuments
        XCTAssertEqual(documents.count, 2)
        XCTAssertNotNil(documents[0].finishedText)
        XCTAssertNil(documents[0].reviewedAt)
        XCTAssertNotNil(documents[1].reviewedAt)
    }

    func testAChangedNoteOrAMissingDocumentStopsCopyAndShare() {
        let snapshot = FixtureDeviceService(scenario: .derivedDocumentReady).snapshot
        let changes: [(String, (inout PatientView) -> Void)] = [
            ("reopened", { $0.phase = .finalizing }), ("another version", { $0.noteVersion += 1 })
        ]
        for (name, change) in changes {
            var changed = snapshot
            changed.patients[4].derivedDocuments[0].reviewedAt = .now
            change(&changed.patients[4])
            let stopped = reader(changed)
            XCTAssertEqual(stopped.notice, Copy.Document.outdated, name)
            XCTAssertNotNil(stopped.document?.text, "\(name): it can still be read")
            XCTAssertNil(stopped.exportText, name)
            XCTAssertFalse(stopped.canReview, name)
        }
        let gone = reader(snapshot, UUID())
        XCTAssertEqual(gone.notice, Copy.Document.missing)
        XCTAssertNil(gone.document)
        XCTAssertNil(gone.exportText)
    }

    func testTheRowSaysTheLatestStateAndNothingClaimsDelivery() {
        var document = FixtureDeviceService(scenario: .derivedDocumentReady).snapshot.patients[4].derivedDocuments[0]
        let at = Date(timeIntervalSince1970: 1_790_000_000)
        let time = at.formatted(date: .omitted, time: .shortened)
        let unreviewed = DocumentPresentation(document)
        XCTAssertEqual(unreviewed.state.title, "Not reviewed")
        XCTAssertEqual(unreviewed.detail, "Not reviewed\n" + unreviewed.source)
        document.reviewedAt = at
        let reviewed = DocumentPresentation(document)
        XCTAssertEqual(reviewed.state.title, "Reviewed " + time)
        document.lastExport = .init(.copied, at: at)
        XCTAssertEqual(DocumentPresentation(document).state.title, "Copied " + time)
        document.lastExport = .init(.shared, at: at)
        XCTAssertEqual(DocumentPresentation(document).state.title, "Shared " + time)
        XCTAssertEqual(DocumentPresentation(document).review.title, "Reviewed " + time, "the reader keeps both")
        XCTAssertEqual(DocumentPresentation.news([unreviewed], [reviewed]), [], "a review isn't a new document")
    }

    func testTheCopiedTextIsExact() async throws {
        let model = WorkspaceModel(service: FixtureDeviceService(scenario: .derivedDocumentReady))
        let hall = model.snapshot.patients[4]
        await model.reviewDocument(hall.derivedDocuments[0].id, for: hall.id)
        let board = UIPasteboard.withUniqueName()
        defer { UIPasteboard.remove(withName: board.name) }
        _ = NoteClipboard.copy(try XCTUnwrap(reader(model.snapshot).exportText), to: board)
        XCTAssertEqual(board.string, hall.derivedDocuments[0].text)
    }
}
#endif
