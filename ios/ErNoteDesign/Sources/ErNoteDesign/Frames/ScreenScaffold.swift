#if os(iOS)
import SwiftUI

/// The frame of every pushed screen: the system navigation bar with a title and an optional
/// subtitle, an optional pinned banner, scrolling content, and an optional `ActionDock`.
///
/// Use it inside a `NavigationStack`. The back gesture, large titles and the bar material are
/// the system's own.
public struct ScreenScaffold<Banner: View, Content: View>: View {
    @Environment(\.dynamicTypeSize) private var typeSize

    public enum TitleDisplay: Sendable {
        /// Top-level screens, such as the shift board.
        case large
        /// Everything pushed below the top level.
        case inline
    }

    private let title: String
    private let subtitle: String?
    private let titleDisplay: TitleDisplay
    private let dock: ActionDock?
    private let banner: Banner
    private let content: Content

    /// - Parameters:
    ///   - subtitle: One line under the title that says where you are: "RM 12 · 2 encounters".
    ///   - banner: Pinned under the navigation bar. This is where the live strip goes.
    public init(
        title: String,
        subtitle: String? = nil,
        titleDisplay: TitleDisplay = .inline,
        dock: ActionDock? = nil,
        @ViewBuilder banner: () -> Banner,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.subtitle = subtitle
        self.titleDisplay = titleDisplay
        self.dock = dock
        self.banner = banner()
        self.content = content()
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Metrics.Space.lg) {
                if titleDisplay == .large, let subtitle {
                    Text(subtitle)
                        .typeRole(.meta)
                        .foregroundStyle(Palette.Ink.secondary)
                }
                content
                if typeSize.isAccessibilitySize, let dock, dock.hasOverflow {
                    dock.overflow
                }
            }
            .padding(.horizontal, Metrics.gutter)
            .padding(.vertical, Metrics.Space.lg)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Palette.Surface.base)
        // The VStack matters: a bare EmptyView as a top inset claims the whole screen height
        // and pushes the content off the bottom (`ScaffoldLayoutTests`).
        .safeAreaInset(edge: .top, spacing: 0) { VStack(spacing: 0) { banner } }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let dock {
                typeSize.isAccessibilitySize ? dock.primaryOnly : dock
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(titleDisplay == .large ? .large : .inline)
        .toolbar {
            if titleDisplay == .inline, let subtitle {
                ToolbarItem(placement: .principal) {
                    VStack(spacing: 0) {
                        Text(title)
                            .typeRole(.headline)
                            .foregroundStyle(Palette.Ink.primary)
                        Text(subtitle)
                            .typeRole(.meta)
                            .foregroundStyle(Palette.Ink.secondary)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isHeader)
                }
            }
        }
    }
}

public extension ScreenScaffold where Banner == EmptyView {
    init(
        title: String,
        subtitle: String? = nil,
        titleDisplay: TitleDisplay = .inline,
        dock: ActionDock? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.init(
            title: title,
            subtitle: subtitle,
            titleDisplay: titleDisplay,
            dock: dock,
            banner: { EmptyView() },
            content: content
        )
    }
}
#endif
