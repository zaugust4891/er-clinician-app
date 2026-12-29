#if DEBUG
import ErNoteDesign
import ErNoteKit
import SwiftUI

/// Debug builds only (5.8.1): the identifiers, codes and counts that clinician screens leave out
/// (UI-7). Never a patient label, complaint, transcript, prompt or token.
struct DiagnosticsPresentation {
    struct Section: Identifiable {
        let title: String
        let items: [KeyValueItem]
        var id: String { title }
    }

    let sections: [Section]

    /// - Parameter interface: The Rust bridge's interface version. Nil until it is read.
    init(
        _ snapshot: DeviceSnapshot, capabilities: DeviceCapabilities, mode: String, interface: UInt32?,
        server: String? = nil, account: DevelopmentConnection.Account? = nil
    ) {
        func count(_ key: String, _ value: some BinaryInteger) -> KeyValueItem {
            KeyValueItem(key, value.formatted(), isMeasured: true)
        }
        func flag(_ key: String, _ value: Bool) -> KeyValueItem { KeyValueItem(key, value ? "On" : "Off") }
        func short(_ id: String?) -> String { id.map { String($0.prefix(8)) } ?? "None" }

        sections = [
            Section(title: "App", items: [
                KeyValueItem("Mode", mode),
                KeyValueItem("Device interface", interface.map(String.init) ?? "Not read", isMeasured: interface != nil)
            ]),
            Section(title: "Store", items: [
                KeyValueItem("Shift", short(snapshot.shiftID?.uuidString), isMeasured: snapshot.shiftID != nil),
                count("Snapshot revision", snapshot.revision),
                count("Patients", snapshot.patients.count),
                count("Encounters", snapshot.patients.reduce(0) { $0 + $1.encounters.count }),
                count("Templates and prompts", snapshot.preferences.count)
            ]),
            Section(title: "Sync", items: [
                KeyValueItem("Server", server ?? "None"),
                KeyValueItem("Organization", short(account?.organization), isMeasured: account != nil),
                KeyValueItem("Clinician", short(account?.clinician), isMeasured: account != nil),
                KeyValueItem("Status code", snapshot.sync.status),
                count("Queued", snapshot.sync.queued),
                count("Awaiting confirmation", snapshot.sync.awaitingConfirmation),
                count("Held", snapshot.sync.conflicts)
            ]),
            Section(title: "Audio chunks", items: [
                count("Awaiting upload", snapshot.audio.awaitingUpload),
                count("Awaiting transcript", snapshot.audio.awaitingTranscript),
                count("Processed", snapshot.audio.processed),
                count("Need attention", snapshot.audio.needsAttention)
            ]),
            Section(title: "Capabilities", items: [
                flag("Recording", capabilities.recording),
                flag("Sync", capabilities.sync),
                flag("MDM request", capabilities.mdmRequest),
                flag("MDM refresh", capabilities.mdmRefresh),
                flag("Derived documents", capabilities.derivedDocuments),
                flag("Section editing", capabilities.sectionEditing),
                flag("Reassignment", capabilities.reassignment)
            ])
        ]
    }
}

struct DiagnosticsView: View {
    @ObservedObject var model: WorkspaceModel
    @ObservedObject var connection: DevelopmentConnection
    @State private var interface: UInt32?

    var body: some View {
        let diagnostics = DiagnosticsPresentation(
            model.snapshot, capabilities: model.capabilities, mode: model.modeLabel, interface: interface,
            server: connection.connectedTo, account: connection.connectedAccount
        )
        ScreenScaffold(title: "Diagnostics") {
            ForEach(diagnostics.sections) { section in
                VStack(alignment: .leading, spacing: Metrics.Space.sm) {
                    Text(section.title).typeRole(.headline).accessibilityAddTraits(.isHeader)
                    Card(padding: 0) { KeyValueList(section.items).padding(.horizontal, Metrics.Space.lg) }
                }
            }
        }
        .task {
            // Bridge calls stay off the main actor.
            interface = await Task.detached { try? deviceInterfaceVersion() }.value
        }
    }
}

#Preview("Diagnostics") {
    NavigationStack {
        DiagnosticsView(
            model: WorkspaceModel(service: FixtureDeviceService(scenario: .syncAttention, referenceDate: .now)),
            connection: DevelopmentConnection()
        )
    }
    .designRoot()
}
#endif
