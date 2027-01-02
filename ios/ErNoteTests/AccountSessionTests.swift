#if DEBUG
import ErNoteDesign
import ErNoteKit
import XCTest
@testable import ErNote

/// 5.9.1: the session states and what moves between them.
@MainActor
final class AccountSessionTests: XCTestCase {
    private let account = StubSignIn.username
    private let now = Date(timeIntervalSince1970: 1_790_000_252)

    private func session(_ start: StubSignIn.Start) -> AccountSession {
        AccountSession(provider: StubSignIn(start: start, delay: .zero))
    }

    private func refused(retryAt: Date? = nil) -> SyncPresentation {
        SyncPresentation(retryAt: retryAt, status: "authentication", queued: 1)
    }

    func testWithoutSignInTheAppOpensAndTheServerCannotChangeThat() async {
        let session = AccountSession()
        XCTAssertFalse(session.blocksWorkspace)
        session.observe(refused())
        await session.signIn(username: account, password: "synthetic")
        XCTAssertEqual(session.state, .unavailable)
    }

    func testSignInOpensTheWorkspaceOnlyWhenAccepted() async {
        let session = session(.signedOut)
        for (password, failure) in [("wrong", Copy.Failure.signInRejected), ("offline", .signInUnreachable)] {
            await session.signIn(username: account, password: password)
            XCTAssertEqual(session.state, .signedOut)
            XCTAssertEqual(session.failure, failure)
            XCTAssertTrue(session.blocksWorkspace)
            XCTAssertFalse(session.isSigningIn)
        }
        await session.signIn(username: account, password: "disabled")
        XCTAssertEqual(session.state, .disabled(username: account))
        XCTAssertTrue(session.blocksWorkspace)
        await session.signIn(username: account, password: "synthetic")
        XCTAssertEqual(session.state, .signedIn(username: account))
        XCTAssertNil(session.failure)
        XCTAssertFalse(session.blocksWorkspace)
    }

    func testAnOpenWorkspaceStaysOpenWhateverTheAnswer() async {
        let session = session(.expired)
        for password in ["wrong", "offline", "disabled"] {
            let attempt = Task { await session.signIn(username: account, password: password) }
            await Task.yield()
            XCTAssertFalse(session.blocksWorkspace, "while signing in")
            await attempt.value
            XCTAssertFalse(session.blocksWorkspace, password)
            XCTAssertTrue(session.state.needsSignIn, password)
        }
    }

    func testOnlyANewRefusalExpiresTheSession() async {
        let session = session(.signedIn)
        session.observe(SyncPresentation(status: "offline", queued: 3))
        XCTAssertEqual(session.state, .signedIn(username: account))

        session.observe(refused(retryAt: now))
        XCTAssertEqual(session.state, .expired(username: account), "a refusal never reads as turned off")

        await session.signIn(username: account, password: "synthetic")
        // The core repeats its old answer until the next round, and drops a passed retry time.
        session.observe(refused(retryAt: now))
        session.observe(refused())
        XCTAssertEqual(session.state, .signedIn(username: account))

        session.observe(refused(retryAt: now.addingTimeInterval(4)))
        XCTAssertEqual(session.state, .expired(username: account), "the new token was refused too")
    }

    /// The core saves its last status, so a new sign-in can open a store that still says refused.
    func testASavedRefusalDoesNotUndoASignInFromTheSignInScreen() async {
        for saved in [nil, now] as [Date?] {
            let session = session(.signedOut)
            await session.signIn(username: account, password: "synthetic")
            session.observe(refused(retryAt: saved))
            XCTAssertEqual(session.state, .signedIn(username: account))
            session.observe(refused(retryAt: now.addingTimeInterval(4)))
            XCTAssertEqual(session.state, .expired(username: account))
        }
    }

    func testTheReminderComesOncePerExpiry() async {
        let session = session(.expired)
        XCTAssertFalse(session.reminded)
        session.reminderShown()
        session.observe(refused(retryAt: now))
        await session.signIn(username: account, password: "wrong")
        XCTAssertTrue(session.reminded)

        session.reminderShown()
        XCTAssertNil(session.failure, "an old failure is not shown when the sheet opens again")

        await session.signIn(username: account, password: "synthetic")
        XCTAssertFalse(session.reminded)
    }

    func testAnUnknownLaunchStateIsRefused() throws {
        XCTAssertNil(try StubSignIn.start(in: ["app"]))
        XCTAssertEqual(try StubSignIn.start(in: ["app", "-ErNoteSession", "expired"]), .expired)
        XCTAssertThrowsError(try StubSignIn.start(in: ["app", "-ErNoteSession", "typo"]))
        XCTAssertThrowsError(try StubSignIn.start(in: ["app", "-ErNoteSession"]))
    }
}
#endif
