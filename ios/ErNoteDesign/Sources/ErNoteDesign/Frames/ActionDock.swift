import SwiftUI

/// One action in an `ActionDock`.
public struct DockAction {
    let title: String
    let symbol: Symbol?
    let kind: ActionButton.Kind
    let isEnabled: Bool
    let isWorking: Bool
    let usesSentenceCase: Bool
    let action: () -> Void

    public init(
        _ title: String,
        symbol: Symbol? = nil,
        kind: ActionButton.Kind = .primary,
        isEnabled: Bool = true,
        isWorking: Bool = false,
        usesSentenceCase: Bool = false,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.symbol = symbol
        self.kind = kind
        self.isEnabled = isEnabled
        self.isWorking = isWorking
        self.usesSentenceCase = usesSentenceCase
        self.action = action
    }
}

/// The actions pinned at the bottom of a screen or sheet, within thumb reach: one primary
/// action, an optional second one, and an optional caption.
///
/// The caption is where a disabled action explains itself. A dock whose primary action is
/// disabled must have one.
public struct ActionDock: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    private let primary: DockAction
    private let secondary: DockAction?
    private let caption: String?
    private let primarySize: ActionButton.Size
    private let stacked: Bool
    private let pinnedCaption: String?

    /// - Parameters:
    ///   - primarySize: `.hero` for Record and Pause.
    ///   - stacked: Always one action per line, for two actions that need their full titles.
    ///   - pinnedCaption: A few words that stay beside the primary action at accessibility sizes,
    ///     where the full caption moves into the scrolling content.
    public init(
        primary: DockAction,
        secondary: DockAction? = nil,
        caption: String? = nil,
        primarySize: ActionButton.Size = .regular,
        stacked: Bool = false,
        pinnedCaption: String? = nil
    ) {
        self.primary = primary
        self.secondary = secondary
        self.caption = caption
        self.primarySize = primarySize
        self.stacked = stacked
        self.pinnedCaption = pinnedCaption
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: Metrics.Space.sm) {
            if let caption {
                captionView(caption)
            }
            if stacked || typeSize.isAccessibilitySize {
                column
            } else {
                // Side by side only while both titles fit on one line. At the larger text sizes
                // half a screen wraps them.
                ViewThatFits(in: .horizontal) {
                    row
                    column
                }
            }
        }
        // Keep the height the text needs. Otherwise a title that has to wrap is cut to one line,
        // and the dock floats above the space reserved for it.
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, Metrics.gutter)
        .padding(.top, Metrics.Space.md)
        .padding(.bottom, Metrics.Space.sm)
        .frame(maxWidth: .infinity)
        .background {
            Palette.Surface.raised.ignoresSafeArea(edges: .bottom)
        }
        .overlay(alignment: .top) {
            Rectangle().fill(Palette.Line.hairline).frame(height: Metrics.Stroke.hairline)
        }
    }

    // MARK: Accessibility sizes
    //
    // At accessibility text sizes a full dock (caption, two stacked buttons) can cover most of
    // the screen. The scaffolds then pin only the primary action and put the caption and the
    // second action at the end of the scrolling content.

    /// The dock with only its primary action, for pinning at accessibility sizes.
    var primaryOnly: ActionDock {
        ActionDock(primary: primary, caption: pinnedCaption, primarySize: primarySize)
    }

    var hasOverflow: Bool {
        caption != nil || secondary != nil
    }

    /// The caption and the second action, laid out in the scrolling content.
    @ViewBuilder
    var overflow: some View {
        VStack(alignment: .leading, spacing: Metrics.Space.sm) {
            if let caption {
                captionView(caption)
            }
            if let secondary {
                button(secondary, size: .regular)
            }
        }
    }

    private func captionView(_ caption: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Metrics.Space.xs) {
            Symbol.info.image.accessibilityHidden(true)
            Text(caption)
        }
        .typeRole(.meta)
        .foregroundStyle(Palette.Ink.secondary)
    }

    private var row: some View {
        HStack(spacing: Metrics.Space.sm) {
            if let secondary {
                button(secondary, size: primarySize)
            }
            button(primary, size: primarySize)
        }
    }

    /// The primary action comes first in every stacked dock.
    private var column: some View {
        VStack(spacing: Metrics.Space.sm) {
            button(primary, size: primarySize)
            if let secondary {
                button(secondary, size: .regular)
            }
        }
    }

    private func button(_ item: DockAction, size: ActionButton.Size) -> some View {
        ActionButton(
            item.title,
            symbol: item.symbol,
            kind: item.kind,
            size: size,
            isWorking: item.isWorking,
            usesSentenceCase: item.usesSentenceCase,
            action: item.action
        )
        .disabled(!item.isEnabled)
    }
}
