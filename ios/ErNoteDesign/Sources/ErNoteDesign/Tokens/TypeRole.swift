import SwiftUI

/// The twelve text roles. Screens pick a role, never a font or a size.
///
/// Every role is a Dynamic Type text style, so it follows the reader's text size. The smallest
/// style is Callout, which stays at or above 13 pt even at Extra Small.
public enum TypeRole: String, CaseIterable, Sendable {
    /// The name of a screen when it is drawn in the content, not the navigation bar.
    case screenTitle
    /// A short uppercase heading that starts a group of rows. It stands alone; it never sits
    /// above a screen or card title as a kicker.
    case sectionHeader
    case title
    case headline
    case body
    /// Clinical note text: body size with open line spacing.
    case prose
    /// Field labels, badges and tags. Uppercase.
    case label
    /// Button titles. Uppercase.
    case button
    /// Anything measured: values, times, durations, counts. Monospaced digits.
    case data
    /// A measured value that leads its block: a timer, a room label, a tile figure.
    case largeData
    /// The patient on the record screen: the largest text in the app, so that whose audio
    /// this is can be read from arm's length.
    case heroData
    /// Small supporting text. Monospaced digits.
    case meta

    public var textStyle: Font.TextStyle {
        switch self {
        case .screenTitle: .title2
        case .title: .title3
        case .headline: .headline
        case .body, .prose: .body
        case .button, .data: .callout
        case .largeData: .title
        case .heroData: .largeTitle
        case .sectionHeader, .label, .meta: .callout
        }
    }

    public var weight: Font.Weight {
        switch self {
        case .screenTitle: .bold
        case .heroData: .bold
        case .title, .headline, .label, .button, .largeData: .semibold
        case .sectionHeader, .data: .medium
        case .body, .prose, .meta: .regular
        }
    }

    public var font: Font {
        let font = Font.system(textStyle, weight: weight)
        switch self {
        case .data, .largeData, .heroData, .meta: return font.monospacedDigit()
        default: return font
        }
    }

    /// Extra letter spacing, in points. Only the uppercase roles are opened up.
    public var tracking: CGFloat {
        switch self {
        case .sectionHeader: 1.0
        case .label: 0.5
        case .button: 0.6
        default: 0
        }
    }

    /// Uppercase is a style, never typed. VoiceOver still reads the original string.
    /// Keep these roles to a few words: a sentence in capitals is hard to read. Choices the
    /// reader picks from (segments, chips) use `body`, so a name like "iPhone" keeps its case.
    /// Do not give these roles clinical text: chief complaints stay exactly as captured.
    public var textCase: Text.Case? {
        switch self {
        case .sectionHeader, .label, .button: .uppercase
        default: nil
        }
    }

    public var lineSpacing: CGFloat {
        switch self {
        case .prose: 5
        case .body: 2
        default: 0
        }
    }
}

public extension View {
    /// Sets font, letter spacing, case and line spacing for one text role.
    func typeRole(_ role: TypeRole) -> some View {
        font(role.font)
            .tracking(role.tracking)
            .textCase(role.textCase)
            .lineSpacing(role.lineSpacing)
    }
}
