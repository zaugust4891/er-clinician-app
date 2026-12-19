#if DEBUG && os(iOS)
import SwiftUI

struct ColorGalleryPage: View {
    var body: some View {
        ScreenScaffold(title: "Color", subtitle: "Light and dark values for every token") {
            GallerySection("Surface") {
                swatch("Base", "The screen", Palette.Surface.base)
                swatch("Raised", "Sheets and pinned bars", Palette.Surface.raised)
                swatch("Card", "Cards and rows", Palette.Surface.card)
                swatch("Inset", "Field interiors, quiet tags", Palette.Surface.inset)
                swatch("Selected", "Pressed or selected", Palette.Surface.selected)
            }
            GallerySection("Line") {
                swatch("Hairline", "Dividers", Palette.Line.hairline)
                swatch("Border", "Card outlines", Palette.Line.border)
                swatch("Strong", "Control outlines, 3:1", Palette.Line.strong)
            }
            GallerySection("Ink") {
                ink("Primary", Palette.Ink.primary)
                ink("Secondary", Palette.Ink.secondary)
                ink("Meta", Palette.Ink.meta)
                ink("Disabled and placeholder", Palette.Ink.disabled)
            }
            GallerySection("Accent") {
                swatch("Fill", "The next action, the selection", Palette.Accent.fill)
                swatch("Pressed", "The fill while touched", Palette.Accent.pressed)
                swatch("Soft", "Selected chip background", Palette.Accent.soft)
                swatch("Text", "Text buttons and links", Palette.Accent.text)
            }
            GallerySection("Tones") {
                ForEach(Tone.allCases, id: \.self) { tone in
                    toneRow(tone)
                }
            }
        }
    }

