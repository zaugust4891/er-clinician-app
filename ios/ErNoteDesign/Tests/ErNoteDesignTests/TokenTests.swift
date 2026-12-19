import SwiftUI
import UIKit
import XCTest
@testable import ErNoteDesign

/// Task 5.1.2: every text-on-surface pair the components use clears 4.5:1, in light and in dark.
final class ContrastTests: XCTestCase {
    private let light = UITraitCollection(userInterfaceStyle: .light)
    private let dark = UITraitCollection(userInterfaceStyle: .dark)

    private func resolved(_ asset: ColorAsset, _ traits: UITraitCollection) throws -> (r: CGFloat, g: CGFloat, b: CGFloat, a: CGFloat) {
        let color = try XCTUnwrap(
            UIColor(named: asset.rawValue, in: ErNoteDesignBundle.bundle, compatibleWith: traits),
            "\(asset.rawValue) is missing from Colors.xcassets"
        ).resolvedColor(with: traits)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        XCTAssertTrue(color.getRed(&r, green: &g, blue: &b, alpha: &a))
        return (r, g, b, a)
    }

    /// WCAG 2 relative luminance.
    private func luminance(_ color: (r: CGFloat, g: CGFloat, b: CGFloat, a: CGFloat)) -> CGFloat {
        func channel(_ value: CGFloat) -> CGFloat {
            value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel(color.r) + 0.7152 * channel(color.g) + 0.0722 * channel(color.b)
    }

    private func contrast(_ ink: ColorAsset, on surface: ColorAsset, _ traits: UITraitCollection) throws -> CGFloat {
        let first = luminance(try resolved(ink, traits))
        let second = luminance(try resolved(surface, traits))
        return (max(first, second) + 0.05) / (min(first, second) + 0.05)
    }

    func testEveryColorHasALightAndADarkValue() throws {
        for asset in ColorAsset.allCases {
            let lightValue = try resolved(asset, light)
            let darkValue = try resolved(asset, dark)
            XCTAssertFalse(
                lightValue == darkValue,
                "\(asset.rawValue) resolves to the same color in light and dark"
            )
        }
    }

    func testTextColorsAreOpaque() throws {
        for pair in ContrastPair.all {
            for traits in [light, dark] {
                XCTAssertEqual(try resolved(pair.ink, traits).a, 1, "\(pair.ink.rawValue) must be opaque")
                XCTAssertEqual(try resolved(pair.surface, traits).a, 1, "\(pair.surface.rawValue) must be opaque")
            }
        }
    }

    func testEveryTextPairMeetsContrastFloor() throws {
        XCTAssertGreaterThan(ContrastPair.all.count, 60)
        for pair in ContrastPair.all {
            for (name, traits) in [("light", light), ("dark", dark)] {
                let ratio = try contrast(pair.ink, on: pair.surface, traits)
                XCTAssertGreaterThanOrEqual(
                    ratio, 4.5,
                    "\(pair.ink.rawValue) on \(pair.surface.rawValue) is \(String(format: "%.2f", ratio)):1 in \(name)"
                )
            }
        }
    }

    /// Control outlines are not text, but they must still be findable: 3:1 (WCAG 1.4.11).
    func testControlOutlinesMeetNonTextContrast() throws {
        let surfaces: [ColorAsset] = [.surfaceBase, .surfaceRaised, .surfaceCard, .surfaceInset]
        for outline in [ColorAsset.lineStrong, .accentFill] {
            for surface in surfaces {
                for (name, traits) in [("light", light), ("dark", dark)] {
                    let ratio = try contrast(outline, on: surface, traits)
                    XCTAssertGreaterThanOrEqual(
                        ratio, 3,
                        "\(outline.rawValue) on \(surface.rawValue) is \(String(format: "%.2f", ratio)):1 in \(name)"
                    )
                }
            }
        }
    }
}

final class TypeRoleTests: XCTestCase {
    private func uiStyle(_ style: Font.TextStyle) -> UIFont.TextStyle {
        switch style {
        case .largeTitle: .largeTitle
        case .title: .title1
        case .title2: .title2
        case .title3: .title3
        case .headline: .headline
        case .subheadline: .subheadline
        case .body: .body
        case .callout: .callout
        case .footnote: .footnote
        case .caption: .caption1
        case .caption2: .caption2
        @unknown default: .body
        }
    }

