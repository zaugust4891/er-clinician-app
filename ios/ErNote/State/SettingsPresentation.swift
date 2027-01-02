import ErNoteDesign
import ErNoteKit
import Foundation

/// The Settings screen (5.8.1). Facts and links only: nothing here is a switch, because nothing
/// here is optional.
struct SettingsPresentation {
    struct Account: Equatable {
        let title: String
        let message: String
        var needsSignIn = false
    }

    let account: Account
    let syncSymbol: Symbol
    /// The title of the notice on the screen the row opens, so the two can't disagree.
    let syncDetail: String
    let definitionsDetail: String
    let about: [KeyValueItem]
    /// Only the device core can be connected to a server. Debug builds only.
    let canConfigureConnection: Bool

    /// - Parameters:
    ///   - version: From `version(_:)`.
    ///   - mode: The Debug build's mode. Nil in a Release build.
    init(
        _ snapshot: DeviceSnapshot, availability: ServiceAvailability, capabilities: DeviceCapabilities,
        session: AccountSession.State = .unavailable, version: String, mode: String? = nil, now: Date = .now
    ) {
        account = Self.account(session) ?? Self.accountWithoutSignIn(availability, capabilities)
        let sync = SyncSummary(snapshot, now: now)
        syncSymbol = sync.symbol
        syncDetail = sync.banner?.title ?? sync.statement
        let templates = snapshot.preferences.filter { $0.kind == .template }.count
        definitionsDetail = Copy.Settings.definitions(
            templates: UInt64(templates), prompts: UInt64(snapshot.preferences.count - templates)
        )
        about = [
            KeyValueItem(Copy.Settings.version, version, isMeasured: true),
            KeyValueItem(Copy.Settings.mode, mode ?? Copy.Settings.release)
        ]
        canConfigureConnection = availability == .localCore
    }

    /// "0.1.0 (1)", from the app's Info.plist.
    static func version(_ info: [String: Any]?) -> String {
        let version = info?["CFBundleShortVersionString"] as? String ?? "–"
        guard let build = info?["CFBundleVersion"] as? String else { return version }
        return "\(version) (\(build))"
    }

    /// Nil when nobody is known.
    private static func account(_ session: AccountSession.State) -> Account? {
        switch session {
        case .unavailable, .signedOut: nil
        case .signedIn(let name): Account(title: name, message: Copy.Settings.signedIn)
        case .expired(let name): Account(title: name, message: Copy.Settings.expired, needsSignIn: true)
        case .disabled(let name):
            Account(title: name, message: Copy.SignIn.disabledTitle + ". " + Copy.SignIn.disabledMessage, needsSignIn: true)
        }
    }

    /// Without sign-in only a Debug build can reach a server, and a preview reports every
    /// capability, so neither may read as a signed-in account.
    private static func accountWithoutSignIn(
        _ availability: ServiceAvailability, _ capabilities: DeviceCapabilities
    ) -> Account {
        #if DEBUG
        if availability == .syntheticPreview {
            return Account(title: "Synthetic preview", message: "No account. Changes are lost when the app closes.")
        }
        if availability == .localCore, capabilities.sync {
            return Account(title: "Development account", message: "Set up in Development connection. Synthetic data only.")
        }
        #endif
        return Account(title: Copy.Settings.signedOut, message: Copy.Settings.signedOutMessage)
    }
}
