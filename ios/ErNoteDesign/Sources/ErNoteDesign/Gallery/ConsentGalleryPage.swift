#if DEBUG && os(iOS)
import SwiftUI

/// Every consent state, the answers each offers, the warning on an answer that pauses a
/// recording, and the mode choice open and locked. Taps change this page only.
struct ConsentGalleryPage: View {
    private static let now = Date(timeIntervalSince1970: 1_790_000_252)
    private static func recorded(_ secondsAgo: TimeInterval?) -> String {
        Copy.Consent.recorded(secondsAgo.map { now.addingTimeInterval(-$0) }, now: now)
    }

    var body: some View {
        ScreenScaffold(title: "Synthetic consent and mode") {
            GallerySection("Before an answer") {
                Sample(.unknown, recorded: Self.recorded(nil))
                GalleryNote("Unknown, ambient: the offer of solo dictation in one tap.")
            }
            GallerySection("Answers") {
                Sample(.granted, recorded: Self.recorded(240))
                GalleryNote("Granted: the only change left is a withdrawal.")
                Sample(.declined, recorded: Self.recorded(600), mode: .soloDictation)
                GalleryNote("Declined, already solo dictation.")
                Sample(.revoked, recorded: Self.recorded(90_000))
                GalleryNote("Revoked yesterday: the time carries its date.")
            }
            GallerySection("While this patient records") {
                Sample(.granted, recorded: Self.recorded(1_200), pausing: "RM 7")
                GalleryNote("Revoked names the recording it pauses.")
                Sample(.unknown, recorded: Self.recorded(nil), mode: .soloDictation, pausing: "RM 7")
                GalleryNote("Solo dictation without consent: Declined still pauses it.")
            }
            GallerySection("Locked") {
                Sample(.granted, recorded: Self.recorded(7_200), locked: "This note is signed. Its consent can't change.")
                Sample(.declined, recorded: Self.recorded(300), locked: "The recording for RM 7 has not finished stopping.")
            }
            GallerySection("Mode") {
                ModeSample(.ambient)
                ModeSample(.soloDictation)
                ModeSample(.ambient, locked: Copy.Mode.lockedRecording("RM 7"))
                GalleryNote("Locked while this patient records. Other patients can still change.")
                ModeSample(.soloDictation, locked: "The recording for RM 4 has not finished stopping.")
            }
        }
    }
}

private struct Sample: View {
    @State private var consent: ConsentToken
    @State private var mode: CaptureModeToken
    private let recorded: String
    private let pausing: String?
    private let locked: String?

    init(
        _ consent: ConsentToken, recorded: String, mode: CaptureModeToken = .ambient,
        pausing: String? = nil, locked: String? = nil
    ) {
        _consent = State(initialValue: consent)
        _mode = State(initialValue: mode)
        self.recorded = recorded
        self.pausing = pausing
        self.locked = locked
    }

    var body: some View {
        ConsentControl(
            consent: consent, recorded: recorded, mode: mode,
            pausesRecording: pausing, lockedReason: locked,
            onAnswer: { consent = $0 },
            onUseSolo: locked == nil ? { mode = .soloDictation } : nil
        )
    }
}

private struct ModeSample: View {
    @State private var mode: CaptureModeToken
    private let locked: String?

    init(_ mode: CaptureModeToken, locked: String? = nil) {
        _mode = State(initialValue: mode)
        self.locked = locked
    }

    var body: some View {
        ModeChoice(selection: $mode, lockedReason: locked)
    }
}

#Preview("Consent and mode") {
    NavigationStack { ConsentGalleryPage() }.designRoot()
}

#Preview("Consent and mode, largest text") {
    NavigationStack { ConsentGalleryPage() }.designRoot().dynamicTypeSize(.accessibility5)
}
#endif
