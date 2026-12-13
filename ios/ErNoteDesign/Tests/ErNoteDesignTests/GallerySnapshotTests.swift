#if DEBUG && os(iOS)
import SwiftUI
import UIKit
import XCTest
@testable import ErNoteDesign

/// Renders gallery pages to PNG inside the test process, for design review.
///
/// Skipped unless `ERNOTE_SNAPSHOT_DIR` is set. `xcodebuild` passes it to the Simulator only
/// with the `TEST_RUNNER_` prefix:
///
///     TEST_RUNNER_ERNOTE_SNAPSHOT_DIR=$PWD/.impeccable/review xcodebuild … test \
///         -only-testing:ErNoteDesignTests/GallerySnapshotTests
///
/// It draws with `layer.render(in:)`, in this process, so it works when the Simulator's own
/// screen capture does not.
@MainActor
final class GallerySnapshotTests: XCTestCase {
    private enum Variant: String, CaseIterable {
        case light, dark, largest
    }

    /// Frames past this many are dropped; a page that needs more is a page to split.
    private let maxFrames = 12

    private func outputDirectory() throws -> URL {
        guard let path = ProcessInfo.processInfo.environment["ERNOTE_SNAPSHOT_DIR"], !path.isEmpty else {
            throw XCTSkip("Set TEST_RUNNER_ERNOTE_SNAPSHOT_DIR to render the gallery.")
        }
        let url = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func settle(_ seconds: TimeInterval = 0.4) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    /// A window in the test host's scene. A window with no scene has undefined safe areas.
    private func makeWindow(height: CGFloat) -> UIWindow {
        let frame = CGRect(x: 0, y: 0, width: 402, height: height)
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else {
            return UIWindow(frame: frame)
        }
        let window = UIWindow(windowScene: scene)
        window.frame = frame
        return window
    }

    private func snapshot(_ window: UIWindow) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        return UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { context in
            window.layer.render(in: context.cgContext)
        }
    }

    /// The tallest scroll view in the hierarchy: the page's content, not a horizontal strip.
    private func mainScrollView(in view: UIView) -> UIScrollView? {
        var best: UIScrollView?
        var queue: [UIView] = [view]
        while !queue.isEmpty {
            let next = queue.removeFirst()
            if let scroll = next as? UIScrollView, scroll.bounds.height > (best?.bounds.height ?? 0) {
                best = scroll
            }
            queue.append(contentsOf: next.subviews)
        }
        return best
    }

    /// Renders the first screen, then one frame per further screen of scrolled content, so a
    /// page longer than the window is seen in full. The window stays the iPhone 17 height.
    private func renderFrames<V: View>(_ view: V, style: UIUserInterfaceStyle) -> [UIImage] {
        let window = makeWindow(height: 874)
        window.overrideUserInterfaceStyle = style
        let host = UIHostingController(rootView: view)
        window.rootViewController = host
        window.makeKeyAndVisible()
        settle()
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()
        settle()
        var frames = [snapshot(window)]
        if let scroll = mainScrollView(in: host.view) {
            let inset = scroll.adjustedContentInset
            let top = -inset.top
            let bottom = scroll.contentSize.height + inset.bottom - scroll.bounds.height
            // Overlap consecutive frames by 48 pt so no row is cut in both.
            let step = max(scroll.bounds.height - inset.top - inset.bottom - 48, 120)
            var offset = top
            while offset < bottom - 1, frames.count < maxFrames {
                offset = min(offset + step, bottom)
                scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: offset), animated: false)
                settle(0.3)
                frames.append(snapshot(window))
            }
        }
        window.isHidden = true
        return frames
    }

    private func write(_ frames: [UIImage], name: String, to directory: URL) throws {
        for (index, image) in frames.enumerated() {
            let suffix = index == 0 ? "" : "-\(index + 1)"
            let data = try XCTUnwrap(image.pngData())
            try data.write(to: directory.appendingPathComponent("\(name)\(suffix).png"))
        }
    }

    private func clearOldFrames(in directory: URL) throws {
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        for file in files where file.pathExtension == "png" {
            try FileManager.default.removeItem(at: file)
        }
    }

    func testRenderGalleryPages() throws {
        let directory = try outputDirectory()
        // A stale continuation frame from a longer earlier render would mislead a reviewer.
        try clearOldFrames(in: directory)
        for variant in Variant.allCases {
            let appearance: AppearancePreference = variant == .dark ? .dark : .light
            let style: UIUserInterfaceStyle = variant == .dark ? .dark : .light
            let size: DynamicTypeSize = variant == .largest ? .accessibility5 : .large

            let index = ComponentGallery()
                .designRoot(appearance: appearance)
                .dynamicTypeSize(size)
            try write(renderFrames(index, style: style), name: "index-\(variant.rawValue)", to: directory)

            for page in GalleryPage.allCases {
                let content = NavigationStack { page.destination }
                    .designRoot(appearance: appearance)
                    .dynamicTypeSize(size)
                try write(renderFrames(content, style: style), name: "\(page.rawValue)-\(variant.rawValue)", to: directory)
            }
        }
    }

    /// UI-1: after an override, "Match iPhone" must hand the choice back to the system.
    func testMatchIPhoneRevertsAnOverride() throws {
        _ = try outputDirectory()
        final class Holder: ObservableObject {
            @Published var appearance = AppearancePreference.system
        }
        struct Probe: View {
            @ObservedObject var holder: Holder
            var body: some View {
                Text("Probe").designRoot(appearance: holder.appearance)
            }
        }
        let holder = Holder()
        let window = makeWindow(height: 400)
        window.rootViewController = UIHostingController(rootView: Probe(holder: holder))
        window.makeKeyAndVisible()
        settle()
        let systemStyle = window.traitCollection.userInterfaceStyle

        holder.appearance = systemStyle == .dark ? .light : .dark
        settle()
        XCTAssertNotEqual(window.rootViewController?.view.traitCollection.userInterfaceStyle, systemStyle)

        holder.appearance = .system
        settle()
        XCTAssertEqual(
            window.rootViewController?.view.traitCollection.userInterfaceStyle, systemStyle,
            "Match iPhone did not return to the system appearance"
        )
        window.isHidden = true
    }
}
#endif
