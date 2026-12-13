import SwiftUI

/// What a screen shows before it has content. It says what will appear here and offers the
/// action that fills it.
public struct EmptyState: View {
    private let symbol: Symbol
    private let title: String
    private let message: String
    private let actionTitle: String?
    private let action: (() -> Void)?

    public init(
        symbol: Symbol = .empty,
        title: String,
        message: String,
        actionTitle: String? = nil,
        action: (() -> Void)? = nil
    ) {
        self.symbol = symbol
        self.title = title
        self.message = message
        self.actionTitle = actionTitle
        self.action = action
    }

    public var body: some View {
        VStack(spacing: Metrics.Space.md) {
            symbol.image
                .font(TypeRole.largeData.font)
                .foregroundStyle(Palette.Ink.meta)
                .accessibilityHidden(true)
            VStack(spacing: Metrics.Space.xs) {
                Text(title)
                    .typeRole(.title)
                    .foregroundStyle(Palette.Ink.primary)
                Text(message)
                    .typeRole(.body)
                    .foregroundStyle(Palette.Ink.secondary)
            }
            .multilineTextAlignment(.center)
            .accessibilityElement(children: .combine)
            if let actionTitle, let action {
                ActionButton(actionTitle, kind: .secondary, fillsWidth: false, action: action)
                    .padding(.top, Metrics.Space.xs)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Metrics.Space.xxl)
    }
}
