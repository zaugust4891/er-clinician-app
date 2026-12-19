#if os(iOS)
import SwiftUI

/// The frame of every sheet: a title, Cancel, scrolling content and an `ActionDock`.
/// A sheet is for one short job; the screen underneath stays visible behind it.
///
/// Present it with `.sheet`. Swipe-to-dismiss stays on; a sheet that would lose typed text
/// should add `.interactiveDismissDisabled` itself.
public struct SheetScaffold<Banner: View, Content: View>: View {
    /// How the sheet closes. A sheet whose choices save as they are made closes with Done:
    /// Cancel would promise to undo them.
    public enum Close: Sendable {
        case cancel
        case done
    }

    @Environment(\.dynamicTypeSize) private var typeSize
    private let title: String
    private let subtitle: String?
    private let detents: Set<PresentationDetent>
    private let dock: ActionDock?
    private let close: Close
    private let onCancel: () -> Void
    private let banner: Banner
    private let content: Content

    public init(
        title: String,
        subtitle: String? = nil,
        detents: Set<PresentationDetent> = [.large],
        dock: ActionDock? = nil,
        close: Close = .cancel,
        onCancel: @escaping () -> Void,
        @ViewBuilder banner: () -> Banner = { EmptyView() },
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.subtitle = subtitle
        self.detents = detents
        self.dock = dock
        self.close = close
        self.onCancel = onCancel
        self.banner = banner()
        self.content = content()
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Metrics.Space.lg) {
                    if let subtitle {
                        Text(subtitle)
                            .typeRole(.body)
                            .foregroundStyle(Palette.Ink.secondary)
                    }
                    content
                    // At accessibility sizes only the primary action stays pinned.
                    if typeSize.isAccessibilitySize, let dock, dock.hasOverflow {
                        dock.overflow
                    }
                }
                .padding(.horizontal, Metrics.gutter)
                .padding(.vertical, Metrics.Space.lg)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Palette.Surface.raised)
            // Outside the stack a live strip covers Cancel and the sheet title.
            .safeAreaInset(edge: .top, spacing: 0) { VStack(spacing: 0) { banner } }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if let dock {
                    typeSize.isAccessibilitySize ? dock.primaryOnly : dock
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                switch close {
                case .cancel:
                    ToolbarItem(placement: .cancellationAction) {
                        Button(Copy.Common.cancel, action: onCancel)
                    }
                case .done:
                    ToolbarItem(placement: .confirmationAction) {
                        Button(Copy.Common.done, action: onCancel)
                    }
                }
            }
        }
        .presentationDetents(detents)
        .presentationDragIndicator(.visible)
        .presentationBackground(Palette.Surface.raised)
    }
}
#endif
