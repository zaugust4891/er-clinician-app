import SwiftUI
import ErNoteDesign
import ErNoteKit

@main
@MainActor
struct ErNoteApp: App {
    @StateObject private var model: WorkspaceModel
    @StateObject private var session: AccountSession
    @AppStorage(AppearancePreference.storageKey) private var appearance = AppearancePreference.system.rawValue

    init() {
        let model = Self.makeModel()
        _model = StateObject(wrappedValue: model)
        _session = StateObject(wrappedValue: Self.makeSession(model))
    }

    /// Cognito arrives in 5.9.2. Until then a Release build has no sign-in and opens without one.
    private static func makeSession(_ model: WorkspaceModel) -> AccountSession {
        #if DEBUG
        if let start = try? StubSignIn.start(in: ProcessInfo.processInfo.arguments) {
            if start == .expiring {
                Task {
                    try? await Task.sleep(for: StubSignIn.expiresAfter)
                    model.previewAccount(accepted: false)
                }
            }
            return AccountSession(provider: StubSignIn(start: start) { model.previewAccount(accepted: true) })
        }
        #endif
        return AccountSession()
    }

    private static func makeModel() -> WorkspaceModel {
        do {
            #if DEBUG
            let arguments = ProcessInfo.processInfo.arguments
            _ = try StubSignIn.start(in: arguments)
            if let index = arguments.firstIndex(of: "-ErNoteFixture") {
                guard let name = arguments.dropFirst(index + 1).first,
                      let scenario = FixtureDeviceService.Scenario(rawValue: name) else {
                    return WorkspaceModel(service: UnavailableDeviceService())
                }
                return WorkspaceModel(service: FixtureDeviceService(scenario: scenario, referenceDate: .now))
            }
            if arguments.contains("-ErNoteTestCore") {
                // Never open ClinicalData or ask for microphone access in a UI drill.
                // Each launch gets a new store unless a relaunch test names one to reopen.
                var store = UUID()
                if let index = arguments.firstIndex(of: "-ErNoteTestCoreStore") {
                    guard let name = arguments.dropFirst(index + 1).first, let named = UUID(uuidString: name) else {
                        return WorkspaceModel(service: UnavailableDeviceService())
                    }
                    store = named
                }
                let directory = FileManager.default.temporaryDirectory.appendingPathComponent(store.uuidString)
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                let recorder = ChunkRecorder(input: SyntheticAudioInput())
                return WorkspaceModel(service: RustDeviceService(
                    databaseURL: directory.appendingPathComponent("device.sqlite"),
                    accountScope: "synthetic-ui-test", recorder: recorder
                ))
            }
            #endif
            let url = try ProtectedStorage.databaseURL()
            let recorder = ChunkRecorder(input: MicrophoneInput())
            return WorkspaceModel(service: RustDeviceService(
                databaseURL: url, accountScope: "synthetic-development", recorder: recorder
            ), recorder: recorder)
        } catch {
            return WorkspaceModel(service: UnavailableDeviceService())
        }
    }

    var body: some Scene {
        WindowGroup {
            root.designRoot(appearance: AppearancePreference(rawValue: appearance) ?? .system)
        }
    }

    @ViewBuilder
    private var root: some View {
        #if DEBUG
        if model.availability == .syntheticPreview,
           ProcessInfo.processInfo.arguments.contains("-ErNoteAddPatientFailure") {
            WorkspaceView(model: model).sheet(isPresented: .constant(true)) {
                addPatientPreview(failure: Copy.Failure.storage.message)
            }
        } else if let page = UserDefaults.standard.string(forKey: ComponentGallery.launchArgument) {
            ComponentGallery(initialPage: page)
        } else {
            workspace
        }
        #else
        workspace
        #endif
    }

    /// A storage failure is shown first: no account can open a store that isn't there.
    @ViewBuilder
    private var workspace: some View {
        if session.blocksWorkspace, model.availability != .coreUnavailable {
            SignInScreen(session: session)
        } else {
            WorkspaceView(model: model, session: session)
        }
    }
}
