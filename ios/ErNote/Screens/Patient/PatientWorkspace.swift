import SwiftUI
import ErNoteDesign
import ErNoteKit

/// One patient's chart: who they are, three tabs, and the one right action in the dock.
@MainActor
struct PatientWorkspace: View {
    enum Anchor { case top, notices, draft, changes, documents }

    @ObservedObject var model: WorkspaceModel
    let patient: PatientView
    let row: RosterRow
    @Binding var tab: WorkspaceTab
    /// True when a prompt was just run here. The chart moves to its documents and clears it.
    @Binding var showingDocuments: Bool
    /// This visit's consent and mode, in a sheet over the chart.
    let openConsent: () -> Void
    let addData: () -> Void
    let setDisposition: () -> Void
    let reviewNote: () -> Void
    let signNote: () -> Void
    /// The signed note's exact text, with Copy and Share.
    let exportNote: () -> Void
    /// Choose a saved prompt to run on the signed note.
    let runPrompt: () -> Void
    /// Read, review, copy or share one separate document.
    let openDocument: (UUID) -> Void
    let compareMDM: (UUID) -> Void
    let editContext: (ContextItem) -> Void
    let switchPatient: () -> Void
    /// This visit's held changes, on their own screen.
    let reviewHeld: () -> Void
    /// A recording that started here: on to its record screen.
    let showRecorder: () -> Void
    /// Where the dock is taking the clinician, until the tab that holds it is on screen.
    @State private var destination: Anchor?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let mismatch = RecordingMismatch(patient, in: model.snapshot, capabilities: model.capabilities)
        let recordingActions: [WorkspaceModel.Action] = [
            .recording(patient.id), .mode(patient.id), .consent(patient.id), .recover(patient.id)
        ] + (mismatch.map { [.recording($0.recordingID)] } ?? [])
        ScrollViewReader { scroll in
            TabbedScaffold(
                title: row.label, tabs: WorkspaceTab.items(patient), selection: $tab,
                tabCaption: tab == .chart ? Copy.Chart.source : nil,
                dock: dock(scroll)
            ) {
                PatientHeader(row: row).id(Anchor.top)
            } content: {
                notices(mismatch, actions: recordingActions + [.mdm(patient.id), .preview(patient.id)])
                switch tab {
                case .overview:
                    OverviewTab(model: model, patient: patient, openConsent: openConsent)
                case .chart:
                    // Consent, recording and review can take both places in the dock.
                    let actions = WorkspaceActions(patient, in: model.snapshot, capabilities: model.capabilities)
                    if let add = actions.others.dropFirst().first(where: { $0.action == .addData }) {
                        ActionButton(add.title, symbol: .add, kind: .secondary, action: addData)
                            .disabled(!add.isEnabled)
                    }
                    ChartDataTab(patient: patient, editContext: editContext)
                case .note:
                    NoteTab(
                        model: model, patient: patient, setDisposition: setDisposition,
                        compareMDM: compareMDM, reviewNote: reviewNote, runPrompt: runPrompt,
                        openDocument: openDocument
                    )
                }
            }
            .onChange(of: tab) {
                if let destination { scroll.scrollTo(destination, anchor: noticeAnchor) }
                destination = nil
            }
            .onChange(of: showingDocuments) {
                guard showingDocuments else { return }
                showingDocuments = false
                open(.note, at: .documents, scroll)
            }
            .onChange(of: mismatch, initial: true) { previous, current in
                if let current {
                    AccessibilityNotification.Announcement(current.announcement).post()
                } else if let previous {
                    let status = patient.recorder == .recording
                        ? Copy.SwitchPatient.recording(row.label) : Copy.SwitchPatient.stopped(previous.recordingLabel)
                    AccessibilityNotification.Announcement(status).post()
                }
            }
            .onChange(of: (recordingActions + [.mdm(patient.id)]).compactMap { model.errors[$0] }) { _, errors in
                // The dock is at the bottom and its failure is at the top. Back to the top of the
                // chart, so a tall notice (the microphone's) starts below the tabs, not under them.
                if !errors.isEmpty { scroll.scrollTo(Anchor.top, anchor: .top) }
            }
        }
    }

    /// Below the pinned tabs. At accessibility sizes nothing is pinned there.
    private var noticeAnchor: UnitPoint { typeSize.isAccessibilitySize ? .top : .center }

    @ViewBuilder
    private func notices(_ mismatch: RecordingMismatch?, actions shown: [WorkspaceModel.Action]) -> some View {
        let held = model.snapshot.conflicts.filter { $0.patientID == patient.id }.count
        if mismatch != nil || held > 0 || shown.contains(where: { model.errors[$0] != nil }) {
            VStack(spacing: Metrics.Space.sm) {
                ActionErrors(model: model, actions: shown)
                if let mismatch { warning(mismatch) }
                if held > 0 {
                    StatusBanner(
                        .caution, title: Copy.Sync.conflicts(UInt64(held)), message: Copy.Held.chartMessage,
                        primaryAction: .init(Copy.Sync.review, action: reviewHeld)
                    )
                    .accessibilityIdentifier("heldChanges")
                }
            }
            .id(Anchor.notices)
        }
    }

    private func warning(_ mismatch: RecordingMismatch) -> some View {
        let live = mismatch.recordingID
        let pausing = model.working.contains(.recording(live))
        let switching = model.working.contains(.recording(patient.id))
        return StatusBanner(
            .caution, title: mismatch.title,
            message: [mismatch.message, mismatch.switchDisabledReason].compactMap { $0 }.joined(separator: " "),
            primaryAction: .init(mismatch.pauseTitle, isEnabled: !switching, isWorking: pausing) {
                Task { await model.pauseRecording(for: live) }
            },
            secondaryAction: .init(
                mismatch.switchTitle, isEnabled: !pausing && mismatch.switchDisabledReason == nil,
                isWorking: switching
            ) {
                Task { await record(switchingFrom: live) }
            }
        )
        .accessibilityIdentifier("recordingMismatch")
    }

    // MARK: Dock

    private func dock(_ scroll: ScrollViewProxy) -> ActionDock {
        let dock = WorkspaceDock(patient, in: model.snapshot, capabilities: model.capabilities)
        let microphone = [.record, .pause].contains(dock.primary.action)
        return ActionDock(
            primary: action(dock.primary, kind: microphone ? .live : .primary, scroll),
            secondary: dock.secondary.map { action($0, kind: .secondary, scroll) },
            caption: dock.caption,
            primarySize: microphone ? .hero : .regular,
            pinnedCaption: dock.pinnedCaption
        )
    }

    private func action(
        _ item: WorkspaceActions.Item, kind: ActionButton.Kind, _ scroll: ScrollViewProxy
    ) -> DockAction {
        // From the other tabs, land on the draft first so changes can be compared.
        if item.action == .reviewDraft && tab == .note {
            return DockAction(Copy.Note.review, action: reviewNote)
        }
        return DockAction(
            item.action == .recover ? Copy.Encounter.viewInterrupted : item.title,
            symbol: symbol(item.action), kind: kind,
            isEnabled: item.isEnabled, isWorking: isWorking(item.action)
        ) {
            perform(item.action, scroll)
        }
    }

    private func symbol(_ action: WorkspaceActions.Action) -> Symbol? {
        switch action {
        case .record: .record
        case .pause: .pause
        case .useSoloDictation: .soloDictation
        case .addData: .add
        default: nil
        }
    }

    private func isWorking(_ action: WorkspaceActions.Action) -> Bool {
        switch action {
        case .record, .pause: model.working.contains(.recording(patient.id))
        case .recover: model.working.contains(.recover(patient.id))
        case .useSoloDictation: model.working.contains(.mode(patient.id))
        case .generateMDM: model.working.contains(.mdm(patient.id))
        default: false
        }
    }

    private func perform(_ action: WorkspaceActions.Action, _ scroll: ScrollViewProxy) {
        switch action {
        case .record:
            let live = RecorderPresentation.current(model.snapshot)?.id
            Task { await record(switchingFrom: live) }
        case .pause: Task { await model.pauseRecording(for: patient.id) }
        case .recover: showRecorder()
        case .useSoloDictation: Task { await model.setCaptureMode(.soloDictation, for: patient.id) }
        case .switchPatient: switchPatient()
        case .addData: addData()
        case .reviewDraft:
            let offer = NotePresentation.Comparison(patient, capabilities: model.capabilities)
            open(.note, at: offer == nil ? .draft : .changes, scroll)
        case .generateMDM:
            // On to the MDM card, which shows the request from here on. Leaving does not cancel
            // it. A refusal stays here, at the top, with its reason.
            Task {
                await model.requestMDM(for: patient.id)
                if model.errors[.mdm(patient.id)] == nil { open(.note, at: .draft, scroll) }
            }
        case .sign: signNote()
        // Both show the text first. The sheet's dock copies or shares it.
        case .copyNote, .share: exportNote()
        case .runPrompt: runPrompt()
        }
    }

    /// Runs the pre-record check. A start opens the record screen; a missing consent opens
    /// this visit's consent sheet; any other refusal stays on the chart with its reason.
    private func record(switchingFrom live: UUID?) async {
        switch await model.startRecording(for: patient.id, switchingFrom: live) {
        case .switched: showRecorder()
        case .needsConsent: openConsent()
        case .notSwitched, .notRecording: break
        }
    }

    private func open(_ next: WorkspaceTab, at anchor: Anchor, _ scroll: ScrollViewProxy) {
        if tab == next {
            // Already there, perhaps scrolled away from it.
            scroll.scrollTo(anchor, anchor: noticeAnchor)
        } else {
            destination = anchor
            tab = next
        }
    }
}

/// Who this chart belongs to, with the visit's running clock. The record screen uses it too.
struct PatientHeader: View {
    let row: RosterRow

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { tick in
            PatientBanner(
                room: row.label, complaint: row.complaint, phase: row.phase,
                consent: row.consent, elapsed: row.elapsed(at: tick.date)
            )
        }
        .accessibilityIdentifier("patientBanner")
    }
}
