import SwiftUI
import ErNoteDesign
import ErNoteKit

@main
@MainActor
struct ErNoteApp: App {
    @StateObject private var model: WorkspaceModel
    /// Light or dark: follows the iPhone unless the clinician overrides it (decision UI-1).
    @AppStorage(AppearancePreference.storageKey) private var appearance = AppearancePreference.system.rawValue
    private let storageError: String?

    init() {
        let service: any DeviceService
        var recorder: ChunkRecorder?
        do {
            let url = try ProtectedStorage.databaseURL()
            // The microphone recorder (Step 4). Microphone permission is asked on the
            // first Record tap, not at launch.
            let phoneRecorder = ChunkRecorder(input: MicrophoneInput())
            service = RustDeviceService(
                databaseURL: url, accountScope: "synthetic-development", recorder: phoneRecorder
            )
            recorder = phoneRecorder
            storageError = nil
        } catch {
            service = UnavailableDeviceService()
            storageError = Copy.Failure.protectedStorage.message
        }
        _model = StateObject(wrappedValue: WorkspaceModel(service: service, recorder: recorder))
    }

    var body: some Scene {
        WindowGroup {
            root.designRoot(appearance: AppearancePreference(rawValue: appearance) ?? .system)
        }
    }

    @ViewBuilder
    private var root: some View {
        #if DEBUG
        // `-ErNoteDesignGallery <page>` opens the component gallery instead of the app.
        if let page = UserDefaults.standard.string(forKey: ComponentGallery.launchArgument) {
            ComponentGallery(initialPage: page)
        } else {
            shell
        }
        #else
        shell
        #endif
    }

    private var shell: some View {
        VStack(spacing: 0) {
            if let storageError {
                StatusBanner(.critical, title: storageError, placement: .pinned)
                    .accessibilityIdentifier("storageBootstrapError")
            }
            WorkspaceView(model: model)
        }
    }
}
