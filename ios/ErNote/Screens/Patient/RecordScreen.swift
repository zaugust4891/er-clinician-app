import SwiftUI
import ErNoteDesign
import ErNoteKit

/// A visit's live recording or the saved details of one encounter, above its chart.
@MainActor
struct RecordScreen: View {
    @ObservedObject var model: WorkspaceModel
    let patientID: UUID
    /// A chart row opens a fixed encounter. The recorder route follows the latest one.
    var encounterID: String?
    let openConsent: () -> Void
    let switchPatient: () -> Void
    var showRecorder: () -> Void = {}

    var body: some View {
        if let patient = model.snapshot.patients.first(where: { $0.id == patientID }) {
            let screen = RecordPresentation(patient, in: model.snapshot, capabilities: model.capabilities)
            let latest = patient.encounters.last
            let target = if let encounterID { patient.encounters.first { $0.id == encounterID } } else { latest }
            let isCurrent = target?.id == latest?.id
            let active = isCurrent && [.recording, .pendingStop].contains(patient.recorder)
            if encounterID != nil && target == nil {
                ScreenScaffold(title: Copy.Encounter.detailUnavailable) {
                    EmptyState(title: Copy.Encounter.detailUnavailable, message: Copy.Encounter.detailUnavailableMessage)
                }
            } else {
                let detail = active ? nil : target.map { EncounterDetailPresentation($0, in: patient) }
                let ownRecorderBusy = [.recording, .pendingStop, .interrupted].contains(patient.recorder)
                ScreenScaffold(
                    title: detail.map { Copy.Overview.encounter($0.encounter.number) } ?? "",
                    dock: isCurrent || !ownRecorderBusy ? dock(screen) : nil
                ) {
                    if let detail {
                        EncounterDetailContent(detail: detail, label: screen.label, complaint: screen.complaint)
                    } else {
                        RecorderView(
                            label: screen.label, complaint: screen.complaint, mode: screen.mode,
                            encounter: screen.encounter, status: screen.status,
                            inputLevel: model.levelReader(for: patient)
                        )
                    }
                    ActionErrors(model: model, actions: [.recording(patientID), .recover(patientID), .mode(patientID)])
                }
                .onChange(of: screen.status) { _, _ in
                    if isCurrent { AccessibilityNotification.Announcement(screen.announcement).post() }
                }
            }
        } else {
            ScreenScaffold(title: Copy.Workspace.patientUnavailable) {
                EmptyState(title: Copy.Workspace.patientUnavailable, message: Copy.Workspace.patientUnavailableMessage)
            }
        }
    }

    private func dock(_ screen: RecordPresentation) -> ActionDock {
        let dock = screen.dock
        return ActionDock(
            primary: action(dock.primary, kind: [.record, .pause].contains(dock.primary.action) ? .live : .primary),
            secondary: dock.secondary.map { action($0, kind: .secondary) },
            caption: dock.caption,
            primarySize: [.record, .pause].contains(dock.primary.action) ? .hero : .regular,
            pinnedCaption: dock.pinnedCaption
        )
    }

    private func action(_ item: WorkspaceActions.Item, kind: ActionButton.Kind) -> DockAction {
        DockAction(
            item.title, symbol: symbol(item.action), kind: kind,
            isEnabled: item.isEnabled, isWorking: isWorking(item.action)
        ) {
            perform(item.action)
        }
    }

    private func symbol(_ action: WorkspaceActions.Action) -> Symbol? {
        switch action {
        case .record: .record
        case .pause: .pause
        case .useSoloDictation: .soloDictation
        default: nil
        }
    }

    private func isWorking(_ action: WorkspaceActions.Action) -> Bool {
        switch action {
        case .record, .pause: model.working.contains(.recording(patientID))
        case .recover: model.working.contains(.recover(patientID))
        case .useSoloDictation: model.working.contains(.mode(patientID))
        default: false
        }
    }

    private func perform(_ action: WorkspaceActions.Action) {
        switch action {
        case .record:
            // Stops only the recording the caption named. A delayed tap rechecks it.
            let live = RecorderPresentation.current(model.snapshot).flatMap { $0.id == patientID ? nil : $0.id }
            Task {
                switch await model.startRecording(for: patientID, switchingFrom: live) {
                case .needsConsent: openConsent()
                case .switched: showRecorder()
                case .notSwitched, .notRecording: break
                }
            }
        case .pause: Task { await model.pauseRecording(for: patientID) }
        case .recover: Task { await model.recoverRecording(for: patientID) }
        case .useSoloDictation: Task { await model.setCaptureMode(.soloDictation, for: patientID) }
        case .switchPatient: switchPatient()
        // The record screen offers only recording actions (`RecordPresentation`).
        case .addData, .generateMDM, .reviewDraft, .sign, .copyNote, .share, .runPrompt: break
        }
    }
}

/// iOS refuses this app the microphone (mockup 4c). It is about the phone, so it names the
/// setting and what still works, and never reads like a patient declining.
struct MicrophoneNotice: View {
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.Space.md) {
            StatusBanner(.critical, title: Copy.Microphone.title, message: Copy.Microphone.message)
            // The way out, full width under the problem, as the main action of 4c.
            ActionButton(Copy.Microphone.openSettings, kind: .secondary) {
                if let settings = URL(string: UIApplication.openSettingsURLString) { openURL(settings) }
            }
            Text(Copy.Microphone.stillWorks)
                .typeRole(.sectionHeader)
                .foregroundStyle(Palette.Ink.secondary)
                .accessibilityAddTraits(.isHeader)
            FactList([
                Fact(Copy.Microphone.works, symbol: .success, tone: .ok, text: Copy.Microphone.chart),
                Fact(Copy.Microphone.works, symbol: .success, tone: .ok, text: Copy.Microphone.note),
                Fact(Copy.Microphone.off, symbol: .noAudio, tone: .caution, text: Copy.Microphone.recording)
            ])
        }
        .accessibilityIdentifier("microphoneNotice")
    }
}

#if DEBUG
@MainActor
private func recordPreview(
    _ scenario: FixtureDeviceService.Scenario = .fivePatients, at index: Int,
    prepare: (FixtureDeviceService) -> Void = { _ in }
) -> some View {
    let fixture = FixtureDeviceService(scenario: scenario, referenceDate: .now)
    prepare(fixture)
    let model = WorkspaceModel(service: fixture)
    return NavigationStack {
        RecordScreen(model: model, patientID: model.snapshot.patients[index].id, openConsent: {}, switchPatient: {})
    }
    .designRoot()
}

#Preview("Recording") { recordPreview(at: 0) }
#Preview("Paused by a switch") {
    recordPreview(at: 0) { try? $0.selectPatient($0.snapshot.patients[1].id) }
}
#Preview("Stopping") { recordPreview(.stopping, at: 0) }
#Preview("Interrupted") { recordPreview(.interrupted, at: 0) }
#Preview("Another patient recording") { recordPreview(at: 1) }
#Preview("Largest text") {
    recordPreview(at: 0).dynamicTypeSize(.accessibility5)
}
#endif
