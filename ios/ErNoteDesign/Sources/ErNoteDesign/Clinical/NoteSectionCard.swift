import SwiftUI

/// One section of the generated note, read-only: its name, its text, and where the text came
/// from. The Overview's "Note so far" and the Note tab use it.
///
/// The text is shown in full. A shortened HPI could hide the one line that changed.
public struct NoteSectionCard: View {
    private let title: String
    private let text: String?
    private let source: String?
    private let placeholder: String

    /// - Parameters:
    ///   - text: The section as generated, or nil when there is none yet.
    ///   - source: The version and the source encounters: "version 4 · from encounters 1–2".
    ///   - placeholder: What is missing and when it arrives. Shown while `text` is nil.
    public init(_ title: String, text: String?, source: String? = nil, placeholder: String = "") {
        self.title = title
        self.text = text
        self.source = source
        self.placeholder = placeholder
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
                        Rectangle()
                            .fill(Palette.Line.hairline)
                            .frame(height: Metrics.Stroke.hairline)
                            .padding(.top, Metrics.Space.xs)
                        Text(verbatim: source)
                            .typeRole(.meta)
                            .foregroundStyle(Palette.Ink.secondary)
                    }
                } else {
                    Text(verbatim: placeholder)
                        .typeRole(.body)
                        .foregroundStyle(Palette.Ink.secondary)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}
