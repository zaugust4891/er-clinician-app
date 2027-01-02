#if DEBUG
import Foundation

/// Debug builds only: every session state without Cognito, from `-ErNoteSession <state>`.
/// The password picks the answer: `wrong`, `offline` and `disabled` fail; anything else signs in.
struct StubSignIn: SignInProvider {
    enum Start: String, CaseIterable {
        case signedOut, signedIn, expired, disabled
        /// Signed in, until a fixture's server refuses the account (`expiresAfter`).
        case expiring
    }
    struct UnknownState: Error {}

    static let username = "synthetic-physician"
    /// Long enough to open a sheet and type in it first.
    static let expiresAfter = Duration.seconds(20)

    let start: Start
    var delay: Duration = .milliseconds(600)
    var onSignIn: @MainActor () -> Void = {}

    /// Nil without the argument. Throws for an unknown state, so a typo never opens the app.
    static func start(in arguments: [String]) throws -> Start? {
        guard let index = arguments.firstIndex(of: "-ErNoteSession") else { return nil }
        guard let start = arguments.dropFirst(index + 1).first.flatMap(Start.init) else { throw UnknownState() }
        return start
    }

    var restored: AccountSession.State {
        switch start {
        case .signedOut: .signedOut
        case .signedIn, .expiring: .signedIn(username: Self.username)
        case .expired: .expired(username: Self.username)
        case .disabled: .disabled(username: Self.username)
        }
    }

    func signIn(username: String, password: String) async -> SignInResult {
        try? await Task.sleep(for: delay)
        switch password {
        case "wrong": return .rejected
        case "offline": return .unreachable
        case "disabled": return .disabled
        default:
            onSignIn()
            return .signedIn
        }
    }
}
#endif
