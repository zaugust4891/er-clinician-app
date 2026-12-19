import SwiftUI
import ErNoteKit
import ErNoteDesign

/// Changes the active patient. Opening a chart never does; only these two actions do.
struct SwitchPatientSheet: View {
    enum Action { case selectOnly, record }

    struct Failure {
        let title: String
        let message: String
        /// The new patient is already active, so the sheet has nothing left to offer.
        let opens: UUID?

        static func notSwitched(_ reason: String) -> Failure {
            Failure(title: Copy.SwitchPatient.failed, message: reason, opens: nil)
        }

        /// - Parameter reason: The model's error, which already names any recording the
        ///   selection stopped. The chart shows the same words after the alert.
        static func notRecording(_ choice: SwitchPresentation.Choice, _ reason: String) -> Failure {
            Failure(title: Copy.SwitchPatient.notRecording(choice.label), message: reason, opens: choice.id)
        }
    }

    @ObservedObject var model: WorkspaceModel
    /// Opens a chart, or with `true` that chart with the patient's consent sheet over it.
    let showPatient: (UUID, Bool) -> Void
    /// A recording that started here: on to its record screen.
    let showRecorder: (UUID) -> Void
    let addPatient: () -> Void

    @State private var order: SwitchPresentation.Order
    @State private var chosen: UUID?
    @State private var submitting: Action?
    /// What the clinician acted on. The snapshot changes while the command runs, and a list
    /// that loses the chosen row under a closing sheet looks like a failed tap.
    @State private var settled: SwitchPresentation?
    @State private var failure: Failure?
    @State private var showingFailure = false

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize

    /// - Parameters:
    ///   - viewing: The patient whose chart is open. They start chosen.
    ///   - submitting: For previews, as is `failure`.
    init(
        model: WorkspaceModel, viewing: UUID?, submitting: Action? = nil, failure: Failure? = nil,
        showPatient: @escaping (UUID, Bool) -> Void,
        showRecorder: @escaping (UUID) -> Void = { _ in },
        addPatient: @escaping () -> Void
    ) {
        self.model = model
        self.showPatient = showPatient
        self.showRecorder = showRecorder
        self.addPatient = addPatient
        _order = State(initialValue: .init(model.snapshot, viewing: viewing))
        _chosen = State(initialValue: viewing)
        _submitting = State(initialValue: submitting)
        _failure = State(initialValue: failure)
        _showingFailure = State(initialValue: failure != nil)
    }

    private var presentation: SwitchPresentation {
        settled ?? SwitchPresentation(model.snapshot, capabilities: model.capabilities, order: order)
    }

    var body: some View {
        let sheet = presentation
        SheetScaffold(
            title: Copy.SwitchPatient.title,
            subtitle: subtitle(sheet),
            detents: detents(sheet),
            dock: dock(sheet), onCancel: { dismiss() },
            banner: { LiveStrip(model: model) }
        ) {
            notice(sheet)
            if let only = sheet.onlyPatient {
                EmptyState(title: Copy.SwitchPatient.emptyTitle, message: Copy.SwitchPatient.emptyMessage(only))
            }
            ForEach(sheet.sections) { section in
                VStack(alignment: .leading, spacing: Metrics.Space.sm) {
                    if let title = section.title {
                        Text(title)
                            .typeRole(.sectionHeader)
                            .foregroundStyle(Palette.Ink.secondary)
                            .accessibilityAddTraits(.isHeader)
                    }
                    ForEach(section.rows) { row in choiceRow(row) }
                }
            }
        }
        .onAppear {
            // At these sizes the first row starts below the screen while Switch and record stays
            // pinned. Nobody is chosen until the clinician has reached their row.
            if typeSize.isAccessibilitySize { chosen = nil }
        }
        .disabled(submitting != nil || showingFailure)
        .interactiveDismissDisabled(submitting != nil)
        .alert(failure?.title ?? "", isPresented: $showingFailure) {
            // Use the system's localized OK action.
        } message: {
            Text(failure?.message ?? "")
        }
        .tint(showingFailure ? Palette.Ink.primary : Palette.Accent.fill)
        .onChange(of: showingFailure) {
            if !showingFailure, let id = failure?.opens { showPatient(id, false) }
        }
        .onChange(of: chosen) {
            if let caption = presentation.choice(chosen)?.caption {
                AccessibilityNotification.Announcement(caption).post()
            }
        }
    }

    private func subtitle(_ sheet: SwitchPresentation) -> String? {
        guard sheet.onlyPatient == nil, case let .idle(active) = sheet.notice else { return nil }
        return Copy.SwitchPatient.idle(active: active)
    }

    private func detents(_ sheet: SwitchPresentation) -> Set<PresentationDetent> {
        if typeSize.isAccessibilitySize { return [.large] }
        if sheet.onlyPatient != nil { return [.medium, .large] }
        // The list is the job. A roster gets the full height so the recent patients all show.
        return sheet.sections.flatMap(\.rows).count > 2 ? [.large] : [.fraction(0.75), .large]
    }

    @ViewBuilder
    private func notice(_ sheet: SwitchPresentation) -> some View {
        switch sheet.notice {
        case .idle:
            EmptyView()
        case .stops(let live):
            if sheet.onlyPatient == nil {
                StatusBanner(.caution, title: Copy.SwitchPatient.stopsTitle(live), message: Copy.SwitchPatient.stopsMessage)
                    .accessibilityIdentifier("switchNotice")
            }
        case let .interrupted(id, label):
            StatusBanner(
                .caution, title: Copy.SwitchPatient.interruptedTitle(label),
                message: Copy.SwitchPatient.interruptedMessage,
                primaryAction: .init(Copy.SwitchPatient.open(label)) { showPatient(id, false) }
            )
            .accessibilityIdentifier("switchNotice")
        }
    }

