import SwiftUI
import ErNoteKit
import ErNoteDesign

struct BoardView: View {
    @ObservedObject var model: WorkspaceModel
    @ObservedObject var router: Router
    @State private var confirmingEnd = false
    @Environment(\.dynamicTypeSize) private var size

    private func dock(_ board: BoardPresentation) -> ActionDock {
        ActionDock(primary: DockAction(
            board.primary.title, symbol: board.primary.symbol, isWorking: board.starting
        ) {
            switch board.primary {
            case .addPatient:
                model.clearError(.createPatient)
                router.sheet = .addPatient
            case .startShift:
                Task { await model.startShift() }
            }
        })
    }

    var body: some View {
        let board = model.board
        ScreenScaffold(title: "E-mDm", titleDisplay: .large, dock: dock(board)) {
            LiveStrip(model: model)
        } content: {
            syncSlot(board.sync)
            ActionErrors(model: model, actions: [.startShift, .endShift, .clearSelection, .sync])
            switch board.content {
            case let .empty(title, message):
                EmptyState(title: title, message: message)
                    .padding(.top, Metrics.Space.xxl)
            case let .roster(heading, rows):
                Text(heading)
                    .monospacedDigit()
                    .typeRole(.title)
                    .accessibilityAddTraits(.isHeader)
                VStack(spacing: Metrics.Space.sm) {
                    ForEach(rows) { row in
                        NavigationLink(value: Router.Route.patient(row.id)) {
                            TimelineView(.periodic(from: .now, by: row.refreshInterval)) { tick in
                                PatientRow(
                                    room: row.label, complaint: row.complaint, phase: row.phase,
                                    active: row.active, encounters: row.encounterCount, elapsed: row.elapsed(at: tick.date),
                                    status: row.status(at: tick.date), symbol: row.symbol, tone: row.tone,
                                    pipeline: row.pipeline?.stages ?? [], pipelineDetail: row.pipeline?.detail
                                )
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("patientRow")
                        .onChange(of: row.status) {
                            AccessibilityNotification.Announcement("\(row.label), \(row.status)").post()
                        }
                    }
                }
            }
        }
        .toolbar {
            Menu {
                NavigationLink("Preferences", value: Router.Route.preferences)
                if board.canSynchronize {
                    Button("Synchronize") { Task { await model.synchronize() } }
                }
                #if DEBUG
                if board.canConfigureConnection {
                    NavigationLink("Connection", value: Router.Route.connection)
                }
                Button("Components") { router.cover = .gallery }
                #endif
                if board.endShiftMessage != nil {
                    if board.canClearSelection {
                        Button("Clear patient selection") { Task { await model.clearSelection() } }
                    }
                    Button("End shift", role: .destructive) { confirmingEnd = true }
                }
            } label: {
                Label("Shift options", systemImage: "ellipsis.circle")
            }
        }
        .confirmationDialog("End shift?", isPresented: $confirmingEnd, titleVisibility: .visible) {
            Button("End shift", role: .destructive) { Task { await model.endShift() } }
        } message: {
            if let message = board.endShiftMessage { Text(message) }
        }
    }

    private func syncSlot(_ sync: SyncSummary) -> some View {
        VStack(alignment: .leading, spacing: Metrics.Space.sm) {
            let layout = size.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: Metrics.Space.sm))
                : AnyLayout(HStackLayout(spacing: Metrics.Space.sm))
            layout {
                #if DEBUG
                Text(model.modeLabel).typeRole(.meta).foregroundStyle(Palette.Ink.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                #endif
                Badge(sync.label, symbol: sync.symbol, tone: sync.tone)
            }
            if let detail = sync.detail { Text(detail).typeRole(.meta) }
            if let audio = sync.audio { Text(audio).typeRole(.meta) }
        }
    }
}

struct AddPatientSheet: View {
    @ObservedObject var model: WorkspaceModel
    @Environment(\.dismiss) private var dismiss
    @State private var room = ""
    @State private var complaint = ""

    private var issue: String? {
        if complaint.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "Enter a chief complaint." }
        if complaint.utf8.count > 1024 { return "Shorten the chief complaint." }
        if room.utf8.count > 128 { return "Shorten the room label." }
        return nil
    }

    var body: some View {
        SheetScaffold(title: "Add patient", dock: ActionDock(primary: DockAction(
            "Add patient", isEnabled: issue == nil, isWorking: model.working.contains(.createPatient)
        ) {
            Task {
                await model.createPatient(displayLabel: room.trimmingCharacters(in: .whitespacesAndNewlines),
                                          chiefComplaint: complaint)
                if model.errors[.createPatient] == nil { dismiss() }
            }
        }, caption: issue), onCancel: { dismiss() }) {
            LabeledField("Chief complaint", text: $complaint, isMultiline: true)
            LabeledField("Room (optional)", text: $room, prompt: "RM 4")
            ActionErrors(model: model, actions: [.createPatient])
        }
    }
}
