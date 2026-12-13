import SwiftUI

/// A bordered block on the card surface. Cards sit on the screen; never put a card in a card.
public struct Card<Content: View>: View {
    public enum Emphasis: Sendable {
        case standard
        /// The item under attention, such as the active patient. A 2 pt accent border; the
        /// content must also say so in words, because a border color is not a label.
        case active
        /// A quiet well for raw or quoted text.
        case inset
    }

    private let emphasis: Emphasis
    private let padding: CGFloat
    private let content: Content

    public init(
        _ emphasis: Emphasis = .standard,
        padding: CGFloat = Metrics.Space.lg,
        @ViewBuilder content: () -> Content
    ) {
        self.emphasis = emphasis
        self.padding = padding
        self.content = content()
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: Metrics.Radius.card, style: .continuous)
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(emphasis == .inset ? Palette.Surface.inset : Palette.Surface.card, in: shape)
            .overlay {
                shape.strokeBorder(
                    emphasis == .active ? Palette.Accent.fill : Palette.Line.border,
                    lineWidth: emphasis == .active ? Metrics.Stroke.emphasis : Metrics.Stroke.hairline
                )
            }
    }
}
