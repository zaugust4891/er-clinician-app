import SwiftUI

/// The time shown in the gutter of a `TimelineList` row.
public struct TimelineStamp: Sendable {
    /// The clock time, already formatted: "00:41".
    public let time: String
    /// An optional second line, such as a duration: "5m 11s".
    public let detail: String?

    public init(_ time: String, detail: String? = nil) {
        self.time = time
        self.detail = detail
    }
}

/// A time gutter beside any row. It wraps other rows (encounters, results); it is not a row
/// of its own. Pass items newest first or oldest first; the list keeps the order it is given.
public struct TimelineList<Item: Identifiable, Row: View>: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    /// Wide enough for "11:58 PM" on one line.
    @ScaledMetric(relativeTo: .callout) private var gutter: CGFloat = 80
    private let items: [Item]
    private let stamp: (Item) -> TimelineStamp
    private let row: (Item) -> Row

    public init(
        _ items: [Item],
        stamp: @escaping (Item) -> TimelineStamp,
        @ViewBuilder row: @escaping (Item) -> Row
    ) {
        self.items = items
        self.stamp = stamp
        self.row = row
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                if index > 0 {
                    Rectangle().fill(Palette.Line.hairline).frame(height: Metrics.Stroke.hairline)
                }
                entry(item).padding(.vertical, Metrics.Space.md)
            }
        }
    }

    @ViewBuilder
    private func entry(_ item: Item) -> some View {
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: Metrics.Space.sm) {
                stampView(stamp(item))
                row(item)
            }
        } else {
            HStack(alignment: .top, spacing: Metrics.Space.md) {
                stampView(stamp(item))
                    .frame(width: gutter, alignment: .leading)
                Rectangle()
                    .fill(Palette.Line.border)
                    .frame(width: Metrics.Stroke.hairline)
                row(item)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func stampView(_ stamp: TimelineStamp) -> some View {
        VStack(alignment: .leading, spacing: Metrics.Space.hair) {
            Text(stamp.time)
                .typeRole(.data)
                .foregroundStyle(Palette.Ink.primary)
            if let detail = stamp.detail {
                Text(detail)
                    .typeRole(.meta)
                    .foregroundStyle(Palette.Ink.meta)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
