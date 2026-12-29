#if DEBUG
import Foundation
import SwiftUI
import ErNoteDesign
import ErNoteKit

/// Debug builds only (Phase 5 G6): connect the app to a development server with a
/// pasted development token. Release builds compile none of this.
///
/// The token stays in memory: never `UserDefaults`, a plist, a shared scheme or the
/// Keychain. Relaunching the app means pasting it again (development tokens expire
/// after 24 hours anyway).
///
/// The app's store is bound to the first account that synchronizes into it. To use a
/// different development account, delete the app or erase the Simulator.
@MainActor
final class DevelopmentConnection: ObservableObject {
    struct Account: Decodable, Equatable {
        let organization: String
        let clinician: String
        enum CodingKeys: String, CodingKey {
            case organization = "org_id"
            case clinician = "clinician_id"
        }
    }

    @Published var server = "https://localhost:8443"
    @Published var token = ""
    @Published private(set) var account: Account?
    @Published private(set) var problem: String?
    @Published private(set) var isChecking = false
    @Published private(set) var connectedTo: String?
    /// The account in use, which a later check does not change.
    @Published private(set) var connectedAccount: Account?
    private let tokens = DevelopmentTokenStore()

    /// `https://host[:port]` with nothing after it, the shape the core binds to.
    var origin: String? {
        let text = server.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parts = URLComponents(string: text), parts.scheme == "https",
              let host = parts.host, !host.isEmpty, parts.user == nil,
              parts.query == nil, parts.fragment == nil,
              parts.path.isEmpty || parts.path == "/" else { return nil }
        return "https://\(host)" + (parts.port.map { ":\($0)" } ?? "")
    }

    /// Shows the server's account binding before anything syncs (G6).
    func checkAccount() async {
        account = nil
        problem = nil
        guard let origin, let url = URL(string: origin + "/v1/me") else {
            problem = "Enter an https:// server address with no path, for example https://localhost:8443."
            return
        }
        let pasted = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !pasted.isEmpty else {
            problem = "Paste a development token."
            return
        }
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.setValue("Bearer \(pasted)", forHTTPHeaderField: "Authorization")
        isChecking = true
        defer { isChecking = false }
        do {
            let session = URLSession(configuration: .ephemeral)
            defer { session.finishTasksAndInvalidate() }
            let (data, response) = try await session.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            switch status {
            case 200: account = try JSONDecoder().decode(Account.self, from: data)
            case 401, 403: problem = "The server rejected this token (HTTP \(status)). Mint a fresh one."
            default: problem = "The server answered HTTP \(status)."
            }
        } catch let error as URLError where Self.trustFailures.contains(error.code) {
            problem = "This device doesn't trust the server's certificate. Install the development root (docs/ops/ios-development.md)."
        } catch {
            problem = "Couldn't reach the server: \(error.localizedDescription)"
        }
    }

    func connect(_ model: WorkspaceModel) {
        guard let account, let origin else { return }
        tokens.set(token.trimmingCharacters(in: .whitespacesAndNewlines))
        let store = tokens
        model.configureSync(
            SyncConfigDto(serverOrigin: origin, organizationId: account.organization, clinicianId: account.clinician),
            // A development token can't refresh; a forced refresh rereads whatever is
            // pasted now, so pasting a new token and reconnecting recovers from a 401.
            tokens: BoundedTokenSource { _ in try store.current() }
        )
        connectedTo = model.capabilities.sync ? origin : nil
        connectedAccount = model.capabilities.sync ? account : nil
        if !model.capabilities.sync { problem = "This build has no local core to synchronize." }
    }

    private static let trustFailures: Set<URLError.Code> = [
        .serverCertificateUntrusted, .serverCertificateHasUnknownRoot,
        .serverCertificateHasBadDate, .serverCertificateNotYetValid, .secureConnectionFailed,
    ]
}

/// Read by the token source on Rust's network thread; written on the main actor.
final class DevelopmentTokenStore: @unchecked Sendable {
    private let lock = NSLock()
    private var value = ""
    func set(_ token: String) { lock.withLock { value = token } }
    func current() throws -> String {
        let token = lock.withLock { value }
        guard !token.isEmpty else { throw DeviceServiceError.unavailable }
        return token
    }
}

@MainActor
struct DevelopmentConnectionView: View {
    @ObservedObject var connection: DevelopmentConnection
    @ObservedObject var model: WorkspaceModel

    var body: some View {
        Form {
            Section {
                Text("Debug builds only. Synthetic data only. The token stays in memory until the app quits.")
                    .typeRole(.meta)
            }
            Section("Server") {
                TextField("https://localhost:8443", text: $connection.server)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
            }
            Section("Development token") {
                SecureField("Paste the token", text: $connection.token)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
            Section {
                Button("Check account") { Task { await connection.checkAccount() } }
                    .disabled(connection.isChecking)
                if let account = connection.account {
                    LabeledContent("Organization", value: account.organization)
                    LabeledContent("Clinician", value: account.clinician)
                    Button("Connect with this account") { connection.connect(model) }
                }
                if let problem = connection.problem {
                    StatusBanner(.critical, title: problem)
                }
                if let origin = connection.connectedTo {
                    Text("Connected to \(origin). Sync runs every few seconds while the app is open.")
                    Text(Copy.syncStatus(model.snapshot.sync.status))
                }
            }
            Section("Recording source") {
                ActionErrors(model: model, actions: [.source])
                Picker("Source", selection: Binding(
                    get: { model.recordingSource },
                    set: { source in Task { await model.useRecordingSource(source) } }
                )) {
                    ForEach(WorkspaceModel.RecordingSource.allCases) { Text($0.rawValue).tag($0) }
                }
                Text("Synthetic speech plays a scripted synthetic dictation through the real recorder, encoder and upload, then silence. It never uses the microphone. Change the source only while nothing is recording.")
                    .typeRole(.meta)
            }
        }
        .navigationTitle("Development connection")
    }
}
#endif
