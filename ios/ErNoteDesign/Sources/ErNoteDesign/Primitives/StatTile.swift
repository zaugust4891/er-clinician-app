import SwiftUI

/// Lays `StatTile`s out directly on the screen, not inside a card: two columns, and one
/// column at accessibility text sizes, where two would break labels mid-word.
public struct StatTileGrid<Content: View>: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    private let content: Content

    public init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    public var body: some View {
        let count = typeSize.isAccessibilitySize ? 1 : 2
        LazyVGrid(
            columns: Array(repeating: GridItem(.flexible(), spacing: Metrics.Space.sm), count: count),
            spacing: Metrics.Space.sm
        ) {
            content
        }
    }
}

/// A count with its label: results, medications, diagnoses, unsigned notes.
/// Put tiles in a `StatTileGrid`.
public struct StatTile: View {
    private let label: String
    private let value: String
    private let valueTone: Tone?
    private let detail: String?
    private let detailSymbol: Symbol?
    private let detailTone: Tone?

    /// - Parameters:
    ///   - valueTone: Set when the value itself is a state, such as a disposition that is not set.
    ///   - detailSymbol: Required whenever `detailTone` is set, so the tone is not color alone.
    public init(
        label: String,
        value: String,
        valueTone: Tone? = nil,
        detail: String? = nil,
        detailSymbol: Symbol? = nil,
        detailTone: Tone? = nil
    ) {
        self.label = label
        self.value = value
        self.valueTone = valueTone
        self.detail = detail
        self.detailSymbol = detailSymbol
        self.detailTone = detailTone
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: Metrics.Radius.card, style: .continuous)
        VStack(alignment: .leading, spacing: Metrics.Space.xs) {
            Text(label)
                .typeRole(.label)
                .foregroundStyle(Palette.Ink.secondary)
            Text(value)
                .typeRole(.largeData)
                .foregroundStyle(valueTone?.text ?? Palette.Ink.primary)
            if let detail {
                HStack(alignment: .firstTextBaseline, spacing: Metrics.Space.xs) {
                    if let detailSymbol {
                        detailSymbol.image.accessibilityHidden(true)
                    }
                    Text(detail)
                }
                .typeRole(.meta)
                .foregroundStyle(detailTone?.text ?? Palette.Ink.meta)
            }
        }
        .padding(Metrics.Space.md)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Palette.Surface.card, in: shape)
        .overlay { shape.strokeBorder(Palette.Line.border, lineWidth: Metrics.Stroke.hairline) }
        .accessibilityElement(children: .combine)
    }
}
