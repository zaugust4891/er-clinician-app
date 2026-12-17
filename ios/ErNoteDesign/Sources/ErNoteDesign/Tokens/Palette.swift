import SwiftUI

/// Every color in the asset catalog, by name. Each has a light and a dark value in
/// `Resources/Colors.xcassets`. Screens never use these names; they use `Palette` and `Tone`.
enum ColorAsset: String, CaseIterable {
    case surfaceBase = "SurfaceBase"
    case surfaceRaised = "SurfaceRaised"
    case surfaceCard = "SurfaceCard"
    case surfaceInset = "SurfaceInset"
    case surfaceSelected = "SurfaceSelected"
    case surfaceScrim = "SurfaceScrim"

    case lineHairline = "LineHairline"
    case lineBorder = "LineBorder"
    case lineStrong = "LineStrong"

    case inkPrimary = "InkPrimary"
    case inkSecondary = "InkSecondary"
    case inkMeta = "InkMeta"
    case inkDisabled = "InkDisabled"
    case inkOnAccent = "InkOnAccent"

    case accentFill = "AccentFill"
    case accentPressed = "AccentPressed"
    case accentSoft = "AccentSoft"
    case accentText = "AccentText"
    case accentBorder = "AccentBorder"

    case liveText = "SignalLiveText"
    case liveFill = "SignalLiveFill"
    case livePressed = "SignalLivePressed"
    case liveSoft = "SignalLiveSoft"
    case liveBorder = "SignalLiveBorder"

    case cautionText = "SignalCautionText"
    case cautionFill = "SignalCautionFill"
    case cautionSoft = "SignalCautionSoft"
    case cautionBorder = "SignalCautionBorder"

    case okText = "SignalOkText"
    case okFill = "SignalOkFill"
    case okSoft = "SignalOkSoft"
    case okBorder = "SignalOkBorder"

    case infoText = "SignalInfoText"
    case infoFill = "SignalInfoFill"
    case infoSoft = "SignalInfoSoft"
    case infoBorder = "SignalInfoBorder"

    var color: Color { Color(rawValue, bundle: .module) }
}

/// The package's resource bundle, for tests that resolve colors per appearance.
enum ErNoteDesignBundle {
    static let bundle = Bundle.module
}

/// The named colors. Depth is a step along `Surface`, not a shadow.
public enum Palette {
    public enum Surface {
        /// The screen, behind everything.
        public static let base = ColorAsset.surfaceBase.color
        /// Sheets and pinned bars.
        public static let raised = ColorAsset.surfaceRaised.color
        /// Cards and rows.
        public static let card = ColorAsset.surfaceCard.color
        /// Wells: field interiors and quiet tags.
        public static let inset = ColorAsset.surfaceInset.color
        /// A pressed or selected row or segment.
        public static let selected = ColorAsset.surfaceSelected.color
        /// The dimming layer behind a sheet.
        public static let scrim = ColorAsset.surfaceScrim.color
    }

    public enum Line {
        /// Dividers between rows.
        public static let hairline = ColorAsset.lineHairline.color
        /// Card outlines.
        public static let border = ColorAsset.lineBorder.color
        /// Outlines of controls: fields, checkboxes, secondary buttons. 3:1 on every surface.
        public static let strong = ColorAsset.lineStrong.color
    }

    public enum Ink {
        public static let primary = ColorAsset.inkPrimary.color
        public static let secondary = ColorAsset.inkSecondary.color
        /// Small supporting text: times, counts, sources.
        public static let meta = ColorAsset.inkMeta.color
        /// Placeholders and the labels of disabled controls. Still 4.5:1 on its surfaces.
        public static let disabled = ColorAsset.inkDisabled.color
        /// Text on an accent or signal fill.
        public static let onAccent = ColorAsset.inkOnAccent.color
    }

    public enum Accent {
        public static let fill = ColorAsset.accentFill.color
        public static let pressed = ColorAsset.accentPressed.color
        public static let soft = ColorAsset.accentSoft.color
        public static let text = ColorAsset.accentText.color
        public static let border = ColorAsset.accentBorder.color
    }
}

/// A meaning-bearing color family. A tone is never shown alone: pair it with a symbol and a word.
public enum Tone: String, CaseIterable, Sendable {
    case neutral
    case accent
    /// Recording, and critical findings.
    case live
    case caution
    case ok
    case info

    /// Text and symbols in this tone, on a surface or on `soft`.
    public var text: Color { textAsset.color }
    /// A solid fill. Put `Palette.Ink.onAccent` on it.
    public var fill: Color { fillAsset.color }
    /// A quiet tinted background for badges and banners.
    public var soft: Color { softAsset.color }
    public var border: Color { borderAsset.color }

