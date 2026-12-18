#if DEBUG && os(iOS)
import SwiftUI

struct ButtonGalleryPage: View {
    var body: some View {
        ScreenScaffold(title: "Buttons", subtitle: "4 kinds · 44, 52 and 60 pt") {
            GallerySection("Primary, 52 pt") {
                ActionButton("Generate MDM") {}
                ActionButton("Add patient", symbol: .add) {}
                ActionButton("Generate MDM", isWorking: true) {}
                GalleryNote("Working: keeps its look, shows a spinner, ignores taps.")
                ActionButton("Generate MDM") {}.disabled(true)
                GalleryNote("Disabled. On a screen, the reason sits beside it.")
            }
            GallerySection("Secondary") {
                ActionButton("Add data", kind: .secondary) {}
                ActionButton("Add data", kind: .secondary) {}.disabled(true)
            }
            GallerySection("Live, 60 pt") {
                ActionButton("Record", symbol: .record, kind: .live, size: .hero) {}
                ActionButton("Pause", symbol: .pause, kind: .live, size: .hero) {}
                ActionButton("Record", symbol: .record, kind: .live, size: .hero) {}.disabled(true)
            }
            GallerySection("Text, 44 pt") {
                ActionButton("Use solo dictation", symbol: .soloDictation, kind: .text, size: .compact) {}
                ActionButton("Use solo dictation", kind: .text, size: .compact) {}.disabled(true)
            }
            GallerySection("Compact, 44 pt") {
                HStack(spacing: Metrics.Space.sm) {
                    ActionButton("Copy", symbol: .copy, kind: .secondary, size: .compact) {}
                    ActionButton("Share", symbol: .share, kind: .secondary, size: .compact) {}
                }
            }
        }
    }
}

struct BadgeGalleryPage: View {
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        ScreenScaffold(title: "Cards and badges") {
            GallerySection("Note phases") {
                let pair = size.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: Metrics.Space.sm))
                    : AnyLayout(HStackLayout(spacing: Metrics.Space.md))
                ForEach(NotePhaseToken.allCases, id: \.self) { phase in
                    pair {
                        PhaseBadge(phase)
                            .accessibilityIdentifier("phase.full")
                            .frame(maxWidth: .infinity, alignment: .leading)
                        PhaseBadge(phase, variant: .compact)
                            .accessibilityIdentifier("phase.compact")
                    }
                }
            }
            GallerySection("Solid and count") {
                HStack(spacing: Metrics.Space.sm) {
                    Badge("Abnormal", symbol: .caution, tone: .caution, style: .solid)
                    Badge("Critical", symbol: .critical, tone: .live, style: .solid)
                    Badge("11")
                }
            }
            GallerySection("Card") {
                Card {
                    sample("Standard", "The default container for a row or a block.")
                }
                Card(.active) {
                    VStack(alignment: .leading, spacing: Metrics.Space.sm) {
                        Badge("Recording", symbol: .phaseEncountering, tone: .live)
                        sample("Active", "A 2 pt accent border, and the state in words.")
                    }
                }
                Card(.inset) {
                    sample("Inset", "A quiet well for quoted or raw text.")
                }
            }
            GallerySection("Tag beside figures") {
                Card {
                    let figures = size.isAccessibilitySize
                        ? AnyLayout(VStackLayout(alignment: .leading, spacing: Metrics.Space.sm))
                        : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: Metrics.Space.md))
                    figures {
                        Text("RM 12")
                            .typeRole(.largeData)
                            .foregroundStyle(Palette.Ink.primary)
                        VStack(alignment: .leading, spacing: Metrics.Space.xs) {
                            figures {
                                Text("abdomen pain")
                                    .typeRole(.headline)
                                    .foregroundStyle(Palette.Ink.primary)
                                if !size.isAccessibilitySize { Spacer(minLength: Metrics.Space.sm) }
                                Text("1h 22m")
                                    .typeRole(.data)
                                    .foregroundStyle(Palette.Ink.secondary)
                            }
                            PhaseBadge(.pendingSignOff)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
                GalleryNote("The signature: a state in words beside measured figures. Board rows start here.")
            }
        }
    }

    private func sample(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: Metrics.Space.xs) {
            Text(title).typeRole(.headline).foregroundStyle(Palette.Ink.primary)
            Text(text).typeRole(.body).foregroundStyle(Palette.Ink.secondary)
        }
    }
}

