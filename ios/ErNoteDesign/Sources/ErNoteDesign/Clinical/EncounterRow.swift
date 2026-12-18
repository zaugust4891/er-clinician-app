import SwiftUI

/// One encounter: its number, how it was captured, where its audio is, and one line about it.
///
/// Display only, and meant for the right side of a `TimelineList`, whose gutter carries the
/// start time and duration and which gives the row its width. A vertical `fixedSize` here kept
/// the accessibility audit's text-size sweep from seeing the screen resize. The enclosing link decides what opening the row does (5.5.7).
public struct EncounterRow: View {
    private let number: UInt32
    private let solo: Bool
    private let status: EncounterStatusToken?
    private let summary: String?

    /// - Parameters:
    ///   - solo: Captured as solo dictation rather than ambient.
    ///   - status: Nil when the audio's state is not one this build knows. No badge is drawn.
    ///   - summary: One line about the encounter, such as where it was used. Nil draws nothing.
    public init(number: UInt32, solo: Bool, status: EncounterStatusToken?, summary: String? = nil) {
        self.number = number
        self.solo = solo
        self.status = status
        self.summary = summary
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: Metrics.Space.xs) {
            RowPair {
                Text(verbatim: title)
                    .typeRole(.headline)
                    .foregroundStyle(Palette.Ink.primary)
                HStack(alignment: .firstTextBaseline, spacing: Metrics.Space.xs) {
                    (solo ? Symbol.soloDictation : .ambient).image
                    Text(verbatim: Copy.Workspace.mode(solo: solo))
                }
                .typeRole(.meta)
                .foregroundStyle(Palette.Ink.secondary)
            }
            if let status {
                RowBadge(status.title, symbol: status.symbol, tone: status.tone)
                    .padding(.top, Metrics.Space.hair)
            }
            if let summary {
                Text(verbatim: summary)
                    .typeRole(.meta)
                    .foregroundStyle(Palette.Ink.secondary)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: spokenLabel))
    }

    private var title: String { Copy.Overview.encounter(number) }

    var spokenLabel: String {
        [title, Copy.Workspace.mode(solo: solo), status?.title, summary]
            .compactMap { $0 }.joined(separator: ", ")
    }
}

/// A state badge for a row in a narrow column. At accessibility sizes the symbol stacks above
/// the word and the capitals go, as in `PhaseBadge`, so "Recording" is never broken mid-word.
struct RowBadge: View {
    private let title: String
    private let symbol: Symbol
    private let tone: Tone
    private let style: Badge.Style
    @Environment(\.dynamicTypeSize) private var size

    init(_ title: String, symbol: Symbol, tone: Tone, style: Badge.Style = .soft) {
        self.title = title
        self.symbol = symbol
        self.tone = tone
        self.style = style
    }

    var body: some View {
        // Keep one label across size changes so iOS can track its scaling.
        let layout = size.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Metrics.Space.xs))
            : AnyLayout(HStackLayout(spacing: Metrics.Space.xs))
        layout {
            symbol.image.accessibilityHidden(true)
            Text(verbatim: title)
                .textCase(size.isAccessibilitySize ? nil : .uppercase)
        }
        .badgeSurface(tone, style: style)
        .accessibilityElement(children: .combine)
    }
}
