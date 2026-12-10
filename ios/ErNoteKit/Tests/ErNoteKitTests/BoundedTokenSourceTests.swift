import Foundation
import XCTest
import ErNoteKit

/// G9: Rust waits for a token on its own network thread while platform sign-in is
/// async. These run the bridge the way Rust does, on a background thread.
final class BoundedTokenSourceTests: XCTestCase {
    private func callFromNetworkThread(
        _ source: BoundedTokenSource, forceRefresh: Bool
    ) async -> Result<String, Error> {
        await withCheckedContinuation { continuation in
            Thread.detachNewThread {
                continuation.resume(returning: Result { try source.accessToken(forceRefresh: forceRefresh) })
            }
        }
    }

    @MainActor
    func testARefreshThatNeedsTheMainActorCompletesWithoutDeadlock() async throws {
        let source = BoundedTokenSource(timeout: 5) { forceRefresh in
            try await Task.sleep(nanoseconds: 50_000_000)
            return await MainActor.run { forceRefresh ? "synthetic-refreshed" : "synthetic" }
        }
        let token = try await callFromNetworkThread(source, forceRefresh: true).get()
        XCTAssertEqual(token, "synthetic-refreshed")
        XCTAssertEqual(source.lastOutcome, .token(refreshed: true))
    }

    func testAStuckRefreshFailsWithinTheBoundInsteadOfHanging() async {
        let source = BoundedTokenSource(timeout: 0.3) { _ in
            try await Task.sleep(nanoseconds: 60_000_000_000)
            return "never"
        }
        let started = Date()
        let result = await callFromNetworkThread(source, forceRefresh: true)
        XCTAssertThrowsError(try result.get())
        XCTAssertLessThan(Date().timeIntervalSince(started), 5)
        XCTAssertEqual(source.lastOutcome, .timedOut)
    }

    func testAFailedOrEmptyFetchIsATypedFailure() async {
        struct SignInRequired: Error {}
        let failing = BoundedTokenSource { _ in throw SignInRequired() }
        let refused = await callFromNetworkThread(failing, forceRefresh: false)
        XCTAssertThrowsError(try refused.get())
        XCTAssertEqual(failing.lastOutcome, .failed)
        let empty = BoundedTokenSource { _ in "  " }
        let blank = await callFromNetworkThread(empty, forceRefresh: false)
        XCTAssertThrowsError(try blank.get())
        XCTAssertEqual(empty.lastOutcome, .failed)
    }

    @MainActor
    func testTheMainThreadIsRefusedRatherThanBlocked() {
        let source = BoundedTokenSource { _ in "synthetic" }
        XCTAssertThrowsError(try source.accessToken(forceRefresh: false))
        XCTAssertEqual(source.lastOutcome, .calledOnMainThread)
    }
}
