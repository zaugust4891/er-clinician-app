#if DEBUG && os(iOS)
import SwiftUI

/// Debug only: every token and component in every state, in one place.
///
/// Open it from the app's Debug toolbar, or launch straight into it with
/// `-ErNoteDesignGallery index` (or a page name, such as `-ErNoteDesignGallery buttons`).
/// All text in it is synthetic.
public struct ComponentGallery: View {
    /// The launch argument that opens the gallery. Its value names a page, or `index`.
    public static let launchArgument = "ErNoteDesignGallery"

    @AppStorage(AppearancePreference.storageKey) private var appearanceRaw = AppearancePreference.system.rawValue
    @State private var usesLargestType = false
    @State private var reducesMotion = false
    @State private var path: [GalleryPage]
    @Environment(\.reduceMotionOverride) private var inheritedMotionOverride
    private let onClose: (() -> Void)?

    public init(initialPage: String? = nil, onClose: (() -> Void)? = nil) {
        _path = State(initialValue: initialPage.flatMap(GalleryPage.init(rawValue:)).map { [$0] } ?? [])
        self.onClose = onClose
    }

    private var appearance: Binding<AppearancePreference> {
        Binding(
            get: { AppearancePreference(rawValue: appearanceRaw) ?? .system },
            set: { appearanceRaw = $0.rawValue }
        )
    }

    public var body: some View {
        NavigationStack(path: $path) {
            index
                .navigationDestination(for: GalleryPage.self) { page in
                    page.destination
                }
        }
        .environment(\.reduceMotionOverride, reducesMotion ? true : inheritedMotionOverride)
        .galleryTypeSize(largest: usesLargestType)
        .designRoot(appearance: appearance.wrappedValue)
    }

    private var index: some View {
        ScreenScaffold(
            title: "Components",
            subtitle: "Debug gallery · synthetic content",
            titleDisplay: .large
        ) {
            SegmentedChoice(
                "Appearance",
                options: AppearancePreference.allCases.map { .init($0, title: $0.title) },
                selection: appearance
            )
            ToggleRow("Largest text size", detail: "Accessibility size 5, for this gallery only", isOn: $usesLargestType)
            ToggleRow("Reduce Motion", detail: "Stills the recording pulse and the sweep", isOn: $reducesMotion)

            ForEach(GalleryPage.Group.allCases) { group in
                GallerySection(group.title) {
                    RowGroup(GalleryPage.allCases.filter { $0.group == group }) { page in
                        ChoiceRow(title: page.title, detail: page.detail, isGrouped: true) {
                            path.append(page)
                        }
                        .accessibilityIdentifier("gallery.\(page.rawValue)")
                    }
                }
            }
        }
        .toolbar {
            if let onClose {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", action: onClose)
                }
            }
        }
    }
}

enum GalleryPage: String, CaseIterable, Identifiable, Hashable {
    case colors, type, metrics, motion, symbols
    case buttons, badges, banners, lists, tiles, empty, timeline, patients, patientBanner, noteSection, documentReader
    case encounterRow, dataRow, consent, recorder
    case scaffolds, segments
    case fields, choices

    enum Group: String, CaseIterable, Identifiable {
        case tokens, primitives, clinical, frames, forms

        var id: String { rawValue }

        var title: String {
            switch self {
            case .tokens: "Tokens"
            case .primitives: "Primitives"
            case .clinical: "Clinical"
            case .frames: "Frames"
            case .forms: "Form kit"
            }
        }
    }

    var id: String { rawValue }

    var group: Group {
        switch self {
        case .colors, .type, .metrics, .motion, .symbols: .tokens
        case .buttons, .badges, .banners, .lists, .tiles, .empty, .timeline: .primitives
        case .patients, .patientBanner, .noteSection, .documentReader, .encounterRow, .dataRow, .consent, .recorder: .clinical
        case .scaffolds, .segments: .frames
        case .fields, .choices: .forms
        }
    }

    var title: String {
        switch self {
        case .colors: "Color"
        case .type: "Type roles"
        case .metrics: "Metrics"
        case .motion: "Motion and haptics"
        case .symbols: "Symbols"
        case .buttons: "Buttons"
        case .badges: "Cards and badges"
        case .patients: "Patient rows"
        case .patientBanner: "Patient banner"
        case .noteSection: "Note section card"
        case .documentReader: "Document reader"
        case .encounterRow: "Encounter rows"
        case .dataRow: "Data rows"
        case .consent: "Consent and mode"
        case .recorder: "Recorder"
        case .banners: "Status banner"
        case .lists: "Fact list and key-value list"
        case .tiles: "Stat tiles"
        case .empty: "Empty state"
        case .timeline: "Timeline list"
        case .scaffolds: "Scaffolds and action dock"
        case .segments: "Segment bar"
        case .fields: "Fields and validation"
        case .choices: "Choices"
        }
    }