    var textAsset: ColorAsset {
        switch self {
        case .neutral: .inkSecondary
        case .accent: .accentText
        case .live: .liveText
        case .caution: .cautionText
        case .ok: .okText
        case .info: .infoText
        }
    }

    var fillAsset: ColorAsset {
        switch self {
        case .neutral: .inkSecondary
        case .accent: .accentFill
        case .live: .liveFill
        case .caution: .cautionFill
        case .ok: .okFill
        case .info: .infoFill
        }
    }

    var softAsset: ColorAsset {
        switch self {
        case .neutral: .surfaceInset
        case .accent: .accentSoft
        case .live: .liveSoft
        case .caution: .cautionSoft
        case .ok: .okSoft
        case .info: .infoSoft
        }
    }

    var borderAsset: ColorAsset {
        switch self {
        case .neutral: .lineBorder
        case .accent: .accentBorder
        case .live: .liveBorder
        case .caution: .cautionBorder
        case .ok: .okBorder
        case .info: .infoBorder
        }
    }
}

/// The six note phases, each with one tone and one symbol. The names match the Rust core.
public enum NotePhaseToken: String, CaseIterable, Sendable {
    case registered, encountering, idle, finalizing, pendingSignOff, signed

    public var tone: Tone {
        switch self {
        case .registered: .neutral
        case .encountering: .live
        case .idle: .caution
        case .finalizing: .accent
        case .pendingSignOff: .info
        case .signed: .ok
        }
    }

    public var symbol: Symbol {
        switch self {
        case .registered: .phaseRegistered
        case .encountering: .phaseEncountering
        case .idle: .phaseIdle
        case .finalizing: .phaseFinalizing
        case .pendingSignOff: .phasePendingSignOff
        case .signed: .phaseSigned
        }
    }

    public var title: String { Copy.phaseTitle(self) }
}

/// Ambient consent for one visit. Red is kept for recording, so a refusal is a caution.
/// Unknown is where every visit starts, not a problem yet, so it stays neutral.
public enum ConsentToken: String, CaseIterable, Sendable {
    case unknown, granted, declined, revoked

    public var tone: Tone {
        switch self {
        case .unknown: .neutral
        case .granted: .ok
        case .declined, .revoked: .caution
        }
    }

    public var symbol: Symbol {
        switch self {
        case .unknown: .consentUnknown
        case .granted: .consentGranted
        case .declined: .consentDeclined
        case .revoked: .consentRevoked
        }
    }

    public var title: String { Copy.consentTitle(self) }
}

/// One text color on one background that some component draws. The contrast test checks
/// every pair in both appearances. Add a pair here when a component introduces a new one.
struct ContrastPair: Hashable {
    let ink: ColorAsset
    let surface: ColorAsset

    static let all: [ContrastPair] = {
        var pairs: [ContrastPair] = []
        let surfaces: [ColorAsset] = [.surfaceBase, .surfaceRaised, .surfaceCard, .surfaceInset]
        for surface in surfaces {
            for ink in [ColorAsset.inkPrimary, .inkSecondary, .inkMeta, .inkDisabled, .accentText] {
                pairs.append(ContrastPair(ink: ink, surface: surface))
            }
        }
        // Selected rows and segments.
        for ink in [ColorAsset.inkPrimary, .inkSecondary, .inkMeta, .accentText] {
            pairs.append(ContrastPair(ink: ink, surface: .surfaceSelected))
        }
        for tone in Tone.allCases {
            // Badge and banner text on the soft fill, and tone text straight on a surface.
            pairs.append(ContrastPair(ink: tone.textAsset, surface: tone.softAsset))
            // A chosen patient row keeps its status line on the selected surface.
            for surface in [ColorAsset.surfaceBase, .surfaceRaised, .surfaceCard, .surfaceSelected] {
                pairs.append(ContrastPair(ink: tone.textAsset, surface: surface))
            }
            // Banner title, body and detail on the soft fill.
            for ink in [ColorAsset.inkPrimary, .inkSecondary, .inkMeta] {
                pairs.append(ContrastPair(ink: ink, surface: tone.softAsset))
            }
            // Solid badges and buttons.
            pairs.append(ContrastPair(ink: .inkOnAccent, surface: tone.fillAsset))
        }
        pairs.append(ContrastPair(ink: .inkOnAccent, surface: .accentPressed))
        pairs.append(ContrastPair(ink: .inkOnAccent, surface: .livePressed))
        return Array(Set(pairs))
    }()
}
