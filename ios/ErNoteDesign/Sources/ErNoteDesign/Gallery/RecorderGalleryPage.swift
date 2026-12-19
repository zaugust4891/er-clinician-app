#if DEBUG && os(iOS)
import SwiftUI

/// Clocks are frozen. No meter here because the gallery has no audio input.
struct RecorderGalleryPage: View {
    private static let now = Date(timeIntervalSince1970: 1_790_000_252)

    var body: some View {
        ScreenScaffold(title: "Synthetic recorder") {
            GallerySection("Strip and row") {
                RecorderView(
                    label: "RM 7", complaint: "", mode: .ambient, encounter: 3,
                    status: .recording(since: Self.now.addingTimeInterval(-252)), size: .strip, now: Self.now
                )
                RecorderView(
                    label: "Hall 2", complaint: "", mode: .soloDictation, encounter: 1,
                    status: .stopped(title: "Paused", reason: "Stopped when you switched patients"), size: .strip
                )
                RecorderView(
                    label: "Patient 3", complaint: "", mode: .soloDictation, encounter: 1,
                    status: .recording(since: Self.now.addingTimeInterval(-3_725)), size: .row, now: Self.now
                )
            }
            GallerySection("Recording") {
                RecorderView(
                    label: "RM 7", complaint: "Chest pressure", mode: .ambient, encounter: 3,
                    status: .recording(since: Self.now.addingTimeInterval(-252)), now: Self.now
                )
                GalleryNote("The clock is the time since the segment started, from the snapshot.")
                RecorderView(
                    label: "Hall 2", complaint: "Headache, worse with light, since this morning",
                    mode: .soloDictation, encounter: 1,
                    status: .recording(since: Self.now.addingTimeInterval(-3_725)), now: Self.now
                )
                GalleryNote("Solo dictation, past the first hour.")
            }
            GallerySection("Not recording") {
                RecorderView(
                    label: "RM 7", complaint: "Chest pressure", mode: .ambient, encounter: 3,
                    status: .stopped(title: "Paused", reason: "Stopped when you switched patients")
                )
                GalleryNote("Paused: no clock, and why it stopped.")
                RecorderView(
                    label: "RM 7", complaint: "Chest pressure", mode: .ambient, encounter: 3, status: .stopping
                )
                RecorderView(
                    label: "RM 7", complaint: "Chest pressure", mode: .ambient, encounter: 3, status: .interrupted
                )
                RecorderView(
                    label: "Patient 3", complaint: "Left ankle pain", mode: .ambient, encounter: nil,
                    status: .stopped(title: "Not recording", reason: nil)
                )
                GalleryNote("A new visit with no encounters yet.")
            }
        }
    }
}
#endif
