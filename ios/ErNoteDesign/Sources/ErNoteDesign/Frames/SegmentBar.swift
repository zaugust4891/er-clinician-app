import SwiftUI

/// One segment of a `SegmentBar`.
public struct SegmentItem<ID: Hashable>: Identifiable {
    public let id: ID
    public let title: String
    /// An optional count after the title, such as the number of chart items.
    public let count: Int?
    public let resultUpdate: ResultUpdateToken?

    public init(_ id: ID, title: String, count: Int? = nil, resultUpdate: ResultUpdateToken? = nil) {
        self.id = id
        self.title = title
        self.count = count
        self.resultUpdate = resultUpdate
    }
}

/// Switches between views of the same thing. `underline` is the workspace tabs;
/// `chip` is the board filters. Selection is shown by shape (a bar, a heavier outline) as
/// well as color.
public struct SegmentBar<ID: Hashable>: View {
    public enum Style: Sendable {
        case underline, chip
    }

    @Environment(\.dynamicTypeSize) private var typeSize
    private let items: [SegmentItem<ID>]
    @Binding private var selection: ID
    private let style: Style

    public init(_ items: [SegmentItem<ID>], selection: Binding<ID>, style: Style = .underline) {
        self.items = items
        _selection = selection
        self.style = style
    }

    public var body: some View {
        switch style {
        case .underline: underline
        case .chip: chips
        }
    }

    // MARK: Underline

    /// At accessibility sizes the segments stack, each a full row, so none is hidden off the
    /// edge. The selection bar moves to the leading edge.
    @ViewBuilder
    private var underline: some View {
        Group {
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(items) { item in underlineSegment(item, stacked: true) }
                }
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 0) {
                        ForEach(items) { item in
                            underlineSegment(item, stacked: false).frame(maxWidth: .infinity)
                        }
                    }
                    // Still too wide at a large standard size: scroll, with the last segment
                    // cut at the edge as the cue that there is more.
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: Metrics.Space.sm) {
                            ForEach(items) { item in underlineSegment(item, stacked: false) }
                        }
                    }
                }
            }
        }
        .background(alignment: .bottom) {
            Rectangle().fill(Palette.Line.hairline).frame(height: Metrics.Stroke.hairline)
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isTabBar)
    }

    private func underlineSegment(_ item: SegmentItem<ID>, stacked: Bool) -> some View {
        let isSelected = item.id == selection
        let bar = Rectangle().fill(isSelected ? Palette.Accent.fill : Color.clear)
        return Button {
            selection = item.id
        } label: {
            label(item, isSelected: isSelected, wraps: stacked)
                .padding(.horizontal, Metrics.Space.md)
                .frame(maxWidth: .infinity, minHeight: Metrics.Control.minimum, alignment: stacked ? .leading : .center)
                .overlay(alignment: stacked ? .leading : .bottom) {
                    if stacked {
                        bar.frame(width: Metrics.Stroke.emphasis * 2)
                    } else {
                        bar.frame(height: Metrics.Stroke.emphasis)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    // MARK: Chips

    @ViewBuilder
    private var chips: some View {
        Group {
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: Metrics.Space.sm) {
                    ForEach(items) { item in chip(item) }
                }
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: Metrics.Space.sm) {
                        ForEach(items) { item in chip(item) }
                    }
                    .padding(.vertical, Metrics.Space.hair)
                }
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func chip(_ item: SegmentItem<ID>) -> some View {
        let isSelected = item.id == selection
        let shape = RoundedRectangle(cornerRadius: Metrics.Radius.control, style: .continuous)
        return Button {
            selection = item.id
        } label: {
            label(item, isSelected: isSelected, wraps: typeSize.isAccessibilitySize)
                .padding(.horizontal, Metrics.Space.md)
                .frame(minHeight: Metrics.Control.minimum)
                .background(isSelected ? Palette.Accent.soft : Palette.Surface.card, in: shape)
                .overlay {
                    shape.strokeBorder(
                        isSelected ? Palette.Accent.fill : Palette.Line.strong,
                        lineWidth: isSelected ? Metrics.Stroke.emphasis : Metrics.Stroke.hairline
                    )
                }
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func label(_ item: SegmentItem<ID>, isSelected: Bool, wraps: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Metrics.Space.xs) {
            Text(item.title)
                .typeRole(.label)
            if let count = item.count {
                Text(count, format: .number)
                    .typeRole(.meta)
            }
            if let update = item.resultUpdate {
                update.symbol.image
                    .badgeSurface(.caution, style: .soft)
                    .accessibilityLabel(Text(verbatim: update.title))
            }
        }
        .foregroundStyle(isSelected ? Palette.Ink.primary : Palette.Ink.secondary)
        .fixedSize(horizontal: !wraps, vertical: false)
    }
}