    private func swatch(_ name: String, _ use: String, _ color: Color) -> some View {
        HStack(spacing: Metrics.Space.md) {
            RoundedRectangle(cornerRadius: Metrics.Radius.field, style: .continuous)
                .fill(color)
                .overlay {
                    RoundedRectangle(cornerRadius: Metrics.Radius.field, style: .continuous)
                        .strokeBorder(Palette.Line.strong, lineWidth: Metrics.Stroke.hairline)
                }
                .frame(width: Metrics.Control.minimum, height: Metrics.Control.minimum)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Metrics.Space.hair) {
                Text(name).typeRole(.headline).foregroundStyle(Palette.Ink.primary)
                Text(use).typeRole(.meta).foregroundStyle(Palette.Ink.meta)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func ink(_ name: String, _ color: Color) -> some View {
        Card {
            Text(name).typeRole(.body).foregroundStyle(color)
        }
    }

    private func toneRow(_ tone: Tone) -> some View {
        HStack(spacing: Metrics.Space.sm) {
            Badge(tone.rawValue, symbol: symbol(for: tone), tone: tone)
            Badge(tone.rawValue, symbol: symbol(for: tone), tone: tone, style: .solid)
            Spacer(minLength: 0)
            Text("text on surface")
                .typeRole(.meta)
                .foregroundStyle(tone.text)
        }
    }

    private func symbol(for tone: Tone) -> Symbol {
        switch tone {
        case .neutral: .phaseRegistered
        case .accent: .phaseFinalizing
        case .live: .phaseEncountering
        case .caution: .caution
        case .ok: .success
        case .info: .info
        }
    }
}

struct TypeGalleryPage: View {
    var body: some View {
        ScreenScaffold(title: "Type roles", subtitle: "System fonts · nothing under 13 pt") {
            ForEach(TypeRole.allCases, id: \.self) { role in
                VStack(alignment: .leading, spacing: Metrics.Space.xs) {
                    Text(sample(for: role))
                        .typeRole(role)
                        .foregroundStyle(Palette.Ink.primary)
                    GalleryNote(role.rawValue)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func sample(for role: TypeRole) -> String {
        switch role {
        case .screenTitle: "Shift board"
        case .sectionHeader: "Chart data"
        case .title: "abdomen pain"
        case .headline: "Encounter 2"
        case .body: "Server unreachable. 4 events queued locally."
        case .prose: "Synthetic example. 38-year-old presenting with right lower quadrant abdominal pain, onset roughly 8 hours ago, now 7/10 and localized."
        case .label: "Pending sign-off"
        case .button: "Generate MDM"
        case .data: "0.08 ng/mL"
        case .largeData: "04:12"
        case .heroData: "RM 7"
        case .meta: "2 enc · 1h 26m"
        }
    }
}

struct MetricsGalleryPage: View {
    private let spaces: [(String, CGFloat)] = [
        ("hair", Metrics.Space.hair), ("xs", Metrics.Space.xs), ("sm", Metrics.Space.sm),
        ("md", Metrics.Space.md), ("lg", Metrics.Space.lg), ("xl", Metrics.Space.xl),
        ("xxl", Metrics.Space.xxl), ("xxxl", Metrics.Space.xxxl)
    ]
    private let radii: [(String, CGFloat)] = [
        ("chip", Metrics.Radius.chip), ("field", Metrics.Radius.field), ("control", Metrics.Radius.control),
        ("card", Metrics.Radius.card), ("sheet", Metrics.Radius.sheet)
    ]
    private let controls: [(String, CGFloat)] = [
        ("minimum", Metrics.Control.minimum), ("primary", Metrics.Control.primary), ("hero", Metrics.Control.hero)
    ]

    var body: some View {
        ScreenScaffold(title: "Metrics", subtitle: "Points") {
            GallerySection("Spacing") {
                ForEach(spaces, id: \.0) { name, value in
                    measure(name, value) {
                        Rectangle().fill(Palette.Accent.fill).frame(width: value, height: Metrics.Space.lg)
                    }
                }
            }
            GallerySection("Radius") {
                ForEach(radii, id: \.0) { name, value in
                    measure(name, value) {
                        RoundedRectangle(cornerRadius: value, style: .continuous)
                            .strokeBorder(Palette.Line.strong, lineWidth: Metrics.Stroke.emphasis)
                            .frame(width: Metrics.Control.minimum, height: Metrics.Control.minimum)
                    }
                }
            }
            GallerySection("Control height") {
                ForEach(controls, id: \.0) { name, value in
                    measure(name, value) {
                        RoundedRectangle(cornerRadius: Metrics.Radius.control, style: .continuous)
                            .fill(Palette.Surface.selected)
                            .frame(width: 120, height: value)
                    }
                }
            }
        }
    }

    private func measure<Sample: View>(_ name: String, _ value: CGFloat, @ViewBuilder sample: () -> Sample) -> some View {
        HStack(spacing: Metrics.Space.md) {
            Text(name)
                .typeRole(.body)
                .foregroundStyle(Palette.Ink.primary)
            Text(value, format: .number)
                .typeRole(.data)
                .foregroundStyle(Palette.Ink.secondary)
            Spacer(minLength: 0)
            sample().accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
    }
}

struct MotionGalleryPage: View {
    @State private var isOn = false

    var body: some View {
        ScreenScaffold(title: "Motion and haptics", subtitle: "Motion shows a change of state") {
            GallerySection("Recording pulse") {
                HStack(spacing: Metrics.Space.md) {
                    RecordingPulse()
                    Text("Recording RM 7")
                        .typeRole(.headline)
                        .foregroundStyle(Palette.Ink.primary)
                }
                GalleryNote("The only ambient loop. A still dot in a ring under Reduce Motion.")
            }
            GallerySection("Generating sweep") {
                VStack(alignment: .leading, spacing: Metrics.Space.sm) {
                    Text("Generating MDM from 3 encounters")
                        .typeRole(.body)
                        .foregroundStyle(Palette.Ink.primary)
                    GeneratingSweep()
                }
                GalleryNote("No percentage: the server does not report one.")
            }
            GallerySection("State change") {
                Card(isOn ? .active : .standard) {
                    Text(isOn ? "Active" : "Standard")
                        .typeRole(.headline)
                        .foregroundStyle(Palette.Ink.primary)
                }
                .motion(.base, value: isOn)
                ActionButton("Change state", kind: .secondary) { isOn.toggle() }
                GalleryNote("200 ms, one easing. Instant under Reduce Motion.")
            }
            GallerySection("Durations") {
                KeyValueList(Motion.Duration.allCases.map { duration in
                    KeyValueItem(name(of: duration), "\(Int(duration.rawValue * 1000)) ms", isMeasured: true)
                })
            }
            GallerySection("Haptics") {
                ActionButton("Play start", kind: .secondary) { Haptics.acknowledgedStart() }
                ActionButton("Play pause", kind: .secondary) { Haptics.acknowledgedPause() }
                GalleryNote("Acknowledged start, then acknowledged pause.")
                GalleryNote("Screens play these only after the core confirms. A device is needed to feel them.")
            }
        }
    }

    private func name(of duration: Motion.Duration) -> String {
        switch duration {
        case .instant: "Instant: press"
        case .fast: "Fast: selection"
        case .base: "Base: state change"
        case .slow: "Slow: large surfaces"
        }
    }
}

struct SymbolGalleryPage: View {
    private let columns = [GridItem(.adaptive(minimum: 104), spacing: Metrics.Space.sm, alignment: .top)]

    var body: some View {
        ScreenScaffold(title: "Symbols", subtitle: "One SF Symbol per meaning") {
            LazyVGrid(columns: columns, spacing: Metrics.Space.sm) {
                ForEach(Symbol.allCases, id: \.self) { symbol in
                    VStack(spacing: Metrics.Space.sm) {
                        symbol.image
                            .font(TypeRole.title.font)
                            .foregroundStyle(Palette.Ink.primary)
                            .frame(height: Metrics.Space.xxl)
                            .accessibilityHidden(true)
                        Text(String(describing: symbol))
                            .typeRole(.meta)
                            .foregroundStyle(Palette.Ink.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, Metrics.Space.md)
                }
            }
        }
    }
}
#endif
