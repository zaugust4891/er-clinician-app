import SwiftUI

/// A note's clinical phase. Recording and sync status are separate signals.
public struct PhaseBadge: View {
    public enum Variant: Sendable {
        case full
        case compact
    }

    private let phase: NotePhaseToken
    private let variant: Variant
    @Environment(\.dynamicTypeSize) private var size

    public init(_ phase: NotePhaseToken, variant: Variant = .full) {
        self.phase = phase
        self.variant = variant
    }

    public var body: some View {
        Group {
            switch variant {
            case .full:
                // Keep one label across size changes so iOS can track its scaling.
                let layout = size.isAccessibilitySize
                    ? AnyLayout(VStackLayout(spacing: Metrics.Space.xs))
                    : AnyLayout(HStackLayout(spacing: Metrics.Space.xs))
                layout {
                    phase.symbol.image
                    Text(phase.title)
                        .textCase(size.isAccessibilitySize ? nil : .uppercase)
                        .multilineTextAlignment(.center)
                }
                .badgeSurface(phase.tone, style: .soft)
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
