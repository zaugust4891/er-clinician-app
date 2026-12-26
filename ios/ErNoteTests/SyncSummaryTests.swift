#if DEBUG
import XCTest
import ErNoteDesign
import ErNoteKit
@testable import ErNote

/// Task 5.3.5: the board's sync pill and pinned banner, from the core's status codes.
@MainActor
final class SyncSummaryTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_790_000_252)

    private func summary(
        _ status: String, queued: UInt64 = 0, awaiting: UInt64 = 0, conflicts: UInt64 = 0,
        lastSuccess: Date? = nil, canSynchronize: Bool = true
    ) -> SyncSummary {
        var snapshot = DeviceSnapshot()
        snapshot.sync = SyncPresentation(lastSuccessAt: lastSuccess, status: status, queued: queued,
                                         awaitingConfirmation: awaiting, conflicts: conflicts)
        return SyncSummary(snapshot, canSynchronize: canSynchronize, now: now)
    }

    func testEveryStatusCodeHasAPillAndOnlyFourHaveABanner() {
        let expected: [(String, Copy.Sync.Pill, Tone, Bool)] = [
            ("up_to_date", .upToDate, .ok, false),
            ("pending", .pending, .info, false),
            ("not_connected", .localOnly, .neutral, false),
            ("offline", .offline, .caution, true),
            ("network_blocked", .networkBlocked, .caution, true),
            ("authentication", .signIn, .caution, true),
            ("conflict", .conflict, .caution, true),
            ("budget_wait", .waiting, .info, false),
            ("rate_limited", .waiting, .info, false),
            ("rejected", .check, .caution, false),
            ("missing_on_server", .check, .caution, false),
            ("a_future_code", .check, .caution, false),
        ]
        for (code, pill, tone, hasBanner) in expected {
            let sync = summary(code, queued: 2)
            XCTAssertEqual(sync.code, code)
            XCTAssertEqual(sync.pill, pill, code)
            XCTAssertEqual(sync.tone, tone, code)
            XCTAssertEqual(sync.banner != nil, hasBanner, code)
            // The counts appear once: in the banner when there is one, otherwise under the pill.
            if let banner = sync.banner {
                XCTAssertNil(sync.detail, code)
                XCTAssertTrue(banner.detail.contains("2 changes queued"), code)
            } else {
                XCTAssertTrue(sync.detail?.contains("2 changes queued") == true, code)
            }
        }
    }

    func testCountsAreFactsWithSingularAndPluralForms() {
        XCTAssertEqual(summary("pending").label, "Pending")
        XCTAssertNil(summary("a_future_code").detail)
        XCTAssertEqual(Copy.Sync.queued(1), "1 change queued")
        XCTAssertEqual(Copy.Sync.queued(11), "11 changes queued")
        XCTAssertEqual(Copy.Sync.conflicts(1), "1 change needs review")
        XCTAssertEqual(Copy.Sync.conflicts(3), "3 changes need review")
        XCTAssertEqual(summary("pending", queued: 1, awaiting: 2).detail, "1 change queued · 2 awaiting confirmation")
        XCTAssertEqual(summary("not_connected", queued: 1).detail, "1 change queued")
        XCTAssertNil(summary("not_connected").detail)
        XCTAssertEqual(summary("conflict", conflicts: 3).banner?.title, "3 changes need review")
        // A 409 can be recorded before the delivery counts catch up.
        XCTAssertEqual(summary("conflict").banner?.title, Copy.syncStatus("conflict"))
        XCTAssertEqual(summary("conflict").banner?.message, Copy.Sync.Banner.conflictNothingHeld)
        XCTAssertEqual(summary("conflict", conflicts: 3).banner?.message, Copy.Sync.Banner.conflictMessage)
        XCTAssertEqual(summary("rejected", queued: 1).detail, "\(Copy.syncStatus("rejected")) · 1 change queued")
    }

    func testLastSuccessfulSyncIsAnAbsoluteTime() {
        let earlier = now.addingTimeInterval(-1_252)
        let offline = summary("offline", queued: 11, lastSuccess: earlier)
        let stamp = earlier.formatted(date: .omitted, time: .shortened)
        XCTAssertEqual(offline.banner?.detail, "11 changes queued · Last sync \(stamp)")
        XCTAssertEqual(summary("offline").banner?.detail, "Not yet synced from this phone")
        XCTAssertEqual(summary("up_to_date", lastSuccess: earlier).detail, "Last sync \(stamp)")
        XCTAssertNil(summary("up_to_date").detail)
        // Not today: the date is part of the fact.
        let lastWeek = now.addingTimeInterval(-7 * 86_400)
        XCTAssertEqual(Copy.Sync.lastSuccess(lastWeek, now: now),
                       "Last sync \(lastWeek.formatted(date: .abbreviated, time: .shortened))")
    }

    func testRetryOnlyWhereAnotherAttemptCanHelp() {
        XCTAssertEqual(summary("offline").banner?.canRetry, true)
        XCTAssertEqual(summary("network_blocked").banner?.canRetry, true)
        XCTAssertEqual(summary("offline", canSynchronize: false).banner?.canRetry, false)
        XCTAssertEqual(summary("authentication").banner?.canRetry, false)
        XCTAssertEqual(summary("conflict", conflicts: 1).banner?.canRetry, false)
    }

    func testManualSyncHonorsRecorderAndRetryDeadline() {
        var capabilities = DeviceCapabilities()
        capabilities.sync = true
        var offline = FixtureDeviceService(scenario: .offlineQueue).snapshot
        func check(_ expected: Bool, availability: ServiceAvailability = .localCore, working: Bool = false,
                   line: UInt = #line) {
            let board = BoardPresentation(offline, availability: availability, capabilities: capabilities,
                                          synchronizing: working, now: now)
            XCTAssertEqual(board.canSynchronize, expected, line: line)
            XCTAssertEqual(board.sync.banner?.canRetry, expected, line: line)
        }
        check(false) // Recording RM 7.
        offline.patients[0].recorder = .pendingStop
        check(false)
        offline.patients[0].recorder = .paused
        check(true)
        check(false, availability: .syntheticPreview)
        check(false, working: true)
        offline.sync.retryAt = now.addingTimeInterval(30)
        check(false)
        offline.sync.retryAt = now
        check(true)
        capabilities.sync = false
        check(false)
    }

    func testBannerShowsWithoutAShiftAndNeverWarnsAboutLoss() {
        var closed = DeviceSnapshot()
        closed.sync = SyncPresentation(status: "offline", queued: 3)
        XCTAssertNotNil(BoardPresentation(closed, availability: .syntheticPreview, capabilities: DeviceCapabilities()).sync.banner)

        for code in ["offline", "network_blocked", "authentication", "conflict"] {
            let banner = summary(code, queued: 1, conflicts: 1).banner
            XCTAssertNotNil(banner, code)
            let text = [banner?.title, banner?.message, banner?.detail].compactMap { $0 }.joined(separator: " ").lowercased()
            for word in ["lost", "loss", "lose", "deleted", "not implemented"] {
                XCTAssertFalse(text.contains(word), "\(code): \(word)")
            }
        }
    }

    func testFixtureScenariosReachEveryBanner() {
        let scenarios: [(FixtureDeviceService.Scenario, Copy.Sync.Pill)] = [
            (.offlineQueue, .offline), (.networkBlocked, .networkBlocked),
            (.signInNeeded, .signIn), (.syncConflict, .conflict),
        ]
        for (scenario, pill) in scenarios {
            let sync = SyncSummary(FixtureDeviceService(scenario: scenario).snapshot)
            XCTAssertEqual(sync.pill, pill)
            XCTAssertNotNil(sync.banner)
            XCTAssertFalse(sync.banner?.detail.contains("Not yet synced") ?? true, "\(scenario)")
        }
        XCTAssertNil(SyncSummary(FixtureDeviceService(scenario: .fivePatients).snapshot).banner)
    }
}
#endif
