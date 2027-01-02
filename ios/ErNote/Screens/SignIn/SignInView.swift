import ErNoteDesign
import ErNoteKit
import SwiftUI

/// In place of the workspace while nobody is signed in (5.9.1).
struct SignInScreen: View {
    @ObservedObject var session: AccountSession
    @State private var credentials: Credentials

    init(session: AccountSession) {
        self.session = session
        _credentials = State(initialValue: Credentials(username: session.state.username ?? ""))
    }

    var body: some View {
        NavigationStack {
            ScreenScaffold(title: "E-mDm", titleDisplay: .large, dock: $credentials.dock(session)) {
                Text(Copy.SignIn.action).typeRole(.title).accessibilityAddTraits(.isHeader)
                if case .disabled = session.state { DisabledNotice() }
                SignInFields(session: session, credentials: $credentials)
                Text(Copy.SignIn.help).typeRole(.body).foregroundStyle(Palette.Ink.secondary)
            }
        }
    }
}

/// Over the workspace when the session expired or the account was turned off (mockup 2h): what
/// still works, what waits, and how much is queued. Closing it any way means working offline.
struct SignInSheet: View {
    @ObservedObject var session: AccountSession
    @ObservedObject var model: WorkspaceModel
    let close: () -> Void
    @State private var credentials: Credentials

    init(session: AccountSession, model: WorkspaceModel, close: @escaping () -> Void) {
        self.session = session
        self.model = model
        self.close = close
        // The same account only. Changing accounts is a sign-out (5.9.4).
        _credentials = State(initialValue: Credentials(username: session.state.username ?? "", isFixed: true))
    }

    var body: some View {
        let sync = SyncSummary(model.snapshot)
        SheetScaffold(
            title: Copy.SignIn.action,
            dock: $credentials.dock(
                session, secondary: DockAction(Copy.SignIn.keepOffline, kind: .secondary, action: close)
            ),
            onCancel: close, banner: { LiveStrip(model: model) }
        ) {
            if case .disabled = session.state {
                DisabledNotice()
            } else {
                StatusBanner(.caution, title: Copy.SignIn.expiredTitle, message: Copy.Sync.Banner.signInMessage)
            }
            SignInFields(session: session, credentials: $credentials)
            FactList([
                Fact(Copy.Microphone.works, symbol: .success, tone: .ok, text: Copy.SignIn.works),
                Fact(Copy.SignIn.waits, symbol: .syncQueued, tone: .caution, text: Copy.SignIn.waiting)
            ])
            VStack(alignment: .leading, spacing: Metrics.Space.xs) {
                Text(sync.facts)
                if let audio = sync.audio { Text(audio) }
            }
            .typeRole(.meta)
            .monospacedDigit()
            .foregroundStyle(Palette.Ink.secondary)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("signInQueue")
        }
        .onAppear { session.reminderShown() }
        .onChange(of: session.state.needsSignIn) { _, needed in
            if !needed { close() }
        }
    }
}

private struct DisabledNotice: View {
    var body: some View {
        StatusBanner(.caution, title: Copy.SignIn.disabledTitle, message: Copy.SignIn.disabledMessage)
    }
}

/// What was typed. It lives only in the view on screen, and the password only until the answer.
private struct Credentials {
    var username: String
    var password = ""
    var isFixed = false

    var account: String { username.trimmingCharacters(in: .whitespacesAndNewlines) }

    var missing: String? {
        var check = FormCheck()
        check.require(Copy.SignIn.username.lowercased(), username)
        check.require(Copy.SignIn.password.lowercased(), password)
        return check.caption
    }
}

@MainActor
private extension Binding where Value == Credentials {
    func dock(_ session: AccountSession, secondary: DockAction? = nil) -> ActionDock {
        let missing = wrappedValue.missing
        return ActionDock(
            primary: DockAction(
                Copy.SignIn.action, isEnabled: missing == nil, isWorking: session.isSigningIn
            ) { submit(to: session) },
            secondary: secondary, caption: missing, stacked: true
        )
    }

    func submit(to session: AccountSession) {
        let entered = wrappedValue
        guard !session.isSigningIn, entered.missing == nil else { return }
        Task {
            await session.signIn(username: entered.account, password: entered.password)
            wrappedValue.password = ""
        }
    }
}

private struct SignInFields: View {
    @ObservedObject var session: AccountSession
    @Binding var credentials: Credentials

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.Space.lg) {
            if let failure = session.failure {
                StatusBanner(.critical, title: failure.message)
                    .onAppear { AccessibilityNotification.Announcement(failure.message).post() }
            }
            if credentials.isFixed {
                Card(padding: 0) {
                    KeyValueList([KeyValueItem(Copy.SignIn.username, credentials.username)])
                        .padding(.horizontal, Metrics.Space.lg)
                }
            } else {
                LabeledField(Copy.SignIn.username, text: $credentials.username)
                    .textContentType(.username)
            }
            LabeledField(Copy.SignIn.password, text: $credentials.password, isSecure: true)
                .textContentType(.password)
        }
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .submitLabel(.go)
        .onSubmit { $credentials.submit(to: session) }
        .disabled(session.isSigningIn)
        .onChange(of: session.state) { _, state in
            guard case .disabled = state else { return }
            AccessibilityNotification.Announcement(Copy.SignIn.disabledTitle).post()
        }
    }
}

#if DEBUG
@MainActor
private func screenPreview(_ start: StubSignIn.Start) -> some View {
    SignInScreen(session: AccountSession(provider: StubSignIn(start: start))).designRoot()
}

@MainActor
private func sheetPreview(_ start: StubSignIn.Start) -> some View {
    SignInSheet(
        session: AccountSession(provider: StubSignIn(start: start)),
        model: WorkspaceModel(service: FixtureDeviceService(scenario: .signInNeeded, referenceDate: .now)), close: {}
    )
    .designRoot()
}

#Preview("Signed out") { screenPreview(.signedOut) }
#Preview("Turned off at launch") { screenPreview(.disabled) }
#Preview("Expired") { sheetPreview(.expired) }
#Preview("Turned off mid-shift") { sheetPreview(.disabled) }
#Preview("Expired, largest text") { sheetPreview(.expired).dynamicTypeSize(.accessibility5) }
#endif