struct BannerGalleryPage: View {
    var body: some View {
        ScreenScaffold(title: "Status banner", subtitle: "5 kinds · inline and pinned") {
            StatusBanner(
                .live,
                title: "Recording RM 7 · 04:12",
                placement: .pinned
            )
        } content: {
            GalleryNote("Pinned: the live strip above. Inline: the rest.")
            StatusBanner(
                .caution,
                title: Copy.Workspace.recording("RM 7"), message: Copy.Workspace.reading("RM 4"),
                primaryAction: .init(Copy.Workspace.pause("RM 7")) {},
                secondaryAction: .init(Copy.Workspace.switchRecording(to: "RM 4")) {}
            )
            StatusBanner(
                .info,
                title: "3 changes since this draft",
                message: "2 results and 1 medication were added after the MDM was generated.",
                primaryAction: .init("Review changes") {}
            )
            StatusBanner(
                .caution,
                title: "Server unreachable. 4 events queued locally.",
                message: "Recording and chart entry continue. MDM generation waits for a connection.",
                detail: "Last sync 01:14"
            )
            StatusBanner(
                .critical,
                title: "Microphone access is off",
                message: "Turn it on in Settings → Privacy & Security → Microphone.",
                primaryAction: .init("Open Settings") {}
            )
            StatusBanner(
                .success,
                title: "Note signed",
                message: "Signing locked the note. Results can no longer be added.",
                detail: "Signed 01:52 on this phone"
            )
            StatusBanner(.info, title: "Draft. Not reviewed.")
        }
    }
}

struct ListGalleryPage: View {
    var body: some View {
        ScreenScaffold(title: "Lists") {
            GallerySection("Fact list") {
                FactList([
                    Fact("Saved", symbol: .success, tone: .ok, text: "4 min 10 s of audio, in 9 chunks"),
                    Fact("Lost", symbol: .critical, tone: .live, text: "The last 6 seconds before the app closed"),
                    Fact("Open", symbol: .caution, tone: .caution, text: "Encounter 3 has not been resumed")
                ])
            }
            GallerySection("Key-value list") {
                KeyValueList([
                    KeyValueItem("Patient", "RM 12 · abdomen pain"),
                    KeyValueItem("Encounters", "2", isMeasured: true),
                    KeyValueItem("Sections", "HPI, Physical exam, Medical decision making"),
                    KeyValueItem("Disposition", "Discharge")
                ])
            }
        }
    }
}

struct TileGalleryPage: View {
    var body: some View {
        ScreenScaffold(title: "Stat tiles", subtitle: "Two columns · one at accessibility sizes") {
            StatTileGrid {
                StatTile(label: "Results", value: "4", detail: "1 abnormal", detailSymbol: .caution, detailTone: .caution)
                StatTile(label: "Medications", value: "3", detail: "2 given in ED")
                StatTile(label: "Diagnoses", value: "1", detail: "Primary set")
                StatTile(label: "Disposition", value: "Not set", valueTone: .caution, detail: Copy.Overview.dispositionWhy, detailSymbol: .caution, detailTone: .caution)
            }
            GallerySection("Closeout") {
                StatTileGrid {
                    StatTile(label: "Signed", value: "3", detailSymbol: nil)
                    StatTile(label: "Unsigned", value: "2", detail: "Sign before leaving", detailSymbol: .caution, detailTone: .caution)
                }
            }
        }
    }
}

struct EmptyGalleryPage: View {
    var body: some View {
        ScreenScaffold(title: "Empty state") {
            EmptyState(
                title: "No patients on this shift",
                message: "Add a patient to start the roster. A chief complaint and a room label are enough.",
                actionTitle: "Add patient",
                action: {}
            )
            Rectangle().fill(Palette.Line.hairline).frame(height: Metrics.Stroke.hairline)
            EmptyState(
                symbol: .lab,
                title: "No chart data",
                message: "Results, medications and diagnoses appear here as you add them."
            )
        }
    }
}

