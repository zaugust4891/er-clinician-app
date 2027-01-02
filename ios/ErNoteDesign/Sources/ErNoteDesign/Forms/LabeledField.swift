#if os(iOS)
import SwiftUI

/// A text field with its label above and one line of help or error below.
///
/// The validation pattern for every form: the error appears under the field it belongs to,
/// and the submit action names what is missing (`FormCheck`).
public struct LabeledField: View {
    private let label: String
    @Binding private var text: String
    private let prompt: String
    private let helper: String?
    private let error: String?
    private let isMultiline: Bool
    private let wraps: Bool
    private let isSecure: Bool
    private let isMeasured: Bool
    private let keyboard: UIKeyboardType
    private let focusOnAppear: Bool
    @FocusState private var isFocused: Bool

    /// - Parameters:
    ///   - prompt: An example value, shown while the field is empty.
    ///   - error: Replaces `helper` and marks the field when set.
    ///   - wraps: One line of text, such as a name, that takes more lines when it doesn't fit
    ///     instead of being cut. Return ends editing.
    ///   - isSecure: A password. What is typed is never shown or spoken.
    ///   - isMeasured: True for values and units; drawn with monospaced digits.
    public init(
        _ label: String,
        text: Binding<String>,
        prompt: String = "",
        helper: String? = nil,
        error: String? = nil,
        isMultiline: Bool = false,
        wraps: Bool = false,
        isSecure: Bool = false,
        isMeasured: Bool = false,
        keyboard: UIKeyboardType = .default,
        focusOnAppear: Bool = false
    ) {
        self.label = label
        _text = text
        self.prompt = prompt
        self.helper = helper
        self.error = error
        self.isMultiline = isMultiline
        self.wraps = wraps
        self.isSecure = isSecure
        self.isMeasured = isMeasured
        self.keyboard = keyboard
        self.focusOnAppear = focusOnAppear
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: Metrics.Radius.field, style: .continuous)
        VStack(alignment: .leading, spacing: Metrics.Space.xs + Metrics.Space.hair) {
            Text(label)
                .typeRole(.label)
                .foregroundStyle(Palette.Ink.secondary)
                .accessibilityHidden(true)

            field
                .typeRole(isMeasured ? .data : .body)
                .foregroundStyle(Palette.Ink.primary)
                .keyboardType(keyboard)
                .focused($isFocused)
                .onAppear { if focusOnAppear { isFocused = true } }
                .padding(.horizontal, Metrics.Space.md)
                .padding(.vertical, Metrics.Space.sm + Metrics.Space.hair)
                .frame(
                    minHeight: isMultiline ? Metrics.Control.minimum * 2 : Metrics.Control.minimum,
                    alignment: isMultiline ? .topLeading : .leading
                )
                .background(Palette.Surface.inset, in: shape)
                .overlay { shape.strokeBorder(borderColor, lineWidth: borderWidth) }
                .contentShape(shape)
                .onTapGesture { isFocused = true }
                .accessibilityLabel(label)
                .accessibilityHint(error ?? helper ?? "")

            if let error {
                HStack(alignment: .firstTextBaseline, spacing: Metrics.Space.xs) {
                    Symbol.fieldError.image.accessibilityHidden(true)
                    Text(error)
                }
                .typeRole(.meta)
                .foregroundStyle(Tone.live.text)
                .accessibilityHidden(true)
            } else if let helper {
                Text(helper)
                    .typeRole(.meta)
                    .foregroundStyle(Palette.Ink.meta)
                    .accessibilityHidden(true)
            }
        }
    }

    @ViewBuilder
    private var field: some View {
        // `String()`, not "": Xcode adds a literal title to the strings catalog.
        let placeholder = Text(prompt).foregroundStyle(Palette.Ink.disabled)
        if isSecure {
            SecureField(String(), text: $text, prompt: placeholder)
        } else if isMultiline {
            TextField(String(), text: $text, prompt: placeholder, axis: .vertical)
                .lineLimit(3...8)
        } else if wraps {
            TextField(String(), text: $text, prompt: placeholder, axis: .vertical)
                .onChange(of: text) {
                    guard text.contains(where: \.isNewline) else { return }
                    text = text.split(whereSeparator: \.isNewline).joined(separator: " ")
                    isFocused = false
                }
        } else {
            TextField(String(), text: $text, prompt: placeholder)
        }
    }

    private var borderColor: Color {
        if error != nil { return Tone.live.text }
        return isFocused ? Palette.Accent.fill : Palette.Line.strong
    }

    private var borderWidth: CGFloat {
        error != nil || isFocused ? Metrics.Stroke.emphasis : Metrics.Stroke.hairline
    }
}

/// A `LabeledField` that grows to several lines, for free-text entries.
public struct MultilineField: View {
    private let label: String
    @Binding private var text: String
    private let prompt: String
    private let helper: String?
    private let error: String?

    public init(
        _ label: String,
        text: Binding<String>,
        prompt: String = "",
        helper: String? = nil,
        error: String? = nil
    ) {
        self.label = label
        _text = text
        self.prompt = prompt
        self.helper = helper
        self.error = error
    }

    public var body: some View {
        LabeledField(label, text: $text, prompt: prompt, helper: helper, error: error, isMultiline: true)
    }
}

/// Collects what a form still needs, so the submit caption can name it.
///
///     var check = FormCheck()
///     check.require("test name", name)
///     check.require("value", value)
///     // check.caption == "Missing: test name and value."
public struct FormCheck {
    public private(set) var missing: [String] = []

    public init() {}

    /// - Parameter name: The field as it reads inside a sentence: "test name", not "Test name".
    public mutating func require(_ name: String, _ value: String) {
        if value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            missing.append(name)
        }
    }

    public var isComplete: Bool { missing.isEmpty }

    /// The caption for the `ActionDock`, or nil when nothing is missing.
    public var caption: String? { Copy.missingFields(missing) }
}
#endif
