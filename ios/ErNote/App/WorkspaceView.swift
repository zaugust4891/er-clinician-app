import SwiftUI
import ErNoteDesign
import ErNoteKit

struct WorkspaceView: View {
    @ObservedObject var model: WorkspaceModel
    @ObservedObject var session: AccountSession
    @StateObject private var router: Router
    #if DEBUG
    @StateObject private var connection = DevelopmentConnection()
    #endif

    init(model: WorkspaceModel, session: AccountSession? = nil) {
        self.model = model
        self.session = session ?? AccountSession()
        #if DEBUG
        if model.availability == .syntheticPreview, model.snapshot.shiftID != nil,
           ProcessInfo.processInfo.arguments.contains("-ErNoteOpenCloseout") {
            _router = StateObject(wrappedValue: Router(path: [.closeout]))
            return
        }
        #endif
        _router = StateObject(wrappedValue: Router())
    }

    var body: some View {
        NavigationStack(path: $router.path) {
            Group {
                if model.availability == .coreUnavailable {
                    StatusBanner(.critical, title: Copy.Failure.protectedStorage.message)
                        .padding(Metrics.gutter)
                        .accessibilityIdentifier("storageBootstrapError")
                } else if model.loaded {
                    BoardView(model: model, router: router, needsSignIn: session.state.needsSignIn)
                } else if let error = model.errors[.load] {
                    StatusBanner(.critical, title: error, primaryAction: .init(Copy.Common.tryAgain) {
                        Task { await model.load() }
                    }).padding(Metrics.gutter)
                } else {
                    ProgressView("Opening shift")
                }
            }
            .navigationDestination(for: Router.Route.self) { route in
                destination(route).safeAreaInset(edge: .top, spacing: 0) {
                    // The record screen's hero already names its own recording.
                    LiveStrip(model: model, hiding: recordingShown(by: route))
                }
            }
        }
        .onChange(of: model.snapshot.shiftID) {
            if model.snapshot.shiftID == nil, router.path.contains(.closeout) {
                router.path = []
            }
        }
        .task {
            if !model.loaded && model.availability != .coreUnavailable { await model.load() }
        }
        .onChange(of: model.loaded, initial: true) { _, loaded in
            if loaded, model.availability == .localCore, router.path.isEmpty,
               let interrupted = model.snapshot.patients.first(where: { $0.recorder == .interrupted }) {
                router.showRecorder(interrupted.id)
            }
            observeSync()
            remindToSignIn()
        }
        .onChange(of: session.state.needsSignIn) { remindToSignIn() }
        .onChange(of: model.snapshot.sync) { observeSync() }
        .sheet(item: $router.sheet, onDismiss: remindToSignIn) { sheet in
            switch sheet {
            case .signIn:
                SignInSheet(session: session, model: model) { router.sheet = nil }
            case .addPatient:
                AddPatientSheet(
                    liveStrip: LiveStrip(model: model),
                    recordingAvailable: model.capabilities.recording,
                    offline: ["offline", "network_blocked"].contains(model.snapshot.sync.status),
                    failure: model.errors[.createPatient]
                ) { draft, intent in
                    guard let id = await model.createPatient(
                        displayLabel: draft.displayLabel, chiefComplaint: draft.complaint
                    ) else { return false }
                    router.sheet = nil
                    if intent == .record {
                        // The new visit's consent, over its chart. A live recording stays put.
                        router.showPatient(id, consent: true)
                    }
                    return true
                }
            case .switchPatient:
                SwitchPatientSheet(
                    model: model, viewing: router.viewedPatientID,
                    showPatient: { router.showPatient($0, consent: $1) },
                    showRecorder: { router.showRecorder($0) },
                    addPatient: {
                        model.clearError(.createPatient)
                        router.sheet = .addPatient
                    }
                )
            case .consent(let id):
                ConsentSheet(
                    model: model, patientID: id, close: { router.sheet = nil },
                    showRecorder: { router.showRecorder(id) }
                )
            case let .clinicalEntry(id, item):
                ClinicalEntrySheet(model: model, patientID: id, editing: item, close: { router.sheet = nil })
            case .disposition(let id):
                ClinicalEntrySheet(model: model, patientID: id, dispositionOnly: true, close: { router.sheet = nil })
            case .reviewNote(let id):
                ReviewNoteSheet(model: model, patientID: id)
            case let .signNote(id, version):
                SignNoteSheet(model: model, patientID: id, version: version)
            case .exportNote(let id):
                ExportNoteSheet(model: model, patientID: id)
            case .runPrompt(let id):
                RunPromptSheet(
                    model: model, patientID: id,
                    addPrompt: { router.sheet = .preference(DefinitionsPresentation.Group.ID.prompts.blank) },
                    showDocuments: {
                        router.sheet = nil
                        router.showingDocuments = id
                    }
                )
            case let .document(id, documentID):
                DocumentSheet(model: model, patientID: id, documentID: documentID)
            case let .compareMDM(id, candidateID):
                MdmComparisonSheet(model: model, patientID: id, candidateID: candidateID)
            case .preference(let item):
                PreferenceEditor(model: model, preference: item)
            }
        }
        #if DEBUG
        .fullScreenCover(item: $router.cover, onDismiss: remindToSignIn) { _ in
            ComponentGallery(onClose: { router.cover = nil })
                .safeAreaInset(edge: .top, spacing: 0) { LiveStrip(model: model) }
        }
        #endif
        .overlay { privacyCover }
        .environment(\.recorderRouter, router)
    }

