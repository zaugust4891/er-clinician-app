import Foundation

/// The bridge between Rust's synchronous token callback and async platform sign-in (G9).
///
/// Rust calls `accessToken(forceRefresh:)` on its own network thread and waits for the
/// answer. Platform sign-in is async: the pasted development token now, Amplify in Step 5.
/// This type runs the async fetch in a detached task and waits for it with a bound, so:
///
/// - a slow or stuck refresh can't hold Rust's network thread; Rust gets a typed failure
///   and keeps its queued work for the next round;
/// - the fetch may hop to the main actor, because the waiting thread is never the main
///   thread (a call on the main thread fails at once rather than risk a deadlock);
/// - the fetch must not call back into the device service. The network round that is
///   waiting here holds the service's sync gate, so re-entering would only return busy.
///
/// Tokens are held by whatever `fetch` reads from, never by this type, and never by Rust.
public final class BoundedTokenSource: AccessTokenSource, @unchecked Sendable {
    public typealias Fetch = @Sendable (_ forceRefresh: Bool) async throws -> String

    /// What the last call did, for status screens and tests. Never contains the token.
    public enum Outcome: Equatable, Sendable {
        case token(refreshed: Bool)
        case timedOut
        case failed
        case calledOnMainThread
    }

    private let fetch: Fetch
    private let timeout: TimeInterval
    private let lock = NSLock()
    private var outcome: Outcome?

    /// - Parameter timeout: how long Rust's network thread may wait. Shorter than the
    ///   15-second request timeout, so a stuck refresh fails before a request would.
    public init(timeout: TimeInterval = 10, fetch: @escaping Fetch) {
        self.timeout = timeout
        self.fetch = fetch
    }

    public var lastOutcome: Outcome? { lock.withLock { outcome } }

    public func accessToken(forceRefresh: Bool) throws -> String {
        guard !Thread.isMainThread else {
            record(.calledOnMainThread)
            throw FfiError.InvalidState
        }
        let result = ResultBox()
        let done = DispatchSemaphore(value: 0)
        let fetch = self.fetch
        let task = Task.detached {
            do { result.set(.success(try await fetch(forceRefresh))) }
            catch { result.set(.failure(error)) }
            done.signal()
        }
        guard done.wait(timeout: .now() + timeout) == .success else {
            task.cancel()
            record(.timedOut)
            throw FfiError.Busy
        }
        guard case .success(let token)? = result.get(),
              !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            record(.failed)
            throw FfiError.InvalidState
        }
        record(.token(refreshed: forceRefresh))
        return token
    }

    private func record(_ value: Outcome) { lock.withLock { outcome = value } }
}

private final class ResultBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Result<String, Error>?
    func set(_ result: Result<String, Error>) { lock.withLock { value = result } }
    func get() -> Result<String, Error>? { lock.withLock { value } }
}
