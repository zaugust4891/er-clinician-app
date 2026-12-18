import SwiftUI

/// One chart entry: what kind it is, what it says, and its flag when the core set one.
///
/// This is the first cut, made for the Overview's change feed. 5.6.1 adds the value and unit
/// column and the source, review and stale badges, and the Chart data tab adopts it.
public struct DataRow: View {
    private let category: DataCategoryToken
    private let text: String
    private let flag: DataFlagToken?

    /// - Parameters:
    ///   - text: The entry as recorded. It is never shortened.
    ///   - flag: Nil when the core set no flag. That is not the same as normal, and draws nothing.
    public init(category: DataCategoryToken, text: String, flag: DataFlagToken? = nil) {
        self.category = category
        self.text = text
        self.flag = flag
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
            Text(verbatim: text)
                .typeRole(.body)
                .foregroundStyle(Palette.Ink.primary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: spokenLabel))
    }

    private var categoryLabel: some View {
        HStack(alignment: .firstTextBaseline, spacing: Metrics.Space.xs) {
            category.symbol.image
            Text(verbatim: category.title)
        }
        .typeRole(.meta)
        .foregroundStyle(Palette.Ink.secondary)
    }

    var spokenLabel: String {
        [category.title, flag?.title, text].compactMap { $0 }.joined(separator: ", ")
    }
}
