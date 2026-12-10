import SwiftUI
import ErNoteKit

@main
@MainActor
struct ErNoteApp: App {
    @StateObject private var model: WorkspaceModel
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
            storageError = "Protected storage could not be prepared. Persistent saving is unavailable."
        }
        _model = StateObject(wrappedValue: WorkspaceModel(service: service, recorder: recorder))
    }

    var body: some Scene {
        WindowGroup {
            VStack(spacing: 0) {
                if let storageError {
                    Text(storageError)
                        .foregroundStyle(.red)
                        .padding()
                        .accessibilityIdentifier("storageBootstrapError")
                }
                WorkspaceView(model: model)
            }
        }
    }
}
