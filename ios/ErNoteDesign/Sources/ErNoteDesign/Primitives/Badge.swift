import SwiftUI

/// A state tag: a symbol and a short word in one tone. Give every badge that carries a state
/// a symbol, so the state never depends on color. A bare count may go without one.
public struct Badge: View {
    public enum Style: Sendable {
        /// Tinted background, toned text. The default.
        case soft
        /// Solid fill, for the one state on a screen that must not be missed.
        case solid
    }

    private let title: String
    private let symbol: Symbol?
    private let tone: Tone
    private let style: Style

    public init(_ title: String, symbol: Symbol? = nil, tone: Tone = .neutral, style: Style = .soft) {
        self.title = title
        self.symbol = symbol
        self.tone = tone
        self.style = style
    }

    public var body: some View {
        HStack(spacing: Metrics.Space.xs) {
            if let symbol {
                symbol.image.accessibilityHidden(true)
            }
            Text(title)
        }
        .badgeSurface(tone, style: style)
        .accessibilityElement(children: .combine)
    }
}

extension View {
    func badgeSurface(_ tone: Tone, style: Badge.Style) -> some View {
        let shape = RoundedRectangle(cornerRadius: Metrics.Radius.chip, style: .continuous)
        return self
            .typeRole(.label)
            .foregroundStyle(style == .solid ? Palette.Ink.onAccent : tone.text)
            .padding(.horizontal, Metrics.Space.sm)
            .padding(.vertical, Metrics.Space.xs)
            .background(style == .solid ? tone.fill : tone.soft, in: shape)
            .overlay {
                shape.strokeBorder(style == .solid ? Color.clear : tone.border, lineWidth: Metrics.Stroke.hairline)
            }
    }
}
