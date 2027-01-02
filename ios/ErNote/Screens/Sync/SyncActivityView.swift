import ErNoteDesign
import ErNoteKit
import SwiftUI

/// What this phone still has to send or is waiting for, behind the board's sync pill (5.7.8).
/// Anything that needs the clinician comes first and links to where it is resolved.
struct SyncActivityView: View {
    @ObservedObject var model: WorkspaceModel
    /// Only while signing in would help and this build can.
    var signIn: (() -> Void)?
    let open: (Router.Route) -> Void

    var body: some View {
        let sync = SyncActivityPresentation(
            model.snapshot, availability: model.availability, capabilities: model.capabilities
        )
        ScreenScaffold(title: Copy.Sync.Activity.title, dock: sync.offersSync ? dock(sync) : nil) {
            ActionErrors(model: model, actions: [.sync])
            StatusBanner(sync.notice.kind, title: sync.notice.title, message: sync.notice.message,
                         primaryAction: signIn.map { .init(Copy.SignIn.action, action: $0) })
                .accessibilityIdentifier("syncNotice")
            if !sync.held.isEmpty {
                section(Copy.Sync.Activity.held) {
                    RowGroup(sync.held) { visit in
                        ChoiceRow(title: visit.title, detail: visit.detail, isGrouped: true) {
                            open(.heldChanges(visit.id))
                        }
                        .accessibilityIdentifier("heldVisit")
                    }
                }
            }
            if !sync.audioIssues.isEmpty {
                section(Copy.Sync.Activity.checkAudio) {
                    RowGroup(sync.audioIssues) { issue in
                        ChoiceRow(title: issue.title, detail: issue.detail, isGrouped: true) {
                            open(.encounter(issue.patientID, encounterID: issue.id))
                        }
                        .accessibilityIdentifier("audioIssue")
                    }
                }
            }
            section(Copy.Sync.Activity.changes) { list(sync.changes) }
            section(Copy.Sync.Activity.audio) { list(sync.audio) }
        }
        .onChange(of: sync.notice) { _, notice in
            AccessibilityNotification.Announcement(notice.title).post()
        }
    }

    private func dock(_ sync: SyncActivityPresentation) -> ActionDock {
        ActionDock(
            primary: DockAction(
                Copy.Sync.Activity.now, isEnabled: sync.syncBlock == nil, isWorking: model.working.contains(.sync)
            ) {
                Task { await model.synchronize() }
            },
            caption: sync.syncBlock, pinnedCaption: sync.syncBlock
        )
    }

    private func list(_ items: [KeyValueItem]) -> some View {
        Card(padding: 0) { KeyValueList(items).padding(.horizontal, Metrics.Space.lg) }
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
private func activityPreview(_ scenario: FixtureDeviceService.Scenario) -> some View {
    let model = WorkspaceModel(service: FixtureDeviceService(scenario: scenario, referenceDate: .now))
    return NavigationStack {
        SyncActivityView(model: model) { _ in }
            .safeAreaInset(edge: .top, spacing: 0) { LiveStrip(model: model) }
    }
    .designRoot()
}

#Preview("Up to date") { activityPreview(.fivePatients) }
#Preview("Needs attention") { activityPreview(.syncAttention) }
#Preview("Offline") { activityPreview(.offlineQueue) }
#Preview("Processing") { activityPreview(.processing) }
#Preview("Largest text") { activityPreview(.syncAttention).dynamicTypeSize(.accessibility5) }
#endif
