#if os(iOS)
import SwiftUI

/// A choice between two to four short options, each a full 44 pt target.
/// The selected option has a checkmark and a heavier outline, not only a color.
///
/// Disabled, the selected option keeps its checkmark and stays readable, so a locked choice
/// still says what it is. Put the reason it is locked beside it.
public struct SegmentedChoice<Value: Hashable>: View {
    public struct Option: Identifiable {
        public let value: Value
        public let title: String

        public var id: Value { value }

        public init(_ value: Value, title: String) {
            self.value = value
            self.title = title
        }
    }

    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.isEnabled) private var isEnabled
    private let label: String
    private let options: [Option]
    @Binding private var selection: Value

    public init(_ label: String, options: [Option], selection: Binding<Value>) {
        self.label = label
        self.options = options
        _selection = selection
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: Metrics.Radius.control, style: .continuous)
        VStack(alignment: .leading, spacing: Metrics.Space.xs + Metrics.Space.hair) {
            Text(label)
                .typeRole(.label)
                .foregroundStyle(Palette.Ink.secondary)
                .accessibilityAddTraits(.isHeader)
            Group {
                if typeSize.isAccessibilitySize {
                    VStack(spacing: Metrics.Space.hair) { segments(oneLine: false) }
                } else {
                    // Each option on one line, widths following their text; stacked when
                    // the row cannot hold them.
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: Metrics.Space.hair) { segments(oneLine: true) }
                        VStack(spacing: Metrics.Space.hair) { segments(oneLine: false) }
                    }
                }
            }
            .padding(Metrics.Space.hair)
            .background(Palette.Surface.inset, in: shape)
            .overlay { shape.strokeBorder(Palette.Line.strong, lineWidth: Metrics.Stroke.hairline) }
        }
    }

    private func segments(oneLine: Bool) -> some View {
        ForEach(options) { option in
            let isSelected = option.value == selection
            let shape = RoundedRectangle(cornerRadius: Metrics.Radius.field, style: .continuous)
            Button {
                selection = option.value
            } label: {
                HStack(spacing: Metrics.Space.xs) {
                    if isSelected {
                        Symbol.selected.image.accessibilityHidden(true)
                    }
                    Text(option.title)
                }
                .fixedSize(horizontal: oneLine, vertical: false)
                // Sentence case: an option can carry a name, such as "Match iPhone".
                .typeRole(.body)
                .foregroundStyle(segmentInk(isSelected))
                .padding(.horizontal, Metrics.Space.sm)
                .frame(maxWidth: .infinity, minHeight: Metrics.Control.minimum)
                .background(isSelected ? Palette.Surface.card : Color.clear, in: shape)
                .overlay {
                    shape.strokeBorder(
                        isSelected ? (isEnabled ? Palette.Accent.fill : Palette.Line.strong) : Color.clear,
                        lineWidth: Metrics.Stroke.emphasis
                    )
                }
                .contentShape(shape)
            }
            .buttonStyle(SegmentStyle(shape: shape))
            .accessibilityAddTraits(isSelected ? .isSelected : [])
        }
    }

    /// The plain style dims a disabled button on top of its ink, which took the locked current
    /// option below 4.5:1. This style adds no dimming: `segmentInk` alone sets the colors.
    /// Pressed, an option takes the selected surface.
    private struct SegmentStyle: ButtonStyle {
        let shape: RoundedRectangle

        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .background(configuration.isPressed ? Palette.Surface.selected : Color.clear, in: shape)
        }
    }

    private func segmentInk(_ isSelected: Bool) -> Color {
        if isEnabled { return isSelected ? Palette.Ink.primary : Palette.Ink.secondary }
        return isSelected ? Palette.Ink.secondary : Palette.Ink.disabled
    }
}

/// A switch with a title and an optional line of detail. The system switch, tinted.
public struct ToggleRow: View {
    private let title: String
    private let detail: String?
    @Binding private var isOn: Bool

    public init(_ title: String, detail: String? = nil, isOn: Binding<Bool>) {
        self.title = title
        self.detail = detail
        _isOn = isOn
    }

