import SwiftUI
import ErNoteDesign
import ErNoteKit

/// The generated sections to read, then the scratch note. 5.7 replaces this tab.
struct NoteTab: View {
    @ObservedObject var model: WorkspaceModel
    let patient: PatientView

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.Space.md) {
            if patient.mdmIsStale {
                StatusBanner(.caution, title: "New context needs review", message: "Existing note text is preserved.")
            }
            if patient.mdmRunning { ProgressView("Generating MDM") }
            if !model.capabilities.mdmRequest {
                Text(Copy.Action.mdmNotInBuild).typeRole(.meta).foregroundStyle(Palette.Ink.secondary)
            }
            ForEach(patient.sections, id: \.section) { section in
                NoteSectionCard(
                    Copy.Section.title(section.section), text: section.content,
                    source: OverviewPresentation.source(of: section, in: patient)
                )
            }
            if !patient.sections.contains(where: { $0.section == "disposition" }),
               let disposition = patient.dispositionText ?? patient.disposition {
                NoteSectionCard(Copy.Section.title("disposition"), text: disposition)
            }
            if let draft = patient.separateDraft {
                DisclosureGroup("Separate synthetic draft") {
                    VStack(alignment: .leading, spacing: Metrics.Space.sm) {
                        Text(draft).typeRole(.prose)
                        Text("This draft has not replaced the note.").typeRole(.meta)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .id(PatientWorkspace.Anchor.draft)

        NoteEditor(model: model, patientID: patient.id)
    }
}
