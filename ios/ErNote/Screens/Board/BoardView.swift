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
        boardContent(board)
            // Announce a change of state, not every count that ticks while syncing.
            .onChange(of: board.sync.code) {
                AccessibilityNotification.Announcement(board.sync.banner?.title ?? board.sync.pill.spoken).post()
            }
    }

    private func boardContent(_ board: BoardPresentation) -> some View {
        ScreenScaffold(title: "E-mDm", titleDisplay: .large, dock: dock(board)) {
            // The recorded patient stays on top; sync is the second thing to know.
            LiveStrip(model: model)
            if let banner = board.sync.banner {
                StatusBanner(
                    .caution, title: banner.title, compactTitle: board.sync.label,
                    message: banner.message, detail: banner.detail,
                    placement: .pinned,
                    primaryAction: banner.canRetry ? .init(Copy.Common.tryAgain) {
                        Task { await model.synchronize() }
                    } : nil
                )
                .monospacedDigit()
                .accessibilityIdentifier("syncBanner")
            }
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
                SegmentBar(board.filters, selection: $model.boardFilter, style: .chip)
                    .monospacedDigit()
                if rows.isEmpty {
                    EmptyState(
                        title: model.boardFilter.emptyTitle,
                        message: "Choose All to see every patient on this shift."
                    )
                }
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
            if size.isAccessibilitySize, let banner = sync.banner {
                // The condensed strip speaks the full notice. Keep it readable
                // in the scroll view without making VoiceOver repeat it.
                VStack(alignment: .leading, spacing: Metrics.Space.xs) {
                    Text(banner.title).typeRole(.headline)
                    Text(banner.detail).typeRole(.meta).monospacedDigit()
                    Text(banner.message).typeRole(.body)
                }
                .accessibilityHidden(true)
            }
            let layout = size.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: Metrics.Space.sm))
                : AnyLayout(HStackLayout(spacing: Metrics.Space.sm))
            layout {
                #if DEBUG
                Text(model.modeLabel).typeRole(.meta).foregroundStyle(Palette.Ink.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                #endif
                // The pill keeps its words on one line; the Debug mode label wraps instead.
                Badge(sync.label, symbol: sync.symbol, tone: sync.tone)
                    .layoutPriority(1)
                    .accessibilityLabel(sync.pill.spoken)
                    .accessibilityIdentifier("syncStatus")
            }
            if let detail = sync.detail { Text(detail).typeRole(.meta).monospacedDigit() }
            if let audio = sync.audio { Text(audio).typeRole(.meta).monospacedDigit() }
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
