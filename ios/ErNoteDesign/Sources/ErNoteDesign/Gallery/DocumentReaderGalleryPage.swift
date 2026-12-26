#if DEBUG && os(iOS)
import SwiftUI

struct DocumentReaderGalleryPage: View {
    static let sample = """
        ED PROVIDER NOTE

        Chief Complaint: Synthetic abdominal pain

        HPI:
        Synthetic adult with right lower quadrant pain for about 8 hours, now 7/10. No fever.

        Results Reviewed:
        Synthetic white cell count: 13.2 K/uL abnormal
        Synthetic lactate: 1.1 mmol/L

        ---
        Synthetic closing line.

        """

    var body: some View {
        ScreenScaffold(title: "Document reader") {
            DocumentReader(Self.sample)
        }
    }
}

#Preview("Document reader") {
    NavigationStack { DocumentReaderGalleryPage() }.designRoot()
}
#endif
