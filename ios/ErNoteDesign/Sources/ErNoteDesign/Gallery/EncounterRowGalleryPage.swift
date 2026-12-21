#if DEBUG && os(iOS)
import SwiftUI

struct EncounterRowGalleryPage: View {
    private struct Entry: Identifiable {
        let status: EncounterStatusToken
        let time: String
        let duration: String?
        let solo: Bool
        let summary: String?
        var id: EncounterStatusToken { status }
    }

    /// Every status, newest first, as one visit would never have them all.
    private let entries = [
        Entry(status: .recording, time: "01:20", duration: nil, solo: false, summary: nil),
        Entry(status: .stopping, time: "01:12", duration: nil, solo: false, summary: nil),
        Entry(status: .interrupted, time: "01:05", duration: nil, solo: true, summary: nil),
        Entry(status: .waitingToUpload, time: "00:58", duration: "2m 4s", solo: false, summary: nil),
        Entry(status: .awaitingTranscript, time: "00:52", duration: "1m 40s", solo: true, summary: nil),
        Entry(status: .awaitingMerge, time: "00:41", duration: "5m 11s", solo: false, summary: nil),
        Entry(status: .merged, time: "00:30", duration: "3m 2s", solo: false,
              summary: Copy.Encounter.usedIn(["HPI", "Physical exam", "Medical decision making"])),
        Entry(status: .gap, time: "00:12", duration: "6m 40s", solo: false, summary: Copy.Encounter.gapDetail),
        Entry(status: .noAudio, time: "00:05", duration: "0m 48s", solo: true, summary: nil),
        Entry(status: .otherDevice, time: "23:58", duration: "7m 30s", solo: false,
              summary: Copy.Encounter.usedIn(["HPI"])),
        Entry(status: .unassigned, time: "23:40", duration: "1m 2s", solo: false, summary: nil)
    ]

    var body: some View {
        ScreenScaffold(title: "Encounter rows") {
            TimelineList(entries, stamp: { TimelineStamp($0.time, detail: $0.duration) }) { entry in
                EncounterRow(
                    number: UInt32(entries.count - (entries.firstIndex { $0.id == entry.id } ?? 0)),
                    solo: entry.solo, status: entry.status, summary: entry.summary
                )
            }
        }
    }
}

struct DataRowGalleryPage: View {
    private struct Entry: Identifiable {
        let id: Int
        let time: String
        let category: DataCategoryToken
        let text: String
        var value: String?
        var unit: String?
        var detail: String?
        var flag: DataFlagToken?
        var badges: [DataBadgeToken] = []
    }

    /// Every category, both flags and every badge. The gutter carries the time, so the rows do not.
    /// The page has to fit one screen: the accessibility audit checks it for clipped text.
    private let entries = [
        Entry(id: 0, time: "01:14", category: .dataReviewed, text: "Synthetic cardiology consult"),
        Entry(id: 1, time: "01:12", category: .lab, text: "Synthetic troponin I", value: "0.08", unit: "ng/mL",
              flag: .abnormal, badges: [.enteredByHand]),
        Entry(id: 2, time: "01:09", category: .imaging, text: "Synthetic chest X-ray: RLL opacity", flag: .critical),
        Entry(id: 3, time: "01:05", category: .medication, text: "Synthetic aspirin 324 mg PO"),
        Entry(id: 4, time: "01:01", category: .vital, text: "Synthetic heart rate", value: "88", unit: "bpm",
              badges: [.enteredByHand]),
        Entry(id: 5, time: "00:58", category: .diagnosis, text: "Synthetic chest pain, unspecified"),
        Entry(id: 6, time: "00:40", category: .history, text: "Synthetic prior stent, 2019",
              detail: "Synthetic outside record, pasted", badges: [.stale, .needsReview]),
        Entry(id: 7, time: "00:32", category: .treatment, text: "Synthetic splint applied")
    ]

    var body: some View {
        ScreenScaffold(title: "Data rows") {
            TimelineList(entries, stamp: { TimelineStamp($0.time) }) { entry in
                DataRow(
                    category: entry.category, text: entry.text, value: entry.value, unit: entry.unit,
                    detail: entry.detail, flag: entry.flag, badges: entry.badges
                )
            }
        }
    }
}

#Preview("Encounter rows") {
    NavigationStack { EncounterRowGalleryPage() }.designRoot()
}

#Preview("Data rows") {
    NavigationStack { DataRowGalleryPage() }.designRoot()
}
#endif
