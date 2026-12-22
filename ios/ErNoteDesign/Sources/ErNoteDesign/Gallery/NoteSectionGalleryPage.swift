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
            GallerySection("Generating") {
                NoteSectionCard(
                    Copy.Section.title("mdm"), text: nil,
                    progress: .init([
                        PipelineStage(Copy.Note.Job.sent, .done),
                        PipelineStage(Copy.Note.Job.generating, .active),
                        PipelineStage(Copy.Note.Job.ready, .waiting)
                    ], message: Copy.Note.Job.running, detail: Copy.Note.Job.requested("2:14 PM"))
                )
            }
            GallerySection("Waiting for a connection") {
                NoteSectionCard(
                    Copy.Section.title("mdm"), text: nil,
                    progress: .init([
                        PipelineStage(Copy.Note.Job.onPhone, .blocked),
                        PipelineStage(Copy.Note.Job.generating, .waiting),
                        PipelineStage(Copy.Note.Job.ready, .waiting)
                    ], message: Copy.Note.Job.waiting, detail: Copy.Note.Job.requested("2:14 PM"))
                )
            }
            GallerySection("Request failed") {
                NoteSectionCard(
                    Copy.Section.title("mdm"), text: nil,
                    progress: .init([
                        PipelineStage(Copy.Note.Job.sent, .done),
                        PipelineStage(Copy.Note.Job.generating, .failed),
                        PipelineStage(Copy.Note.Job.ready, .waiting)
                    ], message: Copy.Note.Job.failed, detail: Copy.Note.Job.requested("2:14 PM"))
                )
            }
        }
    }
}

#Preview("Note sections") {
    NavigationStack { NoteSectionGalleryPage() }.designRoot()
}
#endif
