import ErNoteDesign
import ErNoteKit
import SwiftUI

/// Account, sync, templates and prompts, and about, behind the board's gear (5.8.1).
struct SettingsView: View {
    @ObservedObject var model: WorkspaceModel
    let router: Router
    var session = AccountSession.State.unavailable

    private struct Link: Identifiable {
        /// Also the row's accessibility identifier.
        let id: String
        let title: String
        var detail: String?
        var symbol: Symbol?
        let open: () -> Void
    }

    private var mode: String? {
        #if DEBUG
        "Debug · " + model.modeLabel
        #else
        nil
        #endif
    }

    var body: some View {
        let settings = SettingsPresentation(
            model.snapshot, availability: model.availability, capabilities: model.capabilities,
            session: session, version: SettingsPresentation.version(Bundle.main.infoDictionary), mode: mode
        )
        ScreenScaffold(title: Copy.Settings.title) {
            section(Copy.Settings.account) {
                Card {
                    VStack(alignment: .leading, spacing: Metrics.Space.xs) {
                        Text(settings.account.title).typeRole(.headline)
                        Text(settings.account.message).typeRole(.meta).foregroundStyle(Palette.Ink.secondary)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("settingsAccount")
                }
                if settings.account.needsSignIn {
                    ActionButton(Copy.SignIn.action, kind: .secondary) { router.sheet = .signIn }
                }
            }
            links([
                Link(id: "settingsSync", title: Copy.Sync.Activity.title, detail: settings.syncDetail,
                     symbol: settings.syncSymbol) { router.path.append(.sync) },
                Link(id: "settingsDefinitions", title: Copy.Settings.definitions, detail: settings.definitionsDetail,
                     symbol: .definitions) { router.path.append(.preferences) }
            ])
            section(Copy.Settings.about) {
                Card(padding: 0) { KeyValueList(settings.about).padding(.horizontal, Metrics.Space.lg) }
            }
            #if DEBUG
            section("Development") { links(developmentLinks(settings)) }
            #endif
        }
    }

    #if DEBUG
    private func developmentLinks(_ settings: SettingsPresentation) -> [Link] {
        let connection = Link(id: "settingsConnection", title: "Development connection") {
            router.path.append(.connection)
        }
        return (settings.canConfigureConnection ? [connection] : []) + [
            Link(id: "settingsGallery", title: "Component gallery") { router.cover = .gallery },
            Link(id: "settingsDiagnostics", title: "Diagnostics") { router.path.append(.diagnostics) }
        ]
    }
    #endif

    private func links(_ items: [Link]) -> some View {
        RowGroup(items) { item in
            ChoiceRow(title: item.title, detail: item.detail, symbol: item.symbol, isGrouped: true, action: item.open)
                .accessibilityIdentifier(item.id)
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: Metrics.Space.sm) {
            Text(title).typeRole(.headline).accessibilityAddTraits(.isHeader)
            content()
        }
    }
}

#if DEBUG
@MainActor
private func settingsPreview(_ scenario: FixtureDeviceService.Scenario) -> some View {
    settingsPreview(FixtureDeviceService(scenario: scenario, referenceDate: .now))
}

@MainActor
private func settingsPreview(_ service: any DeviceService) -> some View {
    let model = WorkspaceModel(service: service)
    return NavigationStack {
        SettingsView(model: model, router: Router())
            .safeAreaInset(edge: .top, spacing: 0) { LiveStrip(model: model) }
    }
    .designRoot()
}

#Preview("Not signed in") { settingsPreview(UnavailableDeviceService()) }
#Preview("Up to date") { settingsPreview(.emptyShift) }
#Preview("Recording") { settingsPreview(.fivePatients) }
#Preview("Offline") { settingsPreview(.offlineQueue) }
#Preview("Sign-in needed") { settingsPreview(.signInNeeded) }
#Preview("Held changes") { settingsPreview(.syncAttention) }
#Preview("Largest text") { settingsPreview(.emptyShift).dynamicTypeSize(.accessibility5) }
#endif
