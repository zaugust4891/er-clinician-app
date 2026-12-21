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
        // The VStack matters: a bare EmptyView as a top inset claims the whole screen height
        // and pushes the content off the bottom (`ScaffoldLayoutTests`).
        .safeAreaInset(edge: .top, spacing: 0) { VStack(spacing: 0) { banner } }
        .modifier(ScaffoldFrame(dock: dock))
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

/// What every scaffold shares: the ground, and the dock pinned within thumb reach.
private struct ScaffoldFrame: ViewModifier {
    @Environment(\.dynamicTypeSize) private var typeSize
    let dock: ActionDock?

    func body(content: Content) -> some View {
        content
            .scrollDismissesKeyboard(.interactively)
            .background(Palette.Surface.base)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if let dock {
                    typeSize.isAccessibilitySize ? dock.primaryOnly : dock
                }
            }
    }
}

/// A pushed screen whose content is split into tabs: a full-width header, a `SegmentBar`, the
/// chosen tab and an `ActionDock`.
///
/// The header scrolls away, because a chief complaint can be long, and the tabs then stay under
/// the navigation bar. At accessibility text sizes the stacked tabs scroll away as well: pinned,
/// they would leave no room for the content.
public struct TabbedScaffold<Tab: Hashable, Header: View, Content: View>: View {
    private enum Anchor { case top }

    @Environment(\.dynamicTypeSize) private var typeSize
    private let title: String
    private let tabs: [SegmentItem<Tab>]
    private let tabCaption: String?
    @Binding private var selection: Tab
    private let dock: ActionDock?
    private let header: Header
    private let content: Content

    public init(
        title: String,
        tabs: [SegmentItem<Tab>],
        selection: Binding<Tab>,
        tabCaption: String? = nil,
        dock: ActionDock? = nil,
        @ViewBuilder header: () -> Header,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.tabs = tabs
        self.tabCaption = tabCaption
        _selection = selection
        self.dock = dock
        self.header = header()
        self.content = content()
    }

    public var body: some View {
        ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(
                    alignment: .leading, spacing: 0,
                    pinnedViews: typeSize.isAccessibilitySize ? [] : .sectionHeaders
                ) {
                    header.id(Anchor.top)
                    Section {
                        VStack(alignment: .leading, spacing: Metrics.Space.lg) {
                            content
                            if typeSize.isAccessibilitySize, let dock, dock.hasOverflow {
                                dock.overflow
                            }
                        }
                        .padding(.horizontal, Metrics.gutter)
                        .padding(.vertical, Metrics.Space.lg)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    } header: {
                        // A tapped tab opens at its top. Keeping the last tab's offset would
                        // start it midway.
                        VStack(alignment: .leading, spacing: 0) {
                            SegmentBar(tabs, selection: Binding { selection } set: {
                                selection = $0
                                scroll.scrollTo(Anchor.top, anchor: .top)
                            })
                            if let tabCaption {
                                Text(tabCaption)
                                    .typeRole(.meta)
                                    .foregroundStyle(Palette.Ink.secondary)
                                    .padding(.horizontal, Metrics.gutter)
                                    .padding(.vertical, Metrics.Space.sm)
                            }
                        }
                        .background(Palette.Surface.raised)
                    }
                }
            }
        }
        .modifier(ScaffoldFrame(dock: dock))
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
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
