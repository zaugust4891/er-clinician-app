import ErNoteDesign
import ErNoteKit
import Foundation

/// Read the current note only. Chart context, unreviewed results and scratch text are separate.
struct NotePresentation {
    struct Section: Identifiable {
        let id: String
        let text: String?
        let source: String?
        var title: String { Copy.Section.title(id) }
        var placeholder: String { id == "disposition" ? Copy.Overview.dispositionNotSet : Copy.Note.missingSection }
    }

    let sections: [Section]
    let isDraft: Bool
    let emptyMessage: String?
    let offerDisposition: Bool

    init(_ patient: PatientView) {
        func nonblank(_ text: String?) -> String? {
            guard let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            return text
        }

        // Only generated sections carry versions and source encounters. The device sends
        // reviewed entries and the formatted disposition separately.
        let cards = ["hpi", "ros", "exam", "results", "mdm", "disposition"].map { key in
            if let section = patient.sections.first(where: { $0.section == key }),
               let text = nonblank(section.content) {
                return Section(id: key, text: text, source: OverviewPresentation.source(of: section, in: patient))
            }
            let text: String?
            switch key {
            case "results": text = nonblank(patient.dataReviewed.compactMap(nonblank).joined(separator: "\n"))
            case "disposition": text = nonblank(patient.dispositionText) ?? nonblank(patient.disposition)
            default: text = nil
            }
            return Section(id: key, text: text, source: nil)
        }
        sections = cards.contains { $0.text != nil } ? cards : []
        let reviewed = patient.phase == .pendingSignOff || patient.phase == .signed
        isDraft = !reviewed && cards.contains { $0.source != nil }
        offerDisposition = patient.phase == .idle && !patient.mdmRunning
            && patient.dispositionKind == nil && !cards.contains { $0.id == "disposition" && $0.text != nil }
            && !cards.contains { $0.id == "mdm" && $0.text != nil }
            && WorkspaceActions.canGenerateFrom(patient)

        if !sections.isEmpty || patient.mdmRunning {
            emptyMessage = nil
        } else if reviewed {
            emptyMessage = Copy.Note.emptyLocked
        } else if offerDisposition {
            emptyMessage = Copy.Note.missingMDM
        } else if patient.recorder == .recording {
            emptyMessage = Copy.Note.emptyRecording
        } else if !patient.encounters.isEmpty || patient.encounterCount > 0 {
            emptyMessage = Copy.Note.emptyProcessing
        } else {
            emptyMessage = Copy.Note.emptyMessage
        }
    }
}
