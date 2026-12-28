#if os(iOS)
import SwiftUI

/// One section of the note: its name, its text, and where the text came
/// from. The Overview's "Note so far" and the Note tab use it.
///
/// The text is shown in full. A shortened HPI could hide the one line that changed.
public struct NoteSectionCard: View {
    /// Work on this section that has not reached the note: its steps, what it means for the
    /// clinician, and when it was asked for. The MDM request uses it (5.7.2).
    public struct Progress: Equatable {
        public let stages: [PipelineStage]
        public let message: String
        public let detail: String?

        public init(_ stages: [PipelineStage], message: String, detail: String? = nil) {
            self.stages = stages
            self.message = message
            self.detail = detail
        }
    }

    private let title: String
    private let text: String?
    private let source: String?
    private let placeholder: String
    private let progress: Progress?
    private let onEdit: (() -> Void)?
    private let isExpanded: Binding<Bool>?

    /// - Parameters:
    ///   - text: The section as generated, or nil when there is none yet.
    ///   - source: The version and the source encounters: "version 4 · from encounters 1–2".
    ///   - placeholder: What is missing and when it arrives. Shown while `text` and `progress`
    ///     are nil.
    ///   - progress: Work in flight. It takes the placeholder's place, or follows existing text,
    ///     which it never hides.
    ///   - isExpanded: During review the sheet chooses which single section is open.
    public init(
        _ title: String, text: String?, source: String? = nil, placeholder: String = "", progress: Progress? = nil,
        isExpanded: Binding<Bool>? = nil, onEdit: (() -> Void)? = nil
    ) {
        self.title = title
        self.text = text
        self.source = source
        self.placeholder = placeholder
        self.progress = progress
        self.isExpanded = isExpanded
        self.onEdit = onEdit
    }

    public var body: some View {
        Card(padding: isExpanded == nil ? Metrics.Space.lg : Metrics.Space.sm) {
            if let isExpanded {
                DisclosureGroup(isExpanded: isExpanded) {
                    details.padding(.bottom, Metrics.Space.sm)
                } label: {
                    heading
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, minHeight: Metrics.Control.minimum, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .padding(.horizontal, Metrics.Space.sm)
            } else {
                VStack(alignment: .leading, spacing: Metrics.Space.sm) {
                    heading
                    details
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var heading: some View {
        Text(verbatim: title)
            .typeRole(.headline)
            .foregroundStyle(Palette.Ink.primary)
            .accessibilityAddTraits(.isHeader)
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: Metrics.Space.sm) {
            if let text {
                Text(verbatim: text)
                    .typeRole(.prose)
                    .foregroundStyle(Palette.Ink.primary)
                if let source {
                    hairline
                    Text(verbatim: source)
                        .typeRole(.meta)
                        .foregroundStyle(Palette.Ink.secondary)
                }
            }
            if let progress {
                if text != nil { hairline }
                PipelineMeter(progress.stages)
                    .padding(.vertical, Metrics.Space.xs)
                Text(verbatim: progress.message)
                    .typeRole(.body)
                    .foregroundStyle(Palette.Ink.primary)
                if let detail = progress.detail {
                    Text(verbatim: detail)
                        .typeRole(.meta)
                        .foregroundStyle(Palette.Ink.secondary)
                }
            } else if text == nil {
                Text(verbatim: placeholder)
                    .typeRole(.body)
                    .foregroundStyle(Palette.Ink.secondary)
            }
            if let onEdit {
                ActionButton(Copy.Note.edit(title), kind: .text, size: .compact, action: onEdit)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var hairline: some View {
        Rectangle()
            .fill(Palette.Line.hairline)
            .frame(height: Metrics.Stroke.hairline)
            .padding(.top, Metrics.Space.xs)
    }
}
#endif
