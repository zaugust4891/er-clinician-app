import SwiftUI

/// Lays `StatTile`s out directly on the screen, with fewer columns at larger text sizes.
public struct StatTileGrid<Content: View>: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    private let columns: Int
    private let content: Content

    public init(columns: Int = 2, @ViewBuilder content: () -> Content) {
        self.columns = columns
        self.content = content()
    }

    public var body: some View {
        let count = typeSize.isAccessibilitySize ? 1 : typeSize > .large ? min(columns, 2) : columns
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
    private let labelRole: TypeRole
    private let fitsLabelBesideValue: Bool

    /// - Parameters:
    ///   - valueTone: Set when the value itself is a state, such as a disposition that is not set.
    ///   - detailSymbol: Required whenever `detailTone` is set, so the tone is not color alone.
    public init(
        label: String,
        value: String,
        valueTone: Tone? = nil,
        detail: String? = nil,
        detailSymbol: Symbol? = nil,
        detailTone: Tone? = nil,
        labelRole: TypeRole = .label,
        fitsLabelBesideValue: Bool = false
    ) {
        self.label = label
        self.value = value
        self.valueTone = valueTone
        self.detail = detail
        self.detailSymbol = detailSymbol
        self.detailTone = detailTone
        self.labelRole = labelRole
        self.fitsLabelBesideValue = fitsLabelBesideValue
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: Metrics.Radius.card, style: .continuous)
        VStack(alignment: .leading, spacing: Metrics.Space.xs) {
            if fitsLabelBesideValue {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline) {
                        labelText.fixedSize(horizontal: true, vertical: false)
                        Spacer(minLength: Metrics.Space.sm)
                        valueText.fixedSize(horizontal: true, vertical: false)
                    }
                    stackedCount
                }
            } else {
                stackedCount
            }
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

    private var labelText: some View {
        Text(label).typeRole(labelRole).foregroundStyle(Palette.Ink.secondary)
    }

    private var valueText: some View {
        Text(value).typeRole(.largeData).foregroundStyle(valueTone?.text ?? Palette.Ink.primary)
    }

    private var stackedCount: some View {
        VStack(alignment: .leading, spacing: Metrics.Space.xs) {
            labelText
            valueText
        }
    }
}