struct TimelineGalleryPage: View {
    private struct Entry: Identifiable {
        let id: Int
        let time: String
        let duration: String
        let title: String
        let detail: String
    }

    private let entries = [
        Entry(id: 2, time: "00:41", duration: "5m 11s", title: "Encounter 2", detail: "Re-evaluation after results"),
        Entry(id: 1, time: "23:58", duration: "7m 30s", title: "Encounter 1", detail: "Initial assessment")
    ]

    var body: some View {
        ScreenScaffold(title: "Timeline list", subtitle: "Synthetic encounters") {
            TimelineList(entries, stamp: { TimelineStamp($0.time, detail: $0.duration) }) { entry in
                VStack(alignment: .leading, spacing: Metrics.Space.xs) {
                    HStack(spacing: Metrics.Space.sm) {
                        Text(entry.title)
                            .typeRole(.headline)
                            .foregroundStyle(Palette.Ink.primary)
                        Badge("Ambient", symbol: .ambient)
                    }
                    Text(entry.detail)
                        .typeRole(.body)
                        .foregroundStyle(Palette.Ink.secondary)
                }
            }
        }
    }
}

struct ScaffoldGalleryPage: View {
    @State private var showsSheet = false

    var body: some View {
        ScreenScaffold(
            title: "abdomen pain",
            subtitle: "RM 12 · 2 encounters · 1h 22m",
            dock: ActionDock(
                primary: DockAction("Generate MDM", isEnabled: false) {},
                secondary: DockAction("Add data", kind: .secondary) { showsSheet = true },
                caption: "Set a disposition or add a result first. There is nothing to generate from yet."
            )
        ) {
            GalleryNote("This page is a screen scaffold: title and subtitle in the bar, content, and a dock with a disabled primary action and its reason.")
            GallerySection("Dock, one action at 60 pt") {
                ActionDock(primary: DockAction("Pause", symbol: .pause, kind: .live) {}, primarySize: .hero)
            }
            GallerySection("Dock, working") {
                ActionDock(primary: DockAction("Sign", isWorking: true) {})
            }
            GallerySection("Sheet") {
                ActionButton("Add result", kind: .secondary) { showsSheet = true }
                GalleryNote("Opens the lab result sheet.")
            }
        }
        .sheet(isPresented: $showsSheet) {
            LabResultSheetSample { showsSheet = false }
        }
    }
}

/// The lab result form, as a sample of `SheetScaffold`, the form kit and `FormCheck`.
private struct LabResultSheetSample: View {
    let onClose: () -> Void
    @State private var name = ""
    @State private var value = ""
    @State private var unit = ""
    @State private var isAbnormal = false
    @State private var didSubmit = false

    private var check: FormCheck {
        var check = FormCheck()
        check.require("test name", name)
        check.require("value", value)
        check.require("unit", unit)
        return check
    }

    var body: some View {
        SheetScaffold(
            title: "Lab result",
            subtitle: "RM 12 · abdomen pain",
            dock: ActionDock(
                primary: DockAction("Add result", isEnabled: check.isComplete) {
                    didSubmit = true
                    onClose()
                },
                caption: check.caption
            ),
            onCancel: onClose
        ) {
            LabeledField("Test name", text: $name, prompt: "Troponin I")
            HStack(alignment: .top, spacing: Metrics.Space.md) {
                LabeledField("Value", text: $value, prompt: "0.08", isMeasured: true, keyboard: .decimalPad)
                LabeledField("Unit", text: $unit, prompt: "ng/mL", isMeasured: true)
            }
            ToggleRow("Abnormal", detail: "Outside the reference range", isOn: $isAbnormal)
        }
    }
}

struct SegmentGalleryPage: View {
    private enum Tab: Hashable { case overview, chart, note }
    private enum Filter: Hashable { case all, review, signed }

    @State private var tab = Tab.overview
    @State private var filter = Filter.all

