import SwiftUI
import ErNoteDesign
import ErNoteKit

struct CloseoutView: View {
    @ObservedObject var model: WorkspaceModel
    @Environment(\.dynamicTypeSize) private var typeSize
    private enum Anchor { case errors }

    var body: some View {
        let closeout = CloseoutPresentation(model.snapshot)
        let ending = model.working.contains(.endShift)
        let dock = ActionDock(
            primary: DockAction(
                typeSize.isAccessibilitySize ? closeout.shortEndTitle : closeout.endTitle,
                kind: closeout.outstanding.isEmpty ? .primary : .secondary,
                isWorking: ending,
                usesSentenceCase: typeSize.isAccessibilitySize
            ) {
                Task { await model.endShift() }
            },
            caption: closeout.recording.map { Copy.Closeout.endsRecording($0.label) },
            pinnedCaption: closeout.recording.map { _ in Copy.Closeout.endsRecordingShort }
        )

        ScrollViewReader { scroll in
            ScreenScaffold(title: Copy.Closeout.title, dock: dock) {
                content(closeout, ending: ending)
            }
            .onChange(of: model.errors[.endShift]) {
                if model.errors[.endShift] != nil { scroll.scrollTo(Anchor.errors, anchor: .top) }
            }
        }
    }

    @ViewBuilder
    private func content(_ closeout: CloseoutPresentation, ending: Bool) -> some View {
        if model.errors[.endShift] != nil || model.errors[.sync] != nil {
            VStack(spacing: Metrics.Space.sm) {
                ActionErrors(model: model, actions: [.endShift, .sync])
            }
            .id(Anchor.errors)
        }
        if closeout.syncUnverified {
            if typeSize.isAccessibilitySize {
                heading(Copy.Closeout.localCounts)
            } else {
                syncNotice(closeout, ending: ending)
            }
        }
        StatTileGrid(columns: 3) {
            countTile(Copy.Closeout.signed, count: closeout.counts.signed, tone: .ok)
            countTile(Copy.Closeout.unsigned, count: closeout.counts.unsigned, tone: .caution)
            countTile(Copy.Closeout.processing, count: closeout.counts.processing, tone: .info)
        }
        if typeSize.isAccessibilitySize && closeout.syncUnverified && !closeout.localOnly {
            syncNotice(closeout, ending: ending, compact: true)
        }
        if !closeout.outstanding.isEmpty {
            VStack(alignment: .leading, spacing: Metrics.Space.sm) {
                heading(Copy.Closeout.outstanding)
                ForEach(closeout.outstanding) { item in
                    NavigationLink(value: Router.Route.patient(item.id, page: item.page)) {
                        RosterRowView(row: item.row, variant: .closeout, actionLabel: item.action)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("closeoutReviewRow")
                }
            }
        } else if !closeout.done.isEmpty {
            StatusBanner(
                .success,
                title: closeout.syncUnverified ? Copy.Closeout.allLocalSigned : Copy.Closeout.allSigned,
                message: closeout.syncUnverified ? nil : Copy.Closeout.noProcessing
            )
        } else {
            EmptyState(title: Copy.Closeout.noPatients, message: Copy.Closeout.emptyShift)
        }
        if !closeout.done.isEmpty {
            VStack(alignment: .leading, spacing: Metrics.Space.sm) {
                heading(Copy.Closeout.done)
                ForEach(closeout.done) { row in
                    RosterRowView(row: row, variant: .closeout)
                        .accessibilityIdentifier("closeoutDoneRow")
                }
            }
        }
    }

    private func countTile(_ label: String, count: Int, tone: Tone) -> StatTile {
        StatTile(label: label, value: count.formatted(), valueTone: count > 0 ? tone : nil,
                 labelRole: .meta, fitsLabelBesideValue: typeSize.isAccessibilitySize)
    }

    private func syncNotice(_ closeout: CloseoutPresentation, ending: Bool, compact: Bool = false) -> some View {
        let sync = model.board.sync
        let retry = !ending && sync.banner?.canRetry == true
        return StatusBanner(
            closeout.localOnly ? .info : .caution,
            title: compact ? sync.label : Copy.Closeout.localCounts,
            message: closeout.localOnly ? nil : Copy.Closeout.unverifiedCounts,
            detail: sync.banner?.detail ?? sync.detail,
            primaryAction: retry ? .init(Copy.Common.tryAgain) {
                Task { await model.synchronize() }
            } : nil
        )
        .accessibilityIdentifier("closeoutLocalCounts")
    }

    private func heading(_ title: String) -> some View {
        Text(title).typeRole(.headline).accessibilityAddTraits(.isHeader)
    }
}

#if DEBUG
@MainActor
private func closeoutPreview(_ scenario: FixtureDeviceService.Scenario) -> some View {
    let model = WorkspaceModel(service: FixtureDeviceService(scenario: scenario, referenceDate: .now))
    return NavigationStack {
        CloseoutView(model: model)
            .safeAreaInset(edge: .top, spacing: 0) { LiveStrip(model: model) }
    }
    .designRoot()
}

#Preview("Work outstanding") { closeoutPreview(.processing) }
#Preview("All clear") { closeoutPreview(.closeoutComplete) }
#Preview("No patients") { closeoutPreview(.emptyShift) }
#Preview("Offline with recording") { closeoutPreview(.offlineQueue) }
#Preview("End fails on save") { closeoutPreview(.closeoutFailure) }
#Preview("Largest text") { closeoutPreview(.offlineQueue).dynamicTypeSize(.accessibility5) }
#endif
