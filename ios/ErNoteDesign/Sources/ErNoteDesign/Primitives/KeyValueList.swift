import SwiftUI

/// One row of a `KeyValueList`.
public struct KeyValueItem: Identifiable, Sendable {
    public let key: String
    public let value: String
    /// True for values that are measured: counts, times, durations. Drawn with monospaced digits.
    public let isMeasured: Bool

    public var id: String { key }

    public init(_ key: String, _ value: String, isMeasured: Bool = false) {
        self.key = key
        self.value = value
        self.isMeasured = isMeasured
    }
}

/// Labelled values with hairlines between them: what will be signed, what will be sent,
/// the shift summary.
public struct KeyValueList: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    private let items: [KeyValueItem]

    public init(_ items: [KeyValueItem]) {
        self.items = items
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                if index > 0 {
                    Rectangle().fill(Palette.Line.hairline).frame(height: Metrics.Stroke.hairline)
                }
                row(item)
                    .padding(.vertical, Metrics.Space.md)
                    .accessibilityElement(children: .combine)
            }
        }
    }

    @ViewBuilder
    private func row(_ item: KeyValueItem) -> some View {
        let key = Text(item.key)
            .typeRole(.body)
            .foregroundStyle(Palette.Ink.secondary)
        let value = Text(item.value)
            .typeRole(item.isMeasured ? .data : .body)
            .foregroundStyle(Palette.Ink.primary)
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: Metrics.Space.xs) {
                key
                value
            }
        } else {
            HStack(alignment: .firstTextBaseline, spacing: Metrics.Space.lg) {
                key
                Spacer(minLength: 0)
                value.multilineTextAlignment(.trailing)
            }
        }
    }
}