    /// Only what the opened store says. Before that the snapshot is a placeholder.
    private func observeSync() {
        if model.loaded { session.observe(model.snapshot.sync) }
    }

    /// Once per expiry, and never in place of a sheet that may hold typed text.
    private func remindToSignIn() {
        guard session.state.needsSignIn, !session.reminded, model.loaded,
              router.sheet == nil, router.cover == nil else { return }
        router.sheet = .signIn
    }

    // Step 9 owns the scene privacy cover.
    private var privacyCover: some View { EmptyView() }

    @ViewBuilder private func destination(_ route: Router.Route) -> some View {
        switch route {
        case .patient(let id, _):
            chart(id) { patient, row in
                PatientWorkspace(
                    model: model, patient: patient, row: row,
                    tab: Binding { router.tab(for: id) } set: { router.setTab($0, for: id) },
                    showingDocuments: Binding { router.showingDocuments == id } set: {
                        router.showingDocuments = $0 ? id : nil
                    },
                    openConsent: { router.sheet = .consent(id) },
                    addData: {
                        router.setTab(.chart, for: id)
                        router.sheet = .clinicalEntry(id)
                    },
                    setDisposition: { router.sheet = .disposition(id) },
                    reviewNote: {
                        model.clearError(.review(id))
                        router.sheet = .reviewNote(id)
                    },
                    signNote: {
                        model.clearError(.sign(id))
                        router.sheet = .signNote(id, version: patient.noteVersion)
                    },
                    exportNote: {
                        model.clearError(.export(id))
                        router.sheet = .exportNote(id)
                    },
                    runPrompt: {
                        model.clearError(.runPrompt(id))
                        router.sheet = .runPrompt(id)
                    },
                    openDocument: { documentID in
                        model.clearError(.reviewDocument(id))
                        model.clearError(.exportDocument(id))
                        router.sheet = .document(id, documentID: documentID)
                    },
                    compareMDM: { candidateID in
                        model.clearError(.resolveMDM(id))
                        router.sheet = .compareMDM(id, candidateID: candidateID)
                    },
                    editContext: { router.sheet = .clinicalEntry(id, editing: $0) },
                    switchPatient: { router.sheet = .switchPatient },
                    reviewHeld: { router.path.append(.heldChanges(id)) },
                    showRecorder: { router.showRecorder(id) }
                )
            }
        case .recorder(let id):
            RecordScreen(
                model: model, patientID: id,
                openConsent: { router.sheet = .consent(id) },
                switchPatient: { router.sheet = .switchPatient }
            )
        case let .encounter(id, encounterID):
            RecordScreen(
                model: model, patientID: id, encounterID: encounterID,
                openConsent: { router.sheet = .consent(id) },
                switchPatient: { router.sheet = .switchPatient },
                showRecorder: { router.showRecorder(id) }
            )
        case .settings:
            SettingsView(model: model, router: router, session: session.state)
        case .preferences:
            PreferencesView(model: model, router: router)
        case .closeout:
            CloseoutView(model: model)
        case .sync:
            SyncActivityView(
                model: model,
                signIn: session.state.needsSignIn && model.snapshot.sync.status == "authentication"
                    ? { router.sheet = .signIn } : nil
            ) { router.path.append($0) }
        case .heldChanges(let id):
            HeldChangesView(model: model, patientID: id)
        #if DEBUG
        case .connection:
            DevelopmentConnectionView(connection: connection, model: model)
        case .diagnostics:
            DiagnosticsView(model: model, connection: connection)
        #endif
        }
    }

    private func recordingShown(by route: Router.Route) -> UUID? {
        switch route {
        case .recorder(let id): return id
        case let .encounter(id, encounterID):
            let patient = model.snapshot.patients.first { $0.id == id }
            return patient?.encounters.last?.id == encounterID ? id : nil
        default: return nil
        }
    }
}

extension WorkspaceView {
    @ViewBuilder private func chart<Content: View>(
        _ id: UUID, @ViewBuilder content: (PatientView, RosterRow) -> Content
    ) -> some View {
        if let patient = model.snapshot.patients.first(where: { $0.id == id }),
           let row = RosterRow.rows(model.snapshot).first(where: { $0.id == id }) {
            content(patient, row)
                .id(id)
                .toolbar {
                    Button(Copy.SwitchPatient.short) { router.sheet = .switchPatient }
                        .accessibilityLabel(Copy.SwitchPatient.title)
                }
        } else {
            EmptyState(title: Copy.Workspace.patientUnavailable, message: Copy.Workspace.patientUnavailableMessage)
        }
    }
}

