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
        TileLayout(columns: max(1, count)) { content }
    }
}

/// These grids hold at most four tiles. Keep all of them laid out when larger text pushes
/// a row below the viewport, so its size and accessibility frame update with the other rows.
private struct TileLayout: Layout {
    let columns: Int
    private let gap = Metrics.Space.sm

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width: CGFloat
        if let proposed = proposal.width, proposed.isFinite {
            width = proposed
        } else {
            let widest = subviews.map { $0.sizeThatFits(.unspecified).width }.max() ?? 0
            width = CGFloat(columns) * widest + CGFloat(columns - 1) * gap
        }
        let heights = rowHeights(subviews, width: columnWidth(width))
        return CGSize(width: width, height: heights.reduce(0, +) + CGFloat(max(0, heights.count - 1)) * gap)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let width = columnWidth(bounds.width)
        let heights = rowHeights(subviews, width: width)
        var y = bounds.minY
        for (index, tile) in subviews.enumerated() {
            let column = index % columns
            let height = heights[index / columns]
            let x = bounds.minX + CGFloat(column) * (width + gap)
            tile.place(at: CGPoint(x: x, y: y), anchor: .topLeading,
                       proposal: ProposedViewSize(width: width, height: height))
            if column == columns - 1 { y += height + gap }
        }
    }

    private func columnWidth(_ width: CGFloat) -> CGFloat {
        max(0, width - CGFloat(columns - 1) * gap) / CGFloat(columns)
    }

    private func rowHeights(_ tiles: Subviews, width: CGFloat) -> [CGFloat] {
        let proposal = ProposedViewSize(width: width, height: nil)
        return stride(from: 0, to: tiles.count, by: columns).map { start in
            tiles[start..<min(start + columns, tiles.count)].map { $0.sizeThatFits(proposal).height }.max() ?? 0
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