    func testThereAreTwelveRoles() {
        XCTAssertEqual(TypeRole.allCases.count, 12)
    }

    func testThePatientOnTheRecordScreenIsTheLargestRole() {
        let defaultSize = UITraitCollection(preferredContentSizeCategory: .large)
        func size(_ role: TypeRole) -> CGFloat {
            UIFont.preferredFont(forTextStyle: uiStyle(role.textStyle), compatibleWith: defaultSize).pointSize
        }
        for role in TypeRole.allCases where role != .heroData {
            XCTAssertGreaterThan(size(.heroData), size(role), role.rawValue)
        }
    }

    func testEveryRoleMeetsTheFloorAtExtraSmall() {
        let smallest = UITraitCollection(preferredContentSizeCategory: .extraSmall)
        for role in TypeRole.allCases {
            let size = UIFont.preferredFont(forTextStyle: uiStyle(role.textStyle), compatibleWith: smallest).pointSize
            XCTAssertGreaterThanOrEqual(size, 13, role.rawValue)
        }
    }

    func testNoRoleIsSmallerThanThirteenPointsAtTheDefaultSize() {
        let defaultSize = UITraitCollection(preferredContentSizeCategory: .large)
        for role in TypeRole.allCases {
            let size = UIFont.preferredFont(forTextStyle: uiStyle(role.textStyle), compatibleWith: defaultSize).pointSize
            XCTAssertGreaterThanOrEqual(size, 13, "\(role.rawValue) is \(size) pt")
        }
    }

    func testEveryRoleGrowsAtTheLargestAccessibilitySize() {
        let defaultSize = UITraitCollection(preferredContentSizeCategory: .large)
        let largest = UITraitCollection(preferredContentSizeCategory: .accessibilityExtraExtraExtraLarge)
        for role in TypeRole.allCases {
            let style = uiStyle(role.textStyle)
            let base = UIFont.preferredFont(forTextStyle: style, compatibleWith: defaultSize).pointSize
            let grown = UIFont.preferredFont(forTextStyle: style, compatibleWith: largest).pointSize
            XCTAssertGreaterThan(grown, base, "\(role.rawValue) does not follow Dynamic Type")
        }
    }

    func testOnlyShortLabelRolesAreUppercase() {
        let uppercase = TypeRole.allCases.filter { $0.textCase == .uppercase }
        XCTAssertEqual(Set(uppercase), [.sectionHeader, .label, .button])
    }
}

final class SymbolTests: XCTestCase {
    /// Task 5.1.5: a misspelled symbol name draws nothing, silently.
    func testEverySymbolExists() {
        for symbol in Symbol.allCases {
            XCTAssertNotNil(UIImage(systemName: symbol.rawValue), "\(symbol.rawValue) is not an SF Symbol")
        }
    }

    func testEveryPhaseHasItsOwnSymbolAndATitle() {
        let symbols = NotePhaseToken.allCases.map(\.symbol)
        XCTAssertEqual(Set(symbols).count, NotePhaseToken.allCases.count)
        for phase in NotePhaseToken.allCases {
            XCTAssertFalse(phase.title.isEmpty)
        }
    }
}

final class MetricsAndMotionTests: XCTestCase {
    func testControlHeights() {
        XCTAssertEqual(Metrics.Control.minimum, 44)
        XCTAssertEqual(Metrics.Control.primary, 52)
        XCTAssertEqual(Metrics.Control.hero, 60)
    }

    func testReduceMotionMeansNoAnimation() {
        for duration in Motion.Duration.allCases {
            XCTAssertNil(Motion.animation(duration, reduceMotion: true))
            XCTAssertNotNil(Motion.animation(duration, reduceMotion: false))
        }
    }

    func testAppearancePreferenceMapsToColorScheme() {
        XCTAssertNil(AppearancePreference.system.colorScheme)
        XCTAssertEqual(AppearancePreference.light.colorScheme, .light)
        XCTAssertEqual(AppearancePreference.dark.colorScheme, .dark)
    }
}