private extension EnvironmentValues {
    /// Inherited by pushed screens, sheets and the gallery cover alike.
    @Entry var recorderRouter: Router?
}

struct LiveStrip: View {
    @Environment(\.recorderRouter) private var router
    @ObservedObject var model: WorkspaceModel
    /// A patient whose own screen already shows their recording.
    var hiding: UUID?
    /// Returning to the recorder closes every sheet, even one with swipe dismissal disabled.
    var discardPrompt: String?
    @State private var confirmDiscard = false

    var body: some View {
        VStack(spacing: 0) {
            if let patient = RecordPresentation.stripPatient(in: model.snapshot), patient.id != hiding {
                let screen = RecordPresentation(patient, in: model.snapshot, capabilities: model.capabilities)
                Button {
                    if discardPrompt != nil { confirmDiscard = true }
                    else { router?.showRecorder(patient.id) }
                } label: {
                    RecorderView(
                        label: screen.label, complaint: screen.complaint, mode: screen.mode,
                        encounter: screen.encounter, status: screen.status, size: .strip
                    )
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier(patient.recorder == .recording ? "liveRecording" : "pausedRecording")
                .confirmationDialog(discardPrompt ?? "", isPresented: $confirmDiscard, titleVisibility: .visible) {
                    Button(Copy.Clinical.discardAction, role: .destructive) { router?.showRecorder(patient.id) }
                }
            }
        }
    }
}

struct ActionErrors: View {
    @ObservedObject var model: WorkspaceModel
    let actions: [WorkspaceModel.Action]

    var body: some View {
        ForEach(actions, id: \.self) { action in
            if let error = model.errors[action] {
                Group {
                    if model.failures[action] == .microphoneOff {
                        MicrophoneNotice()
                    } else {
                        StatusBanner(.critical, title: error)
                    }
                }
                .onAppear {
                    if model.shouldAnnounce(action) { AccessibilityNotification.Announcement(error).post() }
                }
            }
        }
    }
}

#if DEBUG
#Preview("Storage unavailable") {
    WorkspaceView(model: WorkspaceModel(service: UnavailableDeviceService())).designRoot()
}
#Preview("No shift") {
    WorkspaceView(model: WorkspaceModel(service: FixtureDeviceService())).designRoot()
}
#Preview("Five patients") {
    WorkspaceView(model: WorkspaceModel(service: FixtureDeviceService(scenario: .fivePatients, referenceDate: .now))).designRoot()
}
@MainActor
private func filteredBoard(_ filter: BoardPresentation.Filter, newPatientOnly: Bool = false) -> some View {
    let fixture = FixtureDeviceService(scenario: newPatientOnly ? .emptyShift : .fivePatients, referenceDate: .now)
    if newPatientOnly {
        _ = fixture.createPatient(displayLabel: "RM 9", chiefComplaint: "Synthetic")
    }
    let model = WorkspaceModel(service: fixture)
    model.boardFilter = filter
    return WorkspaceView(model: model).designRoot()
}
#Preview("Needs review") { filteredBoard(.needsReview) }
#Preview("Signed notes") { filteredBoard(.signed) }
#Preview("No notes need review") { filteredBoard(.needsReview, newPatientOnly: true) }
#Preview("No signed notes") { filteredBoard(.signed, newPatientOnly: true) }
#Preview("Empty shift") {
    WorkspaceView(model: WorkspaceModel(service: FixtureDeviceService(scenario: .emptyShift))).designRoot()
}
#Preview("Processing encounters") {
    WorkspaceView(model: WorkspaceModel(service: FixtureDeviceService(scenario: .processing, referenceDate: .now))).designRoot()
}
#Preview("Offline") {
    WorkspaceView(model: WorkspaceModel(service: FixtureDeviceService(scenario: .offlineQueue, referenceDate: .now))).designRoot()
}
#Preview("Network blocked") {
    WorkspaceView(model: WorkspaceModel(service: FixtureDeviceService(scenario: .networkBlocked, referenceDate: .now))).designRoot()
}
#Preview("Sign-in needed") {
    WorkspaceView(model: WorkspaceModel(service: FixtureDeviceService(scenario: .signInNeeded, referenceDate: .now))).designRoot()
}
#Preview("Sync conflict") {
    WorkspaceView(model: WorkspaceModel(service: FixtureDeviceService(scenario: .syncConflict, referenceDate: .now))).designRoot()
}
#Preview("Offline, largest text") {
    WorkspaceView(model: WorkspaceModel(service: FixtureDeviceService(scenario: .offlineQueue, referenceDate: .now)))
        .designRoot()
        .dynamicTypeSize(.accessibility5)
}
#endif
