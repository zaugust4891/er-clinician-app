import SwiftUI
import ErNoteKit
import ErNoteDesign

struct BoardView: View {
    @ObservedObject var model: WorkspaceModel
    @ObservedObject var router: Router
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
        }, secondary: board.canSwitch ? DockAction(Copy.SwitchPatient.title, kind: .secondary) {
            router.sheet = .switchPatient
        } : nil)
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
                    primaryAction: action(for: banner, board.sync)
                )
                .monospacedDigit()
                .accessibilityIdentifier("syncBanner")
            }
        } content: {
            syncSlot(board.sync)
            ActionErrors(model: model, actions: [.startShift, .clearSelection, .sync])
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
                            RosterRowView(row: row)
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
                if board.canEndShift {
                    if board.canClearSelection {
                        Button("Clear patient selection") { Task { await model.clearSelection() } }
                    }
                    NavigationLink(Copy.Closeout.title, value: Router.Route.closeout)
                }
            } label: {
                Label("Shift options", systemImage: "ellipsis.circle")
            }
        }
    }

    private func action(for banner: SyncSummary.Banner, _ sync: SyncSummary) -> StatusBanner.Action? {
        if banner.canRetry { return .init(Copy.Common.tryAgain) { Task { await model.synchronize() } } }
        guard sync.pill == .conflict else { return nil }
        return .init(Copy.Sync.review) { router.path.append(.sync) }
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
                NavigationLink(value: Router.Route.sync) {
                    HStack(spacing: Metrics.Space.sm) {
                        Badge(sync.label, symbol: sync.symbol, tone: sync.tone)
                        Symbol.disclosure.image.typeRole(.label).foregroundStyle(Palette.Ink.meta)
                    }
                    .frame(minHeight: Metrics.Control.minimum)
                    .contentShape(Rectangle())
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(sync.pill.spoken)
                    .accessibilityHint(Copy.Sync.openHint)
                }
                .buttonStyle(.plain)
                .layoutPriority(1)
                .accessibilityIdentifier("syncStatus")
            }
            if let detail = sync.detail { Text(detail).typeRole(.meta).monospacedDigit() }
            if let audio = sync.audio { Text(audio).typeRole(.meta).monospacedDigit() }
        }
    }
}
