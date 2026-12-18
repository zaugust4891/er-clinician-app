#if DEBUG && os(iOS)
import SwiftUI

struct NoteSectionGalleryPage: View {
    var body: some View {
        ScreenScaffold(title: "Synthetic note sections") {
            GallerySection("With sources") {
                NoteSectionCard(
                    Copy.Overview.note,
                    text: "Synthetic adult with right lower quadrant pain for about 8 hours, now 7/10 and localized. No fever.",
                    source: ["HPI", Copy.Section.version(4), Copy.Section.sources([1, 2]) ?? ""].joined(separator: " · ")
                )
            }
            GallerySection("Nothing generated yet") {
                NoteSectionCard(Copy.Overview.note, text: nil, placeholder: Copy.Overview.notePending)
            }
        }
    }
}

#Preview("Note sections") {
    NavigationStack { NoteSectionGalleryPage() }.designRoot()
}
#endif