    var body: some View {
        ScreenScaffold(title: "Segment bar") {
            GallerySection("Underline") {
                SegmentBar(
                    [
                        SegmentItem(Tab.overview, title: "Overview"),
                        SegmentItem(Tab.chart, title: "Chart data", count: 11),
                        SegmentItem(Tab.note, title: "Note")
                    ],
                    selection: $tab
                )
            }
            GallerySection("Chip") {
                SegmentBar(
                    [
                        SegmentItem(Filter.all, title: "All", count: 5),
                        SegmentItem(Filter.review, title: "Needs review", count: 2),
                        SegmentItem(Filter.signed, title: "Signed", count: 0)
                    ],
                    selection: $filter,
                    style: .chip
                )
            }
        }
    }
}

struct FieldGalleryPage: View {
    @State private var empty = ""
    @State private var filled = "Troponin I"
    @State private var value = "0.08"
    @State private var unit = "ng/mL"
    @State private var invalid = "abc"
    @State private var entry = "Cardiology consulted, agrees with observation admission for serial troponins."

    var body: some View {
        ScreenScaffold(title: "Fields and validation") {
            GallerySection("Empty, with an example") {
                LabeledField("Test name", text: $empty, prompt: "Troponin I")
            }
            GallerySection("Filled, with help") {
                LabeledField("Test name", text: $filled, helper: "As it should read in the note")
            }
            GallerySection("Measured") {
                HStack(alignment: .top, spacing: Metrics.Space.md) {
                    LabeledField("Value", text: $value, isMeasured: true, keyboard: .decimalPad)
                    LabeledField("Unit", text: $unit, isMeasured: true)
                }
            }
            GallerySection("Error") {
                LabeledField("Value", text: $invalid, error: "Enter a number, such as 0.08.", isMeasured: true)
            }
            GallerySection("Multiline") {
                MultilineField("Entry", text: $entry, helper: "One line per item. Stored as written.")
            }
            GallerySection("Submit names what is missing") {
                GalleryNote("Open Scaffolds and action dock, then the lab result sheet, to see the caption change as fields are filled.")
            }
        }
    }
}

struct ChoiceGalleryPage: View {
    private enum Kind: Hashable { case givenInED, home }
    private enum Dispo: String, CaseIterable, Hashable { case discharge, admit, transfer }

    @State private var kind = Kind.givenInED
    @State private var isAbnormal = true
    @State private var disposition = Dispo.discharge
    @State private var attested = false
    @State private var lastChip = "none"

    var body: some View {
        ScreenScaffold(title: "Choices") {
            SegmentedChoice(
                "Kind",
                options: [.init(Kind.givenInED, title: "Given in ED"), .init(Kind.home, title: "Home")],
                selection: $kind
            )
            GallerySection("Toggle row") {
                ToggleRow("Abnormal", detail: "Outside the reference range", isOn: $isAbnormal)
            }
            ChipRow("Common starts", chips: ["Consulted", "Ordered", "Prior records", "Discussed with family"]) {
                lastChip = $0
            }
            GalleryNote("Last chip tapped: \(lastChip)")
            GallerySection("Choice row, opens a form") {
                ChoiceRow(title: "Lab result", detail: "Name, value, unit", symbol: .lab) {}
                ChoiceRow(title: "Medication", detail: "Home or given in ED", symbol: .medication) {}
            }
            GallerySection("Choice row, one of a set") {
                ForEach(Dispo.allCases, id: \.self) { option in
                    ChoiceRow(
                        title: option.rawValue.capitalized,
                        symbol: symbol(for: option),
                        accessory: .selection(isSelected: option == disposition)
                    ) {
                        disposition = option
                    }
                }
            }
            GallerySection("Attestation") {
                AttestationRow("This note was reviewed and reflects the signing provider's assessment.", isOn: $attested)
            }
        }
    }

    private func symbol(for option: Dispo) -> Symbol {
        switch option {
        case .discharge: .dispositionDischarge
        case .admit: .dispositionAdmit
        case .transfer: .dispositionTransfer
        }
    }
}
#endif
