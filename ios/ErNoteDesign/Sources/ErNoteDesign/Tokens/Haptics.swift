import SwiftUI
#if os(iOS)
import UIKit
#elseif os(watchOS)
import WatchKit
#endif

/// Two haptics, and only for acknowledged changes. Call one after the core has confirmed
/// that recording started or paused. Never call one on the tap itself: a buzz for a start
/// that then fails would tell the clinician audio is being captured when it is not.
public enum Haptics {
    /// The core confirmed that recording started.
    @MainActor
    public static func acknowledgedStart() {
        #if os(iOS)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        #elseif os(watchOS)
        WKInterfaceDevice.current().play(.start)
        #endif
    }

    /// The core confirmed that recording paused.
    @MainActor
    public static func acknowledgedPause() {
        #if os(iOS)
        UIImpactFeedbackGenerator(style: .rigid).impactOccurred()
        #elseif os(watchOS)
        WKInterfaceDevice.current().play(.stop)
        #endif
    }
}
