#if DEBUG
import ErNoteDesign
import ErNoteKit
import UIKit
import XCTest
@testable import ErNote

/// 5.7.7: only a signed note leaves the app, unchanged, on a clipboard that stays on this phone.
@MainActor
final class ExportNoteTests: XCTestCase {
    private let disclosure =
        "\n---\nNote assisted by AI documentation tool. All content reviewed and approved by signing provider.\n"

    func testOnlyASignedNoteIsExportedAndNothingElseChanges() async throws {
        let service = FixtureDeviceService(scenario: .signed)
        let model = WorkspaceModel(service: service)
        try service.updateNote("Private scratch text", for: model.snapshot.patients[2].id)
        model.refresh()
        let before = model.snapshot
        for visit in before.patients {
            let text = await model.exportNote(for: visit.id)
            XCTAssertEqual(text != nil, visit.phase == .signed, visit.displayLabel)
            XCTAssertEqual(model.errors[.export(visit.id)] == nil, visit.phase == .signed, visit.displayLabel)
        }
        XCTAssertEqual(model.snapshot, before)

        let exported = await model.exportNote(for: before.patients[2].id)
        let text = try XCTUnwrap(exported)
        XCTAssertTrue(text.contains("HPI:\nSynthetic visit for shortness of breath.\n"))
        XCTAssertTrue(text.contains("Medical Decision Making:\nSynthetic decision making draft.\n"))
        XCTAssertFalse(text.contains("Private scratch text"))
        XCTAssertFalse(text.contains("Synthetic prior visit"), "pasted context is not part of the note")
        XCTAssertTrue(text.hasSuffix(disclosure))
    }

    func testANoteSignedOfflineCanBeExportedBeforeTheServerConfirms() async {
        let model = WorkspaceModel(service: FixtureDeviceService(scenario: .offlineQueue))
        let visit = model.snapshot.patients[3]
        let unsigned = await model.exportNote(for: visit.id)
        XCTAssertNil(unsigned)
        await model.sign(for: visit.id, version: visit.noteVersion, attested: true)
        XCTAssertFalse(model.snapshot.patients[3].signatureConfirmed)
        let signed = await model.exportNote(for: visit.id)
        XCTAssertNotNil(signed)
        XCTAssertNil(model.errors[.export(visit.id)])
    }

    func testTheCopyIsExactStaysOnThisPhoneAndExpires() {
        let board = UIPasteboard.withUniqueName()
        defer { UIPasteboard.remove(withName: board.name) }
        let text = "ED PROVIDER NOTE\n\nHPI:\nSynthetic 🫀 “quoted”\n" + disclosure
        let now = Date.now
        let expiry = NoteClipboard.copy(text, to: board, now: now)
        XCTAssertEqual(board.string, text)
        XCTAssertEqual(board.numberOfItems, 1)
        XCTAssertEqual(expiry, now.addingTimeInterval(600))

        // iOS does not report a pasteboard's options, so check what is handed to it.
        let options = NoteClipboard.options(expiring: expiry)
        XCTAssertEqual(options[.localOnly] as? Bool, true)
        XCTAssertEqual(options[.expirationDate] as? Date, expiry)
    }

    func testSignedDockOffersCopyAndShareWithNoCaption() {
        let model = WorkspaceModel(service: FixtureDeviceService(scenario: .signed))
        let dock = WorkspaceDock(model.snapshot.patients[2], in: model.snapshot, capabilities: DeviceCapabilities())
        XCTAssertEqual([dock.primary.action, dock.secondary?.action], [.copyNote, .share])
        XCTAssertTrue(dock.primary.isEnabled)
        XCTAssertEqual(dock.secondary?.isEnabled, true)
        XCTAssertNil(dock.caption)
        XCTAssertNil(dock.pinnedCaption)
    }
}
#endif
