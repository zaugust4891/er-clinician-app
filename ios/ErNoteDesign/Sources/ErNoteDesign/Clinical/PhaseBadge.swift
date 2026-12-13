import SwiftUI

/// A note's clinical phase. Recording and sync status are separate signals.
public struct PhaseBadge: View {
    public enum Variant: Sendable {
        case full
        case compact
    }

    private let phase: NotePhaseToken
    private let variant: Variant

    public init(_ phase: NotePhaseToken, variant: Variant = .full) {
        self.phase = phase
        self.variant = variant
    }

    public var body: some View {
        Group {
            switch variant {
            case .full:
                ViewThatFits(in: .horizontal) {
                    Badge(phase.title, symbol: phase.symbol, tone: phase.tone)
                    // Give long names the full width before breaking a word.
                    VStack(spacing: Metrics.Space.xs) {
                        phase.symbol.image
                        Text(phase.title)
                            .textCase(nil)
                            .multilineTextAlignment(.center)
                    }
                    .badgeSurface(phase.tone, style: .soft)
                }
                .fixedSize(horizontal: false, vertical: true)
            case .compact:
                phase.symbol.image
                    .frame(minWidth: Metrics.Space.xl)
                    .badgeSurface(phase.tone, style: .soft)
                    .fixedSize()
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(phase.title))
    }
}
