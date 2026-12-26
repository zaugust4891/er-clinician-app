import ErNoteDesign
import ErNoteKit
import SwiftUI

/// One visit's held changes (5.7.8). Each says what it was and why it no longer fits, and is
/// discarded on its own, after a confirmation that names the visit and the change.
struct HeldChangesView: View {
    private enum Anchor { case top }

    @ObservedObject var model: WorkspaceModel
    let patientID: UUID
    /// Who the screen is about, kept after the last change is resolved. A visit from an earlier
    /// shift is named only by its held changes.
    @State private var visit: HeldChangesPresentation.Visit?
    /// The change the open confirmation is about.
    @State private var confirming: UUID?
    @State private var discarding: UUID?

    var body: some View {
        let held = HeldChangesPresentation(patientID, in: model.snapshot)
        let visit = held?.visit ?? self.visit
        ScrollViewReader { scroll in
            ScreenScaffold(title: visit.map { Copy.Held.title($0.label) } ?? Copy.Sync.Activity.held) {
                if let visit {
                    VStack(alignment: .leading, spacing: Metrics.Space.xs) {
                        Text(verbatim: visit.heading)
                            .typeRole(.title)
                            .foregroundStyle(Palette.Ink.primary)
                            .accessibilityAddTraits(.isHeader)
                        if !visit.onShift {
                            Text(Copy.Held.earlierShift).typeRole(.meta).foregroundStyle(Palette.Ink.secondary)
                        }
                    }
                    .id(Anchor.top)
                }
                ActionErrors(model: model, actions: [.discardHeld(patientID)])
                if let held {
                    VStack(alignment: .leading, spacing: Metrics.Space.sm) {
                        Text(Copy.Held.explanation)
                        Text(Copy.Held.consequence)
                    }
                    .typeRole(.body)
                    .foregroundStyle(Palette.Ink.secondary)
                    ForEach(held.items) { item in
                        card(item, of: held.visit)
                    }
                } else {
                    StatusBanner(.success, title: Copy.Held.doneTitle, message: Copy.Held.doneMessage)
                        .accessibilityIdentifier("heldDone")
                }
            }
            .onChange(of: model.errors[.discardHeld(patientID)]) { _, error in
                if error != nil { scroll.scrollTo(Anchor.top, anchor: .top) }
            }
        }
        .onChange(of: held?.visit, initial: true) { _, current in
            if let current { self.visit = current }
        }
        .onAppear { model.clearError(.discardHeld(patientID)) }
    }

    private func card(_ item: HeldChangesPresentation.Item, of visit: HeldChangesPresentation.Visit) -> some View {
        Card {
            VStack(alignment: .leading, spacing: Metrics.Space.md) {
                VStack(alignment: .leading, spacing: Metrics.Space.xs) {
                    HStack(alignment: .firstTextBaseline, spacing: Metrics.Space.sm) {
                        item.symbol.image.foregroundStyle(Palette.Ink.secondary).accessibilityHidden(true)
                        Text(item.title).foregroundStyle(Palette.Ink.primary)
                    }
                    .typeRole(.headline)
                    if let summary = item.summary {
                        Text(verbatim: summary).typeRole(.body).foregroundStyle(Palette.Ink.primary)
                    }
                    Text(item.time).typeRole(.meta).monospacedDigit().foregroundStyle(Palette.Ink.meta)
                }
                .accessibilityElement(children: .combine)
                VStack(alignment: .leading, spacing: Metrics.Space.xs) {
                    Text(Copy.Held.why).typeRole(.meta).foregroundStyle(Palette.Ink.meta)
                    Text(item.reason).typeRole(.body).foregroundStyle(Palette.Ink.primary)
                }
                .accessibilityElement(children: .combine)
                if item.canDiscard {
                    ActionButton(
                        Copy.Held.discard, kind: .secondary, isWorking: discarding == item.id
                    ) {
                        confirming = item.id
                    }
                    .disabled(discarding != nil)
                    // On the button, so the dialog points at the change it is about.
                    .confirmationDialog(
                        Copy.Held.discardTitle(visit.label),
                        isPresented: Binding { confirming == item.id } set: { if !$0 { confirming = nil } },
                        titleVisibility: .visible
                    ) {
                        Button(Copy.Clinical.discardAction, role: .destructive) { discard(item) }
                    } message: {
                        Text(Copy.Held.discardMessage(item.summary ?? item.title))
                    }
                } else {
                    Text(Copy.Held.recordingKept).typeRole(.body).foregroundStyle(Palette.Ink.secondary)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("heldChange")
    }

    private func discard(_ item: HeldChangesPresentation.Item) {
        guard discarding == nil else { return }
        discarding = item.id
        Task {
            await model.discardHeldChange(item.id, for: patientID)
            discarding = nil
            if model.errors[.discardHeld(patientID)] == nil {
                AccessibilityNotification.Announcement(Copy.Held.discarded(item.title)).post()
            }
        }
    }
}

#if DEBUG
@MainActor
private func heldPreview(_ scenario: FixtureDeviceService.Scenario, earlierShift: Bool = false) -> some View {
    let model = WorkspaceModel(service: FixtureDeviceService(scenario: scenario, referenceDate: .now))
    let held = model.snapshot.conflicts
    return NavigationStack {
        HeldChangesView(model: model, patientID: (earlierShift ? held.first : held.last)?.patientID ?? UUID())
            .safeAreaInset(edge: .top, spacing: 0) { LiveStrip(model: model) }
    }
    .designRoot()
}

#Preview("Signed note") { heldPreview(.syncConflict) }
#Preview("Marked ready twice") { heldPreview(.syncAttention) }
#Preview("Earlier shift, recording held") { heldPreview(.syncAttention, earlierShift: true) }
#Preview("Nothing held") { heldPreview(.fivePatients) }
#Preview("Largest text") { heldPreview(.syncConflict).dynamicTypeSize(.accessibility5) }
#endif