    var detail: String {
        switch self {
        case .colors: "Surface, line, ink, accent, six tones"
        case .type: "\(TypeRole.allCases.count) roles, each a Dynamic Type style"
        case .metrics: "Spacing, radii, 44 / 52 / 60 pt controls"
        case .motion: "4 durations, the pulse, the sweep, 2 haptics"
        case .symbols: "\(Symbol.allCases.count) meanings, one symbol each"
        case .buttons: "Primary, secondary, text, live"
        case .badges: "3 card emphases, the 6 note phases"
        case .patients: "Board, switcher and closeout"
        case .patientBanner: "Workspace header, 4 consent states"
        case .noteSection: "Read-only text, its sources, work in flight"
        case .documentReader: "Plain text, exactly as it is copied"
        case .encounterRow: "\(EncounterStatusToken.allCases.count) audio states in a timeline"
        case .dataRow: "Categories, values, flags and badges"
        case .consent: "4 consent states, answers, the mode lock"
        case .recorder: "The record screen's hero, recording and stopped"
        case .banners: "Info, caution, critical, success, live"
        case .lists: "What still works; what will be signed"
        case .tiles: "Counts with a label and a detail"
        case .empty: "With and without an action"
        case .timeline: "A time gutter beside any row"
        case .scaffolds: "Screen, sheet, pinned banner, dock"
        case .segments: "Underline tabs and filter chips"
        case .fields: "Label, help, error, multiline"
        case .choices: "Segments, switch, chips, rows, attestation"
        }
    }

    @ViewBuilder
    var destination: some View {
        switch self {
        case .colors: ColorGalleryPage()
        case .type: TypeGalleryPage()
        case .metrics: MetricsGalleryPage()
        case .motion: MotionGalleryPage()
        case .symbols: SymbolGalleryPage()
        case .buttons: ButtonGalleryPage()
        case .badges: BadgeGalleryPage()
        case .patients: PatientRowGalleryPage()
        case .patientBanner: PatientBannerGalleryPage()
        case .noteSection: NoteSectionGalleryPage()
        case .documentReader: DocumentReaderGalleryPage()
        case .encounterRow: EncounterRowGalleryPage()
        case .dataRow: DataRowGalleryPage()
        case .consent: ConsentGalleryPage()
        case .recorder: RecorderGalleryPage()
        case .banners: BannerGalleryPage()
        case .lists: ListGalleryPage()
        case .tiles: TileGalleryPage()
        case .empty: EmptyGalleryPage()
        case .timeline: TimelineGalleryPage()
        case .scaffolds: ScaffoldGalleryPage()
        case .segments: SegmentGalleryPage()
        case .fields: FieldGalleryPage()
        case .choices: ChoiceGalleryPage()
        }
    }
}

/// A group of samples under one uppercase heading.
struct GallerySection<Content: View>: View {
    private let title: String
    private let content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.Space.md) {
            Text(title)
                .typeRole(.sectionHeader)
                .foregroundStyle(Palette.Ink.meta)
                .accessibilityAddTraits(.isHeader)
            content
        }
        .padding(.top, Metrics.Space.md)
    }
}

/// A caption under a sample that names the state it shows.
struct GalleryNote: View {
    private let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .typeRole(.meta)
            .foregroundStyle(Palette.Ink.meta)
    }
}

private extension View {
    @ViewBuilder
    func galleryTypeSize(largest: Bool) -> some View {
        if largest {
            dynamicTypeSize(.accessibility5)
        } else {
            self
        }
    }
}

#Preview("Dark") {
    ComponentGallery().preferredColorScheme(.dark)
}

#Preview("Light") {
    ComponentGallery().preferredColorScheme(.light)
}

#Preview("Largest type") {
    ComponentGallery(initialPage: GalleryPage.banners.rawValue)
        .dynamicTypeSize(.accessibility5)
}

#Preview("Reduce Motion") {
    ComponentGallery(initialPage: GalleryPage.motion.rawValue)
        .environment(\.reduceMotionOverride, true)
}
#endif
