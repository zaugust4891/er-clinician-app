import SwiftUI

/// The one button. Four kinds and three heights; every screen uses these and nothing else.
///
/// A disabled button must have its reason on screen beside it (`ActionDock` has a caption for
/// this). While `isWorking` is true the button keeps its look, shows a spinner and ignores taps.
public struct ActionButton: View {
    public enum Kind: Sendable {
        /// The single most important action on a screen.
        case primary
        case secondary
        /// A low-emphasis action with no outline.
        case text
        /// Record and Pause: the controls for the microphone.
        case live
    }

    public enum Size: Sendable {
        /// 44 pt: inside banners and rows.
        case compact
        /// 52 pt: primary actions.
        case regular
        /// 60 pt: Record and Pause.
        case hero

        var minHeight: CGFloat {
            switch self {
            case .compact: Metrics.Control.minimum
            case .regular: Metrics.Control.primary
            case .hero: Metrics.Control.hero
            }
        }
    }

    private let title: String
    private let symbol: Symbol?
    private let kind: Kind
    private let size: Size
    private let isWorking: Bool
    private let fillsWidth: Bool
    private let usesSentenceCase: Bool
    private let action: () -> Void

    /// - Parameter fillsWidth: nil means full width, except for the `text` kind, which hugs its title.
    public init(
        _ title: String,
        symbol: Symbol? = nil,
        kind: Kind = .primary,
        size: Size = .regular,
        isWorking: Bool = false,
        fillsWidth: Bool? = nil,
        usesSentenceCase: Bool = false,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.symbol = symbol
        self.kind = kind
        self.size = size
        self.isWorking = isWorking
        self.fillsWidth = fillsWidth ?? (kind != .text)
        self.usesSentenceCase = usesSentenceCase
        self.action = action
    }

    public var body: some View {
        Button {
            if !isWorking { action() }
        } label: {
            HStack(spacing: Metrics.Space.sm) {
                if isWorking {
                    ProgressView().controlSize(.small)
                } else if let symbol {
                    symbol.image.accessibilityHidden(true)
                }
                Group {
                    if usesSentenceCase { Text(title).textCase(nil) }
                    else { Text(title) }
                }
                .multilineTextAlignment(.center)
            }
            .frame(maxWidth: fillsWidth ? .infinity : nil)
        }
        .buttonStyle(ActionButtonStyle(kind: kind, size: size))
        .accessibilityValue(isWorking ? Copy.Common.working : "")
    }
}

private struct ActionButtonStyle: ButtonStyle {
    let kind: ActionButton.Kind
    let size: ActionButton.Size

    func makeBody(configuration: Configuration) -> some View {
        ActionButtonBody(configuration: configuration, kind: kind, size: size)
    }
}

private struct ActionButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let kind: ActionButton.Kind
    let size: ActionButton.Size
    @Environment(\.isEnabled) private var isEnabled
    @ReducedMotion private var reduceMotion

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: Metrics.Radius.control, style: .continuous)
    }

    var body: some View {
        configuration.label
            .typeRole(.button)
            .foregroundStyle(foreground)
            .tint(foreground)
            .padding(.horizontal, Metrics.Space.lg)
            .padding(.vertical, Metrics.Space.sm)
            .frame(minHeight: size.minHeight)
            .background(background, in: shape)
            .overlay { shape.strokeBorder(border, lineWidth: Metrics.Stroke.hairline) }
            .contentShape(shape)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
            .animation(Motion.animation(.instant, reduceMotion: reduceMotion), value: configuration.isPressed)
    }

    private var foreground: Color {
        guard isEnabled else { return Palette.Ink.disabled }
        switch kind {
        case .primary, .live: return Palette.Ink.onAccent
        case .secondary: return Palette.Ink.primary
        case .text: return Palette.Accent.text
        }
    }

    private var background: Color {
        guard isEnabled else { return kind == .text ? .clear : Palette.Surface.inset }
        let pressed = configuration.isPressed
        switch kind {
        case .primary: return pressed ? Palette.Accent.pressed : Palette.Accent.fill
        case .live: return pressed ? ColorAsset.livePressed.color : Tone.live.fill
        case .secondary: return pressed ? Palette.Surface.selected : Palette.Surface.card
        case .text: return pressed ? Palette.Surface.selected : .clear
        }
    }

    private var border: Color {
        switch kind {
        case .secondary: isEnabled ? Palette.Line.strong : Palette.Line.border
        case .primary, .live: isEnabled ? .clear : Palette.Line.border
        case .text: .clear
        }
    }
}
