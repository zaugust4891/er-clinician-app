import SwiftUI

/// One section of the generated note, read-only: its name, its text, and where the text came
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

    /// - Parameters:
    ///   - text: The section as generated, or nil when there is none yet.
    ///   - source: The version and the source encounters: "version 4 · from encounters 1–2".
    ///   - placeholder: What is missing and when it arrives. Shown while `text` and `progress`
    ///     are nil.
    ///   - progress: Work in flight. It takes the placeholder's place, or follows existing text,
    ///     which it never hides.
    public init(
        _ title: String, text: String?, source: String? = nil, placeholder: String = "", progress: Progress? = nil
    ) {
        self.title = title
        self.text = text
        self.source = source
        self.placeholder = placeholder
        self.progress = progress
    }

    public var body: some View {
        Card {
            VStack(alignment: .leading, spacing: Metrics.Space.sm) {
                Text(verbatim: title)
                    .typeRole(.headline)
                    .foregroundStyle(Palette.Ink.primary)
                    .accessibilityAddTraits(.isHeader)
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
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var hairline: some View {
        Rectangle()
            .fill(Palette.Line.hairline)
            .frame(height: Metrics.Stroke.hairline)
            .padding(.top, Metrics.Space.xs)
    }
}