    public var body: some View {
        Toggle(isOn: $isOn) {
            VStack(alignment: .leading, spacing: Metrics.Space.hair) {
                Text(title)
                    .typeRole(.body)
                    .foregroundStyle(Palette.Ink.primary)
                if let detail {
                    Text(detail)
                        .typeRole(.meta)
                        .foregroundStyle(Palette.Ink.meta)
                }
            }
        }
        .tint(Palette.Accent.fill)
        .frame(minHeight: Metrics.Control.minimum)
    }
}

/// Short suggestions that wrap onto as many lines as they need. Tapping one hands its text
/// back, for example to start a free-text entry.
public struct ChipRow: View {
    private let label: String?
    private let chips: [String]
    private let onSelect: (String) -> Void

    public init(_ label: String? = nil, chips: [String], onSelect: @escaping (String) -> Void) {
        self.label = label
        self.chips = chips
        self.onSelect = onSelect
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: Metrics.Space.xs + Metrics.Space.hair) {
            if let label {
                Text(label)
                    .typeRole(.label)
                    .foregroundStyle(Palette.Ink.secondary)
                    .accessibilityAddTraits(.isHeader)
            }
            FlowLayout(spacing: Metrics.Space.sm) {
                ForEach(chips, id: \.self) { chip in
                    let shape = RoundedRectangle(cornerRadius: Metrics.Radius.control, style: .continuous)
                    Button {
                        onSelect(chip)
                    } label: {
                        // Sentence case: a chip hands its text to a note entry as written.
                        Text(chip)
                            .typeRole(.body)
                            .foregroundStyle(Palette.Ink.primary)
                            .padding(.horizontal, Metrics.Space.md)
                            .frame(minHeight: Metrics.Control.minimum)
                            .background(Palette.Surface.card, in: shape)
                            .overlay { shape.strokeBorder(Palette.Line.strong, lineWidth: Metrics.Stroke.hairline) }
                            .contentShape(shape)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

/// A tappable row with a symbol, a title and a line of detail. It either opens something
/// (a chevron) or is one of several choices (a checkmark when selected).
///
/// Disabled, its text turns to the disabled ink and a selected row keeps its checkmark. Put
/// the reason beside it.
public struct ChoiceRow: View {
    public enum Accessory: Sendable {
        case none
        /// The row opens another screen or form.
        case disclosure
        /// The row is one option of a set.
        case selection(isSelected: Bool)
    }

    private let title: String
    private let detail: String?
    private let symbol: Symbol?
    private let accessory: Accessory
    private let isGrouped: Bool
    private let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    /// - Parameter isGrouped: Set inside a `RowGroup`, which draws the container and dividers.
    public init(
        title: String,
        detail: String? = nil,
        symbol: Symbol? = nil,
        accessory: Accessory = .disclosure,
        isGrouped: Bool = false,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.detail = detail
        self.symbol = symbol
        self.accessory = accessory
        self.isGrouped = isGrouped
        self.action = action
    }

    private var isSelected: Bool {
        if case .selection(true) = accessory { return true }
        return false
    }

    public var body: some View {
        Button(action: action) {
            HStack(spacing: Metrics.Space.md) {
                if let symbol {
                    symbol.image
                        .font(TypeRole.title.font)
                        .foregroundStyle(isEnabled ? Palette.Ink.secondary : Palette.Ink.disabled)
                        .frame(minWidth: Metrics.Space.xxl)
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: Metrics.Space.hair) {
                    Text(title)
                        .typeRole(.headline)
                        .foregroundStyle(isEnabled ? Palette.Ink.primary : Palette.Ink.disabled)
                    if let detail {
                        Text(detail)
                            .typeRole(.meta)
                            .foregroundStyle(isEnabled ? Palette.Ink.meta : Palette.Ink.disabled)
                    }
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                accessoryView
            }
        }
        .buttonStyle(ChoiceRowStyle(isSelected: isSelected, isGrouped: isGrouped, isEnabled: isEnabled))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder
    private var accessoryView: some View {
        switch accessory {
        case .none:
            EmptyView()
        case .disclosure:
            Symbol.disclosure.image
                .font(TypeRole.label.font)
                .foregroundStyle(isEnabled ? Palette.Ink.meta : Palette.Ink.disabled)
                .accessibilityHidden(true)
        case .selection(let isSelected):
            Symbol.selected.image
                .font(TypeRole.headline.font)
                .foregroundStyle(isEnabled ? Palette.Accent.text : Palette.Ink.secondary)
                .opacity(isSelected ? 1 : 0)
                .accessibilityHidden(true)
        }
    }
}

private struct ChoiceRowStyle: ButtonStyle {
    let isSelected: Bool
    let isGrouped: Bool
    let isEnabled: Bool

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: isGrouped ? 0 : Metrics.Radius.card, style: .continuous)
        // Disabled rows stay on the card, where the disabled ink keeps 4.5:1.
        let fill = isEnabled && (configuration.isPressed || isSelected) ? Palette.Surface.selected : Palette.Surface.card
        configuration.label
            .padding(Metrics.Space.md)
            .frame(maxWidth: .infinity, minHeight: Metrics.Row.minimum, alignment: .leading)
            .background(fill, in: shape)
            .overlay {
                if !isGrouped || isSelected {
                    shape.strokeBorder(
                        isSelected ? (isEnabled ? Palette.Accent.fill : Palette.Line.strong) : Palette.Line.border,
                        lineWidth: isSelected ? Metrics.Stroke.emphasis : Metrics.Stroke.hairline
                    )
                }
            }
            .contentShape(shape)
    }
}

/// Rows that belong together in one container, with hairline dividers between them: the
/// grouped list. Give each `ChoiceRow` inside it `isGrouped: true`.
public struct RowGroup<Data: RandomAccessCollection, Row: View>: View where Data.Element: Identifiable {
    private let data: Data
    private let row: (Data.Element) -> Row

    public init(_ data: Data, @ViewBuilder row: @escaping (Data.Element) -> Row) {
        self.data = data
        self.row = row
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: Metrics.Radius.card, style: .continuous)
        VStack(spacing: 0) {
            ForEach(Array(data.enumerated()), id: \.element.id) { index, element in
                if index > 0 {
                    Rectangle()
                        .fill(Palette.Line.hairline)
                        .frame(height: Metrics.Stroke.hairline)
                        .padding(.leading, Metrics.Space.md)
                        .accessibilityHidden(true)
                }
                row(element)
            }
        }
        .background(Palette.Surface.card, in: shape)
        .clipShape(shape)
        .overlay { shape.strokeBorder(Palette.Line.border, lineWidth: Metrics.Stroke.hairline) }
    }
}

/// A statement the clinician confirms with a checkbox, such as the attestation before signing.
public struct AttestationRow: View {
    private let statement: String
    @Binding private var isOn: Bool

    public init(_ statement: String, isOn: Binding<Bool>) {
        self.statement = statement
        _isOn = isOn
    }

    public var body: some View {
        Toggle(isOn: $isOn) {
            Text(statement)
        }
        .toggleStyle(AttestationToggleStyle())
    }
}

private struct AttestationToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: Metrics.Radius.card, style: .continuous)
        Button {
            configuration.isOn.toggle()
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: Metrics.Space.md) {
                (configuration.isOn ? Symbol.checkboxOn : Symbol.checkboxOff).image
                    .font(TypeRole.title.font)
                    .foregroundStyle(configuration.isOn ? Palette.Accent.text : Palette.Line.strong)
                configuration.label
                    .typeRole(.body)
                    .foregroundStyle(Palette.Ink.primary)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .padding(Metrics.Space.md)
            .frame(maxWidth: .infinity, minHeight: Metrics.Row.minimum, alignment: .leading)
            .background(Palette.Surface.card, in: shape)
            .overlay {
                shape.strokeBorder(
                    configuration.isOn ? Palette.Accent.fill : Palette.Line.strong,
                    lineWidth: configuration.isOn ? Metrics.Stroke.emphasis : Metrics.Stroke.hairline
                )
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) { configuration.label }
        }
    }
}

/// Lays children out left to right and wraps to a new line when the width runs out.
struct FlowLayout: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(width: proposal.width ?? .infinity, subviews: subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let arrangement = arrange(width: bounds.width, subviews: subviews)
        for (index, frame) in arrangement.frames.enumerated() {
            subviews[index].place(
                at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                proposal: ProposedViewSize(frame.size)
            )
        }
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> (size: CGSize, frames: [CGRect]) {
        var frames: [CGRect] = []
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var widest: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(ProposedViewSize(width: width, height: nil))
            if x > 0, x + size.width > width {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            frames.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            widest = max(widest, x - spacing)
        }
        return (CGSize(width: widest, height: y + rowHeight), frames)
    }
}
#endif
