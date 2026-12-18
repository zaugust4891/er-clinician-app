import SwiftUI

/// One banner for every notice: offline, draft not reviewed, recording another patient,
/// microphone denied, note signed. It states what is true, with counts, and offers at most
/// two actions.
public struct StatusBanner: View {
    public enum Kind: String, CaseIterable, Sendable {
        case info, caution, critical, success
        /// Audio is being recorded right now. The only kind that moves.
        case live

        var tone: Tone {
            switch self {
            case .info: .info
            case .caution: .caution
            case .critical, .live: .live
            case .success: .ok
            }
        }

        var symbol: Symbol? {
            switch self {
            case .info: .info
            case .caution: .caution
            case .critical: .critical
            case .success: .success
            case .live: nil
            }
        }
    }

    public enum Placement: Sendable {
        /// A rounded block in the content.
        case inline
        /// Edge to edge under the navigation bar.
        case pinned
    }

    public struct Action {
        let title: String
        let isEnabled: Bool
        let isWorking: Bool
        let action: () -> Void

        public init(_ title: String, isEnabled: Bool = true, isWorking: Bool = false, action: @escaping () -> Void) {
            self.title = title
            self.isEnabled = isEnabled
            self.isWorking = isWorking
            self.action = action
        }
    }

    private let kind: Kind
    private let title: String
    private let compactTitle: String?
    private let message: String?
    private let detail: String?
    private let placement: Placement
    private let primaryAction: Action?
    private let secondaryAction: Action?

    public init(
        _ kind: Kind,
        title: String,
        compactTitle: String? = nil,
        message: String? = nil,
        detail: String? = nil,
        placement: Placement = .inline,
        primaryAction: Action? = nil,
        secondaryAction: Action? = nil
    ) {
        self.kind = kind
        self.title = title
        self.compactTitle = compactTitle
        self.message = message
        self.detail = detail
        self.placement = placement
        self.primaryAction = primaryAction
        self.secondaryAction = secondaryAction
    }

    @Environment(\.dynamicTypeSize) private var typeSize

    /// A pinned banner sits over every screen of content. At accessibility sizes it keeps to
    /// its title on one line; the message and detail are still spoken.
    private var isCondensed: Bool {
        placement == .pinned && typeSize.isAccessibilitySize
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: Metrics.Space.md) {
            HStack(alignment: .firstTextBaseline, spacing: Metrics.Space.md) {
                mark
                VStack(alignment: .leading, spacing: Metrics.Space.xs) {
                    Text(isCondensed ? (compactTitle ?? title) : title)
                        .typeRole(.headline)
                        .foregroundStyle(Palette.Ink.primary)
                        .lineLimit(isCondensed ? 1 : nil)
                        .minimumScaleFactor(isCondensed ? 0.5 : 1)
                    if let message, !isCondensed {
                        Text(message)
                            .typeRole(.body)
                            .foregroundStyle(Palette.Ink.secondary)
                    }
                    if let detail, !isCondensed {
                        Text(detail)
                            .typeRole(.meta)
                            .foregroundStyle(Palette.Ink.meta)
                    }
                }
            }
            // One element, read as "Caution. Draft not reviewed. …". The kind is spoken
            // because a VoiceOver user cannot see the symbol or the tone.
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spokenText)

            if primaryAction != nil || secondaryAction != nil {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: Metrics.Space.sm) { actionButtons(stacked: false) }
                    VStack(alignment: .leading, spacing: Metrics.Space.sm) { actionButtons(stacked: true) }
                }
            }
        }
        .padding(isCondensed ? Metrics.Space.md : Metrics.Space.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(background)
    }

    /// Only recording gets the tinted red field: nothing looks live unless it is. A critical
    /// notice keeps the red symbol and border on the card surface.
    private var fill: Color {
        kind == .critical ? Palette.Surface.card : kind.tone.soft
    }

    private var borderWidth: CGFloat {
        kind == .critical ? Metrics.Stroke.emphasis : Metrics.Stroke.hairline
    }

    /// On the card surface the soft border would fade out, so critical uses the full red.
    private var borderColor: Color {
        kind == .critical ? kind.tone.fill : kind.tone.border
    }

    private var spokenText: String {
        [Copy.statusLabel(kind), title, message, detail]
            .compactMap { $0 }
            .joined(separator: ". ")
    }

    @ViewBuilder
    private var mark: some View {
        if let symbol = kind.symbol {
            symbol.image
                .font(TypeRole.headline.font)
                .foregroundStyle(kind.tone.text)
        } else {
            RecordingPulse(color: kind.tone.fill)
        }
    }

    @ViewBuilder
    private func actionButtons(stacked: Bool) -> some View {
        if let primaryAction { button(primaryAction, fillsWidth: stacked) }
        if let secondaryAction { button(secondaryAction, fillsWidth: stacked) }
    }

    private func button(_ item: Action, fillsWidth: Bool) -> some View {
        ActionButton(
            item.title, kind: .secondary, size: .compact, isWorking: item.isWorking,
            fillsWidth: fillsWidth, action: item.action
        )
        .disabled(!item.isEnabled)
    }

    @ViewBuilder
    private var background: some View {
        switch placement {
        case .inline:
            let shape = RoundedRectangle(cornerRadius: Metrics.Radius.card, style: .continuous)
            shape.fill(fill)
                .overlay { shape.strokeBorder(borderColor, lineWidth: borderWidth) }
        case .pinned:
            fill
                .overlay(alignment: .bottom) {
                    Rectangle().fill(borderColor).frame(height: borderWidth)
                }
        }
    }
}
