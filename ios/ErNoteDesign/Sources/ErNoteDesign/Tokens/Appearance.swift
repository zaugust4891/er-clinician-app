import SwiftUI

/// Light or dark (decision UI-1): the app follows the iPhone's setting unless the clinician
/// overrides it. Store the raw value under `storageKey` with `@AppStorage`.
public enum AppearancePreference: String, CaseIterable, Identifiable, Sendable {
    case system, light, dark

    public static let storageKey = "appearancePreference"

    public var id: String { rawValue }

    /// nil follows the device.
    public var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }

    public var title: String { Copy.appearanceTitle(self) }
}

private struct DesignRoot: ViewModifier {
    let appearance: AppearancePreference

    func body(content: Content) -> some View {
        content
            .tint(Palette.Accent.fill)
            // Text may grow with the reader's setting but never shrinks below the default
            // size. This is what keeps the smallest role at 13 pt.
            .dynamicTypeSize(DynamicTypeSize.large...)
            .preferredColorScheme(appearance.colorScheme)
    }
}

public extension View {
    /// Apply once at the root of every scene. Sets the accent tint, the text-size floor and
    /// the light or dark choice.
    func designRoot(appearance: AppearancePreference = .system) -> some View {
        modifier(DesignRoot(appearance: appearance))
    }
}
