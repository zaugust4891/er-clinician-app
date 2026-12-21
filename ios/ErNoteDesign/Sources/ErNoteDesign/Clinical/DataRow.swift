import SwiftUI

/// One chart entry: its kind, what it says, the measured value when there is one, when it was
/// taken, the flag the core set, and what is known about its source and freshness.
///
/// Display only. The Overview's change feed draws it beside a `TimelineList` gutter that already
/// carries the time, so it passes no `time`. The Chart data tab passes everything it has.
/// No vertical `fixedSize`: it kept the accessibility audit's text-size sweep from seeing the
/// screen resize.
public struct DataRow: View {
    private let category: DataCategoryToken
    private let text: String
    private let value: String?
    private let unit: String?
    private let detail: String?
    private let time: String?
    private let flag: DataFlagToken?
    private let badges: [DataBadgeToken]

    /// - Parameters:
    ///   - text: The entry as recorded, or its name when `value` is given. It is never shortened.
    ///   - value: The measured figure exactly as the core formatted it. Nil draws no value column.
    ///   - unit: Drawn after the value. Ignored without one.
    ///   - detail: One supporting line, such as where pasted context came from.
    ///   - time: When it was taken, already formatted. Nil draws nothing: no time is guessed.
    ///   - flag: Nil when the core set no flag. That is not the same as normal, and draws nothing.
    ///   - badges: Drawn in the token's own order, once each, whatever order they are passed in.
    public init(
        category: DataCategoryToken, text: String, value: String? = nil, unit: String? = nil,
        detail: String? = nil, time: String? = nil, flag: DataFlagToken? = nil, badges: [DataBadgeToken] = []
    ) {
        self.category = category
        self.text = text
        self.value = value
        self.unit = value == nil ? nil : unit
        self.detail = detail
        self.time = time
        self.flag = flag
        self.badges = DataBadgeToken.allCases.filter(badges.contains)
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: Metrics.Space.xs) {
            if let flag {
                RowPair {
                    categoryLabel
                    RowBadge(flag.title, symbol: flag.symbol, tone: flag.tone, style: flag.style)
                }
            } else {
                categoryLabel
            }
            if let value {
                RowPair {
                    entry
                    reading(value)
                }
            } else {
                entry
            }
            if let detail {
                Text(verbatim: detail)
                    .typeRole(.meta)
                    .foregroundStyle(Palette.Ink.secondary)
            }
            if !badges.isEmpty {
                FlowLayout(spacing: Metrics.Space.xs) {
                    ForEach(badges, id: \.self) { badge in
                        if badge.tone == .neutral {
                            quietBadge(badge)
                        } else {
                            RowBadge(badge.title, symbol: badge.symbol, tone: badge.tone)
                        }
                    }
                }
                .padding(.top, Metrics.Space.hair)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: spokenLabel))
    }

    /// The kind of entry, and when it was taken. The time stays in the metadata line so the flag
    /// keeps the trailing edge above the value it qualifies.
    private var categoryLabel: some View {
        HStack(alignment: .firstTextBaseline, spacing: Metrics.Space.xs) {
            category.symbol.image
            Text(verbatim: category.title)
            if let time {
                Text(verbatim: "·")
                Text(verbatim: time)
            }
        }
        .typeRole(.meta)
        .foregroundStyle(Palette.Ink.secondary)
    }

    private var entry: some View {
        Text(verbatim: text)
            .typeRole(.body)
            .foregroundStyle(Palette.Ink.primary)
    }

    /// The figure in primary ink with monospaced digits, the unit quieter beside it.
    private func reading(_ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Metrics.Space.xs) {
            Text(verbatim: value)
                .typeRole(.data)
                .foregroundStyle(Palette.Ink.primary)
            if let unit, !unit.isEmpty {
                Text(verbatim: unit)
                    .typeRole(.meta)
                    .foregroundStyle(Palette.Ink.secondary)
            }
        }
    }

    /// A plain fact such as the source: a symbol and a word in the metadata ink, with no chip,
    /// so it never competes with a flag or a badge that asks for attention.
    private func quietBadge(_ badge: DataBadgeToken) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Metrics.Space.xs) {
            badge.symbol.image
            Text(verbatim: badge.title)
        }
        .typeRole(.meta)
        .foregroundStyle(Palette.Ink.secondary)
    }

    var spokenLabel: String {
        let reading = value.map { [$0, unit].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ") }
        return ([category.title, flag?.title, text, reading, detail, time] + badges.map(\.title))
            .compactMap { $0 }.joined(separator: ", ")
    }
}
