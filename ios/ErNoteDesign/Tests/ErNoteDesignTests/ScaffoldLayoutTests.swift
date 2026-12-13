#if os(iOS)
import SwiftUI
import UIKit
import XCTest
@testable import ErNoteDesign

/// The scaffolds' content starts under the navigation bar, not a screen further down.
/// Regression: a bare `EmptyView` passed to `.safeAreaInset(edge: .top)` claimed the full
/// height (an 840 pt inset on an iPhone 17), so every screen without a banner looked empty.
@MainActor
final class ScaffoldLayoutTests: XCTestCase {
    private func topInset<V: View>(of view: V) throws -> CGFloat {
        let frame = CGRect(x: 0, y: 0, width: 402, height: 874)
        let window: UIWindow
        if let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first {
            window = UIWindow(windowScene: scene)
            window.frame = frame
        } else {
            window = UIWindow(frame: frame)
        }
        window.rootViewController = UIHostingController(rootView: view)
        window.makeKeyAndVisible()
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        defer { window.isHidden = true }
        let scroll = try XCTUnwrap(firstScrollView(in: window), "No scroll view was laid out")
        return scroll.adjustedContentInset.top
    }

    private func firstScrollView(in view: UIView) -> UIScrollView? {
        if let scroll = view as? UIScrollView { return scroll }
        for subview in view.subviews {
            if let found = firstScrollView(in: subview) { return found }
        }
        return nil
    }

    func testScreenWithoutBannerStartsUnderTheNavigationBar() throws {
        let inset = try topInset(of: NavigationStack {
            ScreenScaffold(title: "Shift board") { Text("Content") }
        })
        XCTAssertLessThan(inset, 200, "Content starts \(inset) pt down")
    }

    func testScreenWithBannerAddsOnlyTheBannerHeight() throws {
        let inset = try topInset(of: NavigationStack {
            ScreenScaffold(title: "Workspace") {
                StatusBanner(.live, title: "Recording RM 7", placement: .pinned)
            } content: {
                Text("Content")
            }
        })
        XCTAssertLessThan(inset, 300, "Content starts \(inset) pt down")
    }
}
#endif
