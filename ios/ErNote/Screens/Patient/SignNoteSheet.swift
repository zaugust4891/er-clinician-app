import ErNoteDesign
import ErNoteKit
import SwiftUI

struct SignNoteSheet: View {
    @ObservedObject var model: WorkspaceModel
    let patientID: UUID
    let version: UInt64
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var attested = false
    @State private var submitting = false

    var body: some View {
        let note = SignPresentation(patientID: patientID, version: version, in: model.snapshot)
        let row = RosterRow.rows(model.snapshot).first { $0.id == patientID }
        let ready = note.state == .ready
        SheetScaffold(
            title: row.map { Copy.Sign.title($0.label) } ?? Copy.Action.sign,
            dock: ready ? dock(note) : nil,
            close: ready ? .cancel : .done,
            onCancel: { dismiss() }, banner: { LiveStrip(model: model) }
        ) {
            if let row {
                VStack(alignment: .leading, spacing: Metrics.Space.xs) {
                    Text(verbatim: row.label + " · " + row.complaint)
                        .typeRole(.title)
                        .foregroundStyle(Palette.Ink.primary)
                        .accessibilityAddTraits(.isHeader)
                    Text(Copy.Sign.version(note.version))
                        .typeRole(.body)
                        .foregroundStyle(Palette.Ink.secondary)
                }
            }
            switch note.state {
            case .unavailable(let reason):
                StatusBanner(.caution, title: reason)
            case .signed(let confirmed):
                SignatureReceipt(confirmed: confirmed)
            case .ready:
                StatusBanner(.caution, title: Copy.Sign.locked, message: Copy.Sign.noResults)
                if !note.sources.isEmpty {
                    VStack(alignment: .leading, spacing: Metrics.Space.md) {
                        Text(Copy.Sign.sources).typeRole(.title).accessibilityAddTraits(.isHeader)
                        ForEach(note.sources) { source in
                            VStack(alignment: .leading, spacing: Metrics.Space.xs) {
                                Text(source.title).typeRole(.headline)
                                Text(source.detail).typeRole(.meta).foregroundStyle(Palette.Ink.secondary)
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
                AttestationRow(Copy.Sign.attestation, isOn: $attested)
                ActionErrors(model: model, actions: [.sign(patientID)])
            }
        }
        .id(ready)
        .disabled(submitting)
        .interactiveDismissDisabled(submitting)
        .onChange(of: note.state) { _, state in
            switch state {
            case .signed(let confirmed):
                AccessibilityNotification.Announcement(confirmed ? Copy.Sign.confirmed : Copy.Sign.queuedDetail).post()
            case .unavailable(let reason):
                attested = false
                AccessibilityNotification.Announcement(reason).post()
            case .ready: break
            }
        }
    }

    private func dock(_ note: SignPresentation) -> ActionDock {
        let block = note.block(attested: attested)
        return ActionDock(
            primary: DockAction(Copy.Action.sign, isEnabled: block == nil, isWorking: submitting) {
                guard !submitting, block == nil else { return }
                submitting = true
                Task {
                    await model.sign(for: patientID, version: version, attested: attested)
                    submitting = false
                }
            },
            caption: typeSize.isAccessibilitySize ? nil : block, pinnedCaption: block
        )
    }
}

/// Confirmation follows this visit's Sign event, even if the rest of the shift is offline.
struct SignatureReceipt: View {
    let confirmed: Bool

    var body: some View {
        StatusBanner(
            confirmed ? .success : .info,
            title: confirmed ? Copy.Sign.signed : Copy.Sign.queued,
            message: confirmed ? Copy.Sign.confirmed : Copy.Sign.queuedDetail
        )
    }
}

/// What a signed note still allows, and what signing locked.
struct SignedNoteFacts: View {
    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.Space.md) {
            Text(Copy.Sign.worksNow)
                .typeRole(.sectionHeader)
                .foregroundStyle(Palette.Ink.secondary)
                .accessibilityAddTraits(.isHeader)
            FactList([
                Fact(Copy.Sign.works, symbol: .success, tone: .ok, text: Copy.Sign.read),
                Fact(Copy.Sign.lockedTag, symbol: .locked, text: Copy.Sign.chart),
                Fact(Copy.Sign.lockedTag, symbol: .locked, text: Copy.Sign.sections),
                Fact(Copy.Sign.lockedTag, symbol: .locked, text: Copy.Sign.record)
            ])
        }
        .padding(.vertical, Metrics.Space.sm)
    }
}

#if DEBUG
@MainActor
private func signPreview(_ scenario: FixtureDeviceService.Scenario, index: Int = 3) -> some View {
    let model = WorkspaceModel(service: FixtureDeviceService(scenario: scenario))
    let patient = model.snapshot.patients[index]
    return SignNoteSheet(model: model, patientID: patient.id, version: patient.noteVersion)
}

#Preview("Sign") { signPreview(.pendingSignOff, index: 2).designRoot() }
#Preview("Sign offline") { signPreview(.offlineQueue).designRoot(appearance: .dark) }
#Preview("Stop pending") { signPreview(.stopping).designRoot() }
#Preview("Signed") { signPreview(.signed, index: 2).designRoot() }
#endif
