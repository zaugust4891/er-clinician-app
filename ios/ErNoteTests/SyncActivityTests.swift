#if DEBUG
import ErNoteDesign
import ErNoteKit
import XCTest
@testable import ErNote

/// 5.7.8: Sync and activity, and one visit's held changes.
@MainActor
final class SyncActivityTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_790_000_252)

    private func activity(
        _ snapshot: DeviceSnapshot, availability: ServiceAvailability = .syntheticPreview, sync: Bool = true
    ) -> SyncActivityPresentation {
        var capabilities = DeviceCapabilities()
        capabilities.sync = sync
        return SyncActivityPresentation(snapshot, availability: availability, capabilities: capabilities, now: now)
    }

    func testCountsAreForThePhoneAndHeldVisitsLeadWithThisShift() {
        let snapshot = FixtureDeviceService(scenario: .syncAttention).snapshot
        XCTAssertEqual(snapshot.sync.conflicts, UInt64(snapshot.conflicts.count))
        let screen = activity(snapshot)
        XCTAssertEqual(screen.notice.kind, .caution)
        XCTAssertEqual(screen.notice.title, "4 changes need review")
        XCTAssertEqual(screen.changes.prefix(2).map(\.value), ["2", "1"])
        XCTAssertEqual(screen.audio.map(\.value), ["2", "1", "1"])
        // The core lists the earlier shift first. The one on this shift can be acted on now.
        XCTAssertEqual(screen.held.map(\.title), ["RM 3 · Abdominal pain", "RM 9 · Synthetic dizziness"])
        XCTAssertEqual(screen.held.map(\.detail), ["1 change needs review", "3 changes need review · From an earlier shift"])
        XCTAssertEqual(screen.audioIssues.map(\.title), ["RM 4 · Encounter 1"])
        XCTAssertEqual(screen.audioIssues.first?.patientID, snapshot.patients[1].id)
        XCTAssertFalse(screen.offersSync, "a preview has nothing to sync with")
    }

    func testEveryStateIsAStatementAndNothingIsClaimedForAnUnknownCode() {
        func notice(_ code: String, success: Date? = nil) -> SyncActivityPresentation {
            var snapshot = DeviceSnapshot()
            snapshot.sync = SyncPresentation(lastSuccessAt: success, status: code)
            return activity(snapshot)
        }
        XCTAssertEqual(notice("up_to_date").notice, .init(kind: .success, title: Copy.syncStatus("up_to_date"), message: nil))
        XCTAssertEqual(notice("pending").notice.kind, .info)
        XCTAssertEqual(notice("not_connected").notice.title, Copy.syncStatus("not_connected"))
        XCTAssertEqual(notice("offline").notice.message, Copy.Sync.Banner.offlineMessage)
        XCTAssertEqual(notice("rejected").notice, .init(kind: .caution, title: Copy.syncStatus("rejected"), message: nil))
        XCTAssertEqual(notice("a_future_code").notice.title, Copy.Sync.Pill.check.title)
        XCTAssertEqual(notice("up_to_date").changes.last?.value, Copy.Sync.Activity.never)
        // The server refused a visit's records, and no change on this phone is held.
        let refused = notice("conflict")
        XCTAssertTrue(refused.held.isEmpty)
        XCTAssertEqual(refused.notice.message, Copy.Sync.Banner.conflictNothingHeld)
    }

    func testSyncNowSaysWhyItWaits() {
        var snapshot = FixtureDeviceService(scenario: .offlineQueue).snapshot
        XCTAssertEqual(activity(snapshot, availability: .localCore).syncBlock, Copy.Sync.Activity.waitRecording)
        XCTAssertTrue(activity(snapshot, availability: .localCore).offersSync)
        XCTAssertFalse(activity(snapshot, availability: .localCore, sync: false).offersSync)
        snapshot.patients[0].recorder = .paused
        XCTAssertNil(activity(snapshot, availability: .localCore).syncBlock)
        snapshot.sync.retryAt = now.addingTimeInterval(30)
        let waiting = activity(snapshot, availability: .localCore)
        XCTAssertNotNil(waiting.syncBlock)
        XCTAssertEqual(waiting.changes.last?.key, Copy.Sync.Activity.next)
    }

    func testHeldChangesSayWhatTheyWereAndWhy() throws {
        let snapshot = FixtureDeviceService(scenario: .syncAttention).snapshot
        let earlier = try XCTUnwrap(HeldChangesPresentation(snapshot.conflicts[0].patientID, in: snapshot, now: now))
        XCTAssertFalse(earlier.visit.onShift)
        XCTAssertEqual(earlier.visit.heading, "RM 9 · Synthetic dizziness")
        XCTAssertEqual(earlier.items.map(\.title), ["Recording started", "Recording stopped", "Lab"])
        XCTAssertEqual(earlier.items.map(\.canDiscard), [false, false, true])
        XCTAssertEqual(earlier.items.last?.summary, "Synthetic sodium: 139 mmol/L")
        XCTAssertEqual(Set(earlier.items.map(\.reason)), [Copy.Held.reason("note_signed")])
        // Yesterday's change carries its date.
        XCTAssertEqual(
            earlier.items.first?.time, now.addingTimeInterval(-90_000).formatted(date: .abbreviated, time: .shortened)
        )
        let current = try XCTUnwrap(HeldChangesPresentation(snapshot.patients[3].id, in: snapshot, now: now))
        XCTAssertTrue(current.visit.onShift)
        XCTAssertEqual(current.items.map(\.title), ["Marked ready to sign"])
        XCTAssertNil(HeldChangesPresentation(snapshot.patients[0].id, in: snapshot))
    }

    func testDiscardRemovesOnlyThatChangeAndLeavesTheRecordingAndNotes() async throws {
        let model = WorkspaceModel(service: FixtureDeviceService(scenario: .syncAttention))
        let before = model.snapshot
        let lab = before.conflicts[2]
        await model.discardHeldChange(lab.id, for: lab.patientID)
        XCTAssertNil(model.errors[.discardHeld(lab.patientID)])
        XCTAssertEqual(model.snapshot.conflicts, before.conflicts.filter { $0.id != lab.id })
        XCTAssertEqual(model.snapshot.sync.conflicts, 3)
        XCTAssertEqual(model.snapshot.sync.status, "conflict")
        XCTAssertEqual(model.snapshot.patients, before.patients)
        XCTAssertEqual(model.snapshot.selectedPatientID, before.selectedPatientID)

        // A second confirmation of the same change says so and discards nothing else.
        await model.discardHeldChange(lab.id, for: lab.patientID)
        XCTAssertEqual(model.errors[.discardHeld(lab.patientID)], Copy.Failure.changeNotHeld.message)
        // The core refuses part of a recording, whatever the screen offers.
        await model.discardHeldChange(before.conflicts[0].id, for: lab.patientID)
        XCTAssertNotNil(model.errors[.discardHeld(lab.patientID)])
        XCTAssertEqual(model.snapshot.conflicts.count, 3)
    }

    func testTheLastDiscardLetsTheVisitSyncAgain() async throws {
        let model = WorkspaceModel(service: FixtureDeviceService(scenario: .syncConflict))
        let held = try XCTUnwrap(model.snapshot.conflicts.first)
        XCTAssertEqual(held.patientID, model.snapshot.patients[4].id)
        await model.discardHeldChange(held.id, for: held.patientID)
        XCTAssertTrue(model.snapshot.conflicts.isEmpty)
        XCTAssertEqual(model.snapshot.sync.status, "pending")
        XCTAssertNil(HeldChangesPresentation(held.patientID, in: model.snapshot))
    }

    /// The core refuses every edit, answer, start and signature on a visit with a held change.
    func testAHeldChangeBlocksItsOwnVisitAndNoOther() async throws {
        let service = FixtureDeviceService(scenario: .syncAttention)
        let model = WorkspaceModel(service: service)
        let snapshot = model.snapshot
        let visit = snapshot.patients[3]
        let reason = Copy.Held.blocked("RM 3")
        let actions = WorkspaceActions(visit, in: snapshot, capabilities: model.capabilities)
        XCTAssertEqual(actions.primary.action, .sign)
        XCTAssertEqual(actions.primary.disabledReason, reason)
        XCTAssertEqual(actions.others.first { $0.action == .addData }?.disabledReason, reason)
        XCTAssertEqual(WorkspaceDock(visit, in: snapshot, capabilities: model.capabilities).pinnedCaption, Copy.Held.pinnedBlocked)
        let consent = ConsentPresentation(visit, in: snapshot, capabilities: model.capabilities)
        XCTAssertEqual(consent.consentLock, reason)
        XCTAssertEqual(consent.modeLock, reason)
        XCTAssertEqual(
            SignPresentation(patientID: visit.id, version: visit.noteVersion, in: snapshot).block(attested: true), reason
        )

        // Record, on a visit that could otherwise be recorded, and before anyone is selected.
        var idle = snapshot
        let moved = idle.conflicts[3]
        idle.conflicts = [SyncConflict(
            id: moved.id, patientID: idle.patients[1].id, room: "RM 4", complaint: "Left ankle injury", kind: "sign",
            occurredAt: now, reason: "not_awaiting_sign_off"
        )]
        let recorder = RecorderPresentation(idle.patients[1], in: idle, capabilities: model.capabilities)
        XCTAssertEqual(recorder.hint, Copy.Held.blocked("RM 4"))
        XCTAssertFalse(recorder.canStart)
        let generate = WorkspaceActions(idle.patients[1], in: idle, capabilities: model.capabilities)
        XCTAssertEqual(generate.primary.action, .generateMDM)
        XCTAssertEqual(generate.primary.disabledReason, Copy.Held.blocked("RM 4"))

        // Every other visit is untouched, and the live recording can still be paused.
        XCTAssertNil(NotePresentation.saveBlock(snapshot.patients[2], in: snapshot))
        XCTAssertTrue(WorkspaceActions(snapshot.patients[0], in: snapshot, capabilities: model.capabilities).primary.isEnabled)
        await model.setConsent(.declined, for: visit.id)
        XCTAssertEqual(model.errors[.consent(visit.id)], Copy.Failure.heldChange.message)
        await model.pauseRecording(for: snapshot.patients[0].id)
        XCTAssertNil(model.errors[.recording(snapshot.patients[0].id)])
    }
}
#endif
