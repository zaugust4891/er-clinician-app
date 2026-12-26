import ErNoteDesign
import ErNoteKit
import SwiftUI

/// The signed note exactly as it leaves the app, then Copy or Share. What is copied is the
/// text on screen, never a second export.
struct ExportNoteSheet: View {
    private enum Export: Equatable {
        case preparing, failed
        case ready(String)
    }

    private enum Anchor { case top }

    @ObservedObject var model: WorkspaceModel
    let patientID: UUID
    @Environment(\.dismiss) private var dismiss
    @State private var export = Export.preparing
    @State private var attempt = 0
    /// When iOS clears the copy made here. Nil until one is made.
    @State private var clipboardExpiry: Date?
    @State private var sharing = false

    var body: some View {
        let patient = model.snapshot.patients.first { $0.id == patientID }
        let row = RosterRow.rows(model.snapshot).first { $0.id == patientID }
        // A discarded signature reopens the note, even under this sheet.
        let signed = patient?.phase == .signed
        ScrollViewReader { scroll in
            SheetScaffold(
                title: row.map { Copy.Export.title($0.label) } ?? Copy.Action.copyNote,
                dock: signed ? dock(scroll) : nil,
                close: .done,
                onCancel: { dismiss() }, banner: { LiveStrip(model: model) }
            ) {
                if let patient, let row {
                    VStack(alignment: .leading, spacing: Metrics.Space.xs) {
                        Text(verbatim: row.label + " · " + row.complaint)
                            .typeRole(.title)
                            .foregroundStyle(Palette.Ink.primary)
                            .accessibilityAddTraits(.isHeader)
                        Text(Copy.Sign.version(patient.noteVersion))
                            .typeRole(.body)
                            .foregroundStyle(Palette.Ink.secondary)
                    }
                    .id(Anchor.top)
                }
                if let patient, signed {
                    if let clipboardExpiry { copied(until: clipboardExpiry) }
                    if !patient.signatureConfirmed { SignatureReceipt(confirmed: false) }
                    document
                } else {
                    StatusBanner(.caution, title: Copy.Export.unavailable)
                }
            }
        }
        .task(id: [patient?.noteVersion ?? 0, signed ? 1 : 0, UInt64(attempt)]) {
            clipboardExpiry = nil
            export = .preparing
            guard signed else {
                sharing = false
                return
            }
            let text = await model.exportNote(for: patientID)
            guard !Task.isCancelled else { return }
            export = text.map(Export.ready) ?? .failed
            if text == nil { AccessibilityNotification.Announcement(Copy.Export.failed).post() }
        }
        .sheet(isPresented: $sharing) {
            if case .ready(let text) = export {
                ShareSheet(text: text)
                    .ignoresSafeArea()
                    .presentationDetents([.medium, .large])
            }
        }
    }

    @ViewBuilder private var document: some View {
        switch export {
        case .preparing:
            ProgressView(Copy.Export.preparing).frame(maxWidth: .infinity)
        case .failed:
            StatusBanner(
                .critical, title: Copy.Export.failed, message: model.errors[.export(patientID)],
                primaryAction: .init(Copy.Common.tryAgain) { attempt += 1 }
            )
        case .ready(let text):
            DocumentReader(text)
        }
    }

    private func copied(until expiry: Date) -> some View {
        VStack(alignment: .leading, spacing: Metrics.Space.md) {
            StatusBanner(.success, title: Copy.Export.copied)
            FactList([
                Fact(
                    Copy.Export.clipboardTag, symbol: .success, tone: .ok,
                    text: Copy.Export.clipboard(until: expiry.formatted(date: .omitted, time: .shortened))
                ),
                Fact(Copy.Export.notSentTag, symbol: .caution, tone: .caution, text: Copy.Export.notSent)
            ])
        }
    }

    private func dock(_ scroll: ScrollViewProxy) -> ActionDock {
        var text: String?
        if case .ready(let ready) = export { text = ready }
        let block = export == .preparing ? Copy.Export.preparing : export == .failed ? Copy.Export.failed : nil
        return ActionDock(
            primary: DockAction(Copy.Action.copyNote, symbol: .copy, isEnabled: text != nil) {
                guard let text else { return }
                clipboardExpiry = NoteClipboard.copy(text)
                // The outcome is above the text, which may be scrolled far past it.
                scroll.scrollTo(Anchor.top, anchor: .top)
                AccessibilityNotification.Announcement(Copy.Export.copied + ". " + Copy.Export.notSent).post()
            },
            secondary: DockAction(Copy.Action.share, symbol: .share, kind: .secondary, isEnabled: text != nil) {
                sharing = true
            },
            caption: block, pinnedCaption: block
        )
    }
}

/// The system share sheet, without its own Copy: that one would put the note on the shared
/// clipboard with no expiry. `ShareLink` can't leave an activity out.
private struct ShareSheet: UIViewControllerRepresentable {
    let text: String

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let sheet = UIActivityViewController(activityItems: [text], applicationActivities: nil)
        sheet.excludedActivityTypes = [.copyToPasteboard]
        return sheet
    }

    func updateUIViewController(_ sheet: UIActivityViewController, context: Context) {}
}

#if DEBUG
@MainActor
private func exportPreview(_ scenario: FixtureDeviceService.Scenario, index: Int) -> some View {
    let model = WorkspaceModel(service: FixtureDeviceService(scenario: scenario))
    return ExportNoteSheet(model: model, patientID: model.snapshot.patients[index].id)
}

#Preview("Signed note") { exportPreview(.signed, index: 2).designRoot() }
#Preview("Signed note, dark") { exportPreview(.signed, index: 2).designRoot(appearance: .dark) }
#Preview("Not signed") { exportPreview(.pendingSignOff, index: 2).designRoot() }
#Preview("Largest text") { exportPreview(.signed, index: 2).designRoot().dynamicTypeSize(.accessibility5) }
#endif
