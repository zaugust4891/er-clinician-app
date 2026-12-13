import SwiftUI

/// One line of a `FactList`: a short tag and what it applies to.
public struct Fact: Identifiable, Sendable {
    public let tag: String
    public let symbol: Symbol?
    public let tone: Tone
    public let text: String

    public var id: String { tag + "\u{1F}" + text }

    public init(_ tag: String, symbol: Symbol? = nil, tone: Tone = .neutral, text: String) {
        self.tag = tag
        self.symbol = symbol
        self.tone = tone
        self.text = text
    }
}

/// A plain list of what still works and what does not, in place of a generic error:
/// "Saved: 4 minutes of audio", "Lost: the last 6 seconds".
public struct FactList: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    private let facts: [Fact]

    public init(_ facts: [Fact]) {
        self.facts = facts
    }

    public var body: some View {
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: Metrics.Space.md) {
                ForEach(facts) { fact in
                    VStack(alignment: .leading, spacing: Metrics.Space.xs) {
                        Badge(fact.tag, symbol: fact.symbol, tone: fact.tone)
                        factText(fact)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        } else {
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: Metrics.Space.md, verticalSpacing: Metrics.Space.md) {
                ForEach(facts) { fact in
                    GridRow {
                        Badge(fact.tag, symbol: fact.symbol, tone: fact.tone)
                        factText(fact)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    private func factText(_ fact: Fact) -> some View {
        Text(fact.text)
            .typeRole(.body)
            .foregroundStyle(Palette.Ink.primary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
