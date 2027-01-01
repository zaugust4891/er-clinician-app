import SwiftUI

/// A finished document as plain text, exactly as it will be pasted: the signed note's export,
/// and derived documents (5.8.5). The dock of the screen around it holds Copy and Share.
///
/// The text can't be selected. The system's own Copy would put it on the shared clipboard, with
/// no expiry and open to the clinician's other devices.
public struct DocumentReader: View {
    private let paragraphs: [String]

    public init(_ text: String) {
        paragraphs = Self.paragraphs(text)
    }

    /// Split at blank lines only, so VoiceOver can move through a long note and no single text
    /// grows without limit. Joining them with a blank line gives back the same characters.
    static func paragraphs(_ text: String) -> [String] {
        text.components(separatedBy: "\n\n")
    }

    public var body: some View {
        Card(.inset) {
            VStack(alignment: .leading, spacing: Metrics.Space.lg) {
                ForEach(Array(paragraphs.enumerated()), id: \.offset) { _, paragraph in
                    Text(verbatim: paragraph)
                        .typeRole(.prose)
                        .foregroundStyle(Palette.Ink.primary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("documentParagraph")
                }
            }
        }
    }
}
