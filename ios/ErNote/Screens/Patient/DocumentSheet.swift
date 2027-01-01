import ErNoteDesign
import ErNoteKit
import SwiftUI

/// One separate document made by a saved prompt (5.8.5): what it came from, its exact text, then
/// its own review. Copy and Share wait for that review, as the note's wait for a signature.
struct DocumentSheet: View {
    private enum Anchor { case top, receipt }

    @ObservedObject var model: WorkspaceModel
    let patientID: UUID
    let documentID: UUID
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    /// When iOS clears the copy made here. Nil until one is made.
    @State private var clipboardExpiry: Date?
    @State private var sharing = false

    var body: some View {
        let reader = DocumentReaderPresentation(patientID: patientID, documentID: documentID, in: model.snapshot)
        let row = RosterRow.rows(model.snapshot).first { $0.id == patientID }
        ScrollViewReader { scroll in
            SheetScaffold(
                title: row.map { Copy.Document.readerTitle($0.label) } ?? Copy.Document.title,
                dock: reader.notice == nil ? dock(reader) : nil,
                close: .done,
                onCancel: { dismiss() }, banner: { LiveStrip(model: model) }
            ) {
                VStack(alignment: .leading, spacing: Metrics.Space.md) {
                    header(reader.document, row)
                    Text(Copy.Document.unchanged)
                        .typeRole(.body)
                        .foregroundStyle(Palette.Ink.primary)
                    if let document = reader.document { states(document) }
                }
                .id(Anchor.top)
                if let notice = reader.notice { StatusBanner(.caution, title: notice) }
                if let clipboardExpiry {
                    CopyReceipt(
                        title: Copy.Document.copyDone,
                        clipboard: Copy.Document.clipboard(until: clipboardExpiry.formatted(date: .omitted, time: .shortened))
                    )
                    .id(Anchor.receipt)
                }
                ActionErrors(model: model, actions: [.exportDocument(patientID)])
                if let text = reader.document?.text { DocumentReader(text) }
                // After the text, so that marking it follows reading it.
                ActionErrors(model: model, actions: [.reviewDocument(patientID)])
                if reader.canReview {
                    ActionButton(Copy.Document.review, symbol: .success, kind: .secondary) {
                        Task { await model.reviewDocument(documentID, for: patientID) }
                    }
                }
            }
            .onChange(of: clipboardExpiry) {
                // At accessibility sizes the header alone can fill the visible sheet.
                scroll.scrollTo(typeSize.isAccessibilitySize ? Anchor.receipt : Anchor.top, anchor: .top)
            }
        }
        .onChange(of: reader.isReviewed) { _, reviewed in
            if reviewed { AccessibilityNotification.Announcement(Copy.Document.reviewDone).post() }
        }
        .onChange(of: reader.notice) { _, notice in
            guard let notice else { return }
            sharing = false
            AccessibilityNotification.Announcement(notice).post()
        }
        .sheet(isPresented: $sharing) {
            if let text = reader.exportText {
                ShareSheet(text: text) {
                    Task { await model.recordExport(.shared, of: documentID, for: patientID) }
                }
                .ignoresSafeArea()
                .presentationDetents([.medium, .large])
            }
        }
    }

    private func header(_ document: DocumentPresentation?, _ row: RosterRow?) -> some View {
        VStack(alignment: .leading, spacing: Metrics.Space.xs) {
            if let document {
                Text(verbatim: document.title)
                    .typeRole(.title)
                    .foregroundStyle(Palette.Ink.primary)
                    .accessibilityAddTraits(.isHeader)
            }
            if let row {
                Text(verbatim: row.label + " · " + row.complaint)
                    .typeRole(.body)
                    .foregroundStyle(Palette.Ink.secondary)
            }
            if let document {
                Text(verbatim: document.source)
                    .typeRole(.meta)
                    .foregroundStyle(Palette.Ink.secondary)
            }
        }
    }

    private func states(_ document: DocumentPresentation) -> some View {
        VStack(alignment: .leading, spacing: Metrics.Space.sm) {
            ForEach([document.review, document.export].compactMap { $0 }, id: \.title) { state in
                Label { Text(state.title) } icon: { state.symbol.image }
                    .typeRole(.headline)
                    .foregroundStyle(state.tone.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func dock(_ reader: DocumentReaderPresentation) -> ActionDock {
        let text = reader.exportText
        let block = text == nil ? Copy.Document.reviewFirst : nil
        return ActionDock(
            primary: DockAction(Copy.Document.copy, symbol: .copy, isEnabled: text != nil) {
                guard let text else { return }
                // The receipt is about the clipboard, so it stays even if recording the copy fails.
                clipboardExpiry = NoteClipboard.copy(text)
                AccessibilityNotification.Announcement(Copy.Document.copyDone + ". " + Copy.Export.notSent).post()
                Task { await model.recordExport(.copied, of: documentID, for: patientID) }
            },
            secondary: DockAction(Copy.Action.share, symbol: .share, kind: .secondary, isEnabled: text != nil) {
                sharing = true
            },
            // At accessibility sizes the full reason would cover the document it asks to read.
            caption: block, pinnedCaption: block == nil ? nil : Copy.Document.unreviewed
        )
    }
}

#if DEBUG
@MainActor
private func documentPreview(_ change: @escaping (WorkspaceModel, UUID, UUID) async -> Void = { _, _, _ in }) -> some View {
    let model = WorkspaceModel(service: FixtureDeviceService(scenario: .derivedDocumentReady))
    let patient = model.snapshot.patients[4]
    let document = patient.derivedDocuments[0].id
    return DocumentSheet(model: model, patientID: patient.id, documentID: document)
        .task { await change(model, patient.id, document) }
}

#Preview("Not reviewed") { documentPreview().designRoot() }
#Preview("Shared, dark") {
    documentPreview { model, patient, document in
        await model.reviewDocument(document, for: patient)
        await model.recordExport(.shared, of: document, for: patient)
    }.designRoot(appearance: .dark)
}
#Preview("Gone") {
    let model = WorkspaceModel(service: FixtureDeviceService(scenario: .derivedDocumentReady))
    DocumentSheet(model: model, patientID: model.snapshot.patients[4].id, documentID: UUID()).designRoot()
}
#Preview("Largest text") { documentPreview().designRoot().dynamicTypeSize(.accessibility5) }
#endif
