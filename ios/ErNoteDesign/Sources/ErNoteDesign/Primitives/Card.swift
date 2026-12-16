import SwiftUI

/// A bordered block on the card surface. Cards sit on the screen; never put a card in a card.
public struct Card<Content: View>: View {
    public enum Emphasis: Sendable {
        case standard
        /// The item under attention, such as the active patient. A 2 pt accent border; the
        /// content must also say so in words, because a border color is not a label.
        case active
        /// The chosen one of several cards: the selected fill and the accent border, as in
        /// `ChoiceRow`. The content must also show a checkmark.
        case selected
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

    private var fill: Color {
        switch emphasis {
        case .standard, .active: Palette.Surface.card
        case .selected: Palette.Surface.selected
        case .inset: Palette.Surface.inset
        }
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: Metrics.Radius.card, style: .continuous)
        let accented = emphasis == .active || emphasis == .selected
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(fill, in: shape)
            .overlay {
                shape.strokeBorder(
                    accented ? Palette.Accent.fill : Palette.Line.border,
                    lineWidth: accented ? Metrics.Stroke.emphasis : Metrics.Stroke.hairline
                )
            }
    }
}