    private func choiceRow(_ row: RosterRow) -> some View {
        let isChosen = row.id == chosen
        return Button {
            chosen = row.id
        } label: {
            RosterRowView(row: row, variant: .switcher, chosen: isChosen)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
        .accessibilityIdentifier("switchRow")
    }

    private func dock(_ sheet: SwitchPresentation) -> ActionDock {
        if sheet.onlyPatient != nil {
            return ActionDock(primary: DockAction(Copy.AddPatient.title, symbol: .add, action: addPatient))
        }
        let choice = sheet.choice(chosen)
        let primary: Action = sheet.recordingInBuild ? .record : .selectOnly
        return ActionDock(
            primary: dockAction(primary, choice, primary: primary),
            secondary: dockAction(primary == .record ? .selectOnly : .record, choice, primary: primary),
            caption: choice?.caption ?? Copy.SwitchPatient.choose,
            stacked: true,
            pinnedCaption: choice?.pinnedCaption ?? Copy.SwitchPatient.choose
        )
    }

    private func dockAction(_ action: Action, _ choice: SwitchPresentation.Choice?, primary: Action) -> DockAction {
        let enabled = action == .record ? (choice.map { $0.recording != .blocked } ?? false) : choice?.canSelect == true
        return DockAction(
            action == .record ? Copy.SwitchPatient.record : Copy.SwitchPatient.selectOnly,
            kind: action == primary ? .primary : .secondary,
            isEnabled: enabled,
            isWorking: submitting == action
        ) {
            guard enabled, submitting == nil, let choice else { return }
            submit(action, choice)
        }
    }

    private func submit(_ action: Action, _ choice: SwitchPresentation.Choice) {
        // The recording the banner named. A different one by the time of the tap is refused.
        let live = RecorderPresentation.current(model.snapshot)?.id
        settled = presentation
        submitting = action
        Task {
            let result = await model.switchPatient(to: choice.id, recording: action == .record, switchingFrom: live)
            let reason = model.errors[action == .record ? .recording(choice.id) : .select(choice.id)]
                ?? Copy.Failure.generic.message
            switch result {
            case .needsConsent:
                showPatient(choice.id, true)
            case .switched:
                let done = action == .record
                    ? Copy.SwitchPatient.recording(choice.label) : Copy.SwitchPatient.selected(choice.label)
                AccessibilityNotification.Announcement(done).post()
                if action == .record { showRecorder(choice.id) } else { showPatient(choice.id, false) }
            case .notSwitched:
                settled = nil
                submitting = nil
                fail(.notSwitched(reason))
            case .notRecording:
                submitting = nil
                fail(.notRecording(choice, reason))
            }
        }
    }

    private func fail(_ value: Failure) {
        failure = value
        showingFailure = true
    }
}

#if DEBUG
/// - Parameter choosing: The roster position of the patient whose chart is open.
@MainActor
private func switchPreview(
    _ scenario: FixtureDeviceService.Scenario = .fivePatients, choosing index: Int? = nil,
    capabilities: DeviceCapabilities? = nil, submitting: SwitchPatientSheet.Action? = nil,
    failure: ((SwitchPresentation.Choice) -> SwitchPatientSheet.Failure)? = nil,
    prepare: (FixtureDeviceService) -> Void = { _ in }
) -> some View {
    let fixture = FixtureDeviceService(scenario: scenario, capabilities: capabilities, referenceDate: .now)
    prepare(fixture)
    let id = index.map { fixture.snapshot.patients[$0].id }
    let choice = SwitchPresentation(
        fixture.snapshot, capabilities: fixture.capabilities, order: .init(fixture.snapshot)
    ).choice(id)
    return SwitchPatientSheet(
        model: WorkspaceModel(service: fixture), viewing: id,
        submitting: submitting, failure: choice.flatMap { failure?($0) },
        showPatient: { _, _ in }, addPatient: {}
    )
    .designRoot()
}

#Preview("Recording, nobody chosen") { switchPreview() }
#Preview("Recording, RM 4 chosen") { switchPreview(choosing: 1) }
#Preview("Consent needed") {
    switchPreview(choosing: 1) { try? $0.setConsent(.unknown, for: $0.snapshot.patients[1].id) }
}
#Preview("Note locked") { switchPreview(choosing: 4) }
#Preview("Nothing recording") { switchPreview(.processing, choosing: 1) }
#Preview("Offline") { switchPreview(.offlineQueue, choosing: 1) }
#Preview("Switching") { switchPreview(choosing: 1, submitting: .record) }
#Preview("Not switched") {
    switchPreview(choosing: 1, failure: { _ in .notSwitched(Copy.Failure.storage.message) })
}
#Preview("Switched, not recording") {
    switchPreview(choosing: 1, failure: {
        .notRecording($0, Copy.SwitchPatient.stopped("RM 7") + " " + Copy.Failure.storageLow.message)
    })
}
#Preview("Interrupted") { switchPreview(.interrupted, choosing: 1) }
#Preview("Still stopping") { switchPreview(.stopping, choosing: 1) }
#Preview("No recorder") { switchPreview(choosing: 1, capabilities: DeviceCapabilities()) }
#Preview("Only one patient") {
    switchPreview(.emptyShift) { fixture in
        try? fixture.selectPatient(fixture.createPatient(displayLabel: "RM 4", chiefComplaint: "Chest pressure"))
    }
}
#Preview("Largest text") { switchPreview(choosing: 1).dynamicTypeSize(.accessibility5) }
#Preview("Still stopping, largest text") {
    switchPreview(.stopping, choosing: 1).dynamicTypeSize(.accessibility5)
}
#endif
