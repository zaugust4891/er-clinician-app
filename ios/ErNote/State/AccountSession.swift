import Combine
import ErNoteDesign
import ErNoteKit
import Foundation

/// What a sign-in attempt came back with. A further step, such as an MFA code, is a new case here.
enum SignInResult: Equatable {
    case signedIn, rejected, disabled, unreachable
}

/// Platform sign-in. 5.9.2 supplies the Cognito one; until then only Debug builds have any.
@MainActor
protocol SignInProvider {
    /// The account as the last launch left it. Never `unavailable`.
    var restored: AccountSession.State { get }
    /// The password is used for this call only: never stored, published or logged.
    func signIn(username: String, password: String) async -> SignInResult
}

/// Who is signed in on this phone (5.9.1). The app owns it, not `WorkspaceModel`, because the
/// account decides which store that model may open (5.9.3).
@MainActor
final class AccountSession: ObservableObject {
    enum State: Equatable {
        /// This build has no sign-in. The app opens without an account.
        case unavailable
        case signedOut
        case signedIn(username: String)
        case expired(username: String)
        case disabled(username: String)

        var username: String? {
            switch self {
            case .unavailable, .signedOut: nil
            case .signedIn(let name), .expired(let name), .disabled(let name): name
            }
        }

        /// The account is known but the server won't accept it.
        var needsSignIn: Bool {
            switch self {
            case .expired, .disabled: true
            case .unavailable, .signedOut, .signedIn: false
            }
        }
    }

    @Published private(set) var state: State
    /// Apart from `state`, so signing in again never closes the workspace underneath.
    @Published private(set) var isSigningIn = false
    @Published private(set) var failure: Copy.Failure?
    /// True once the reminder was shown for the current expiry.
    private(set) var reminded = false

    private let provider: (any SignInProvider)?
    /// A workspace that was open stays open, so a live recording or typed text is never hidden.
    private var workspaceOpened: Bool
    /// Nil until the opened store's saved status was read.
    private var wasRefused: Bool?
    private var lastRetry: Date?

    init(provider: (any SignInProvider)? = nil) {
        self.provider = provider
        let restored = provider?.restored ?? .unavailable
        state = restored
        workspaceOpened = Self.opensWorkspace(restored)
    }

    /// True while the sign-in screen stands in place of the workspace.
    var blocksWorkspace: Bool { !workspaceOpened }

    func signIn(username: String, password: String) async {
        guard let provider, !isSigningIn else { return }
        isSigningIn = true
        failure = nil
        let result = await provider.signIn(username: username, password: password)
        isSigningIn = false
        switch result {
        case .signedIn: move(to: .signedIn(username: username))
        case .disabled: move(to: .disabled(username: username))
        case .rejected: failure = .signInRejected
        case .unreachable: failure = .signInUnreachable
        }
    }

    /// Expires the session when the server newly refuses it. The core keeps its last status until
    /// the next round, even across launches, so an old refusal must not undo a sign-in that came
    /// after it. Each refused round sets a new retry time, which goes back to nil once it has passed.
    func observe(_ sync: SyncPresentation) {
        let refused = sync.status == "authentication"
        let retried = sync.retryAt != nil && sync.retryAt != lastRetry
        let isNew = refused && wasRefused.map { !$0 || retried } ?? false
        wasRefused = refused
        lastRetry = refused ? sync.retryAt ?? lastRetry : nil
        if isNew, case .signedIn(let username) = state { move(to: .expired(username: username)) }
    }

    func reminderShown() {
        reminded = true
        failure = nil
    }

    private func move(to next: State) {
        state = next
        if Self.opensWorkspace(next) { workspaceOpened = true }
        if !next.needsSignIn { reminded = false }
    }

    /// An expired account still reads its own work. A disabled one doesn't open a workspace.
    private static func opensWorkspace(_ state: State) -> Bool {
        switch state {
        case .unavailable, .signedIn, .expired: true
        case .signedOut, .disabled: false
        }
    }
}
