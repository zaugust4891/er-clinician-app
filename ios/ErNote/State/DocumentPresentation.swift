import ErNoteDesign
import ErNoteKit
import Foundation

/// One separate document on the Note tab (5.8.4): the prompt that made it, the versions it came
/// from, and its text or where its request is.
struct DocumentPresentation: Identifiable, Equatable {
    let id: UUID
    let title: String
    let text: String?
    /// "Prompt version 2 · note version 4 · Requested 2:31 PM". The time tells apart two runs of
    /// the same prompt.
    let source: String
    let progress: NoteSectionCard.Progress?
    /// What this state means, with the document's name, for VoiceOver.
    let spoken: String

    init(_ document: DerivedDocument) {
        id = document.id
        title = document.promptName
        source = Copy.Document.source(prompt: document.promptVersion, note: document.noteVersion) + " · "
            + Copy.Note.Job.requested(document.requestedAt.formatted(date: .omitted, time: .shortened))
        let words = document.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        text = document.status == .done && !words.isEmpty ? document.text : nil
        let message = switch document.status {
        case .waitingForConnection: Copy.Note.Job.waiting
        case .queued: Copy.Note.Job.queued
        case .running: Copy.Note.Job.running
        case .failed: Copy.Document.failed
        case .done: text == nil ? Copy.Document.arriving : Copy.Document.ready
        }
        progress = text == nil
            ? .init(NotePresentation.stages(document.status), message: message, detail: source) : nil
        spoken = title + ". " + message
    }

    /// What to say when the list changes under the clinician: each new or changed document.
    static func news(_ old: [Self], _ new: [Self]) -> [String] {
        new.filter { item in !old.contains(item) }.map(\.spoken)
    }
}

/// The sheet that runs a saved prompt on a signed note: which prompts there are, and why the
/// chosen one can't run.
struct PromptPresentation {
    let rows: [DefinitionsPresentation.Row]
    private let blocked: String?
    private let requested: Set<UUID>

    init(_ patient: PatientView?, in snapshot: DeviceSnapshot, capabilities: DeviceCapabilities) {
        rows = DefinitionsPresentation(snapshot.preferences, availability: .localCore)
            .groups.first { $0.id == .prompts }?.rows ?? []
        requested = Set((patient?.derivedDocuments ?? []).filter { !$0.status.isTerminal }.map(\.promptID))
        if let patient, patient.phase == .signed {
            blocked = capabilities.derivedDocuments
                ? HeldChangesPresentation.block(patient, in: snapshot) : Copy.Action.promptsNotInBuild
        } else {
            blocked = Copy.Document.unavailable
        }
    }

    /// Nil when the prompt can run.
    func block(_ chosen: UUID?) -> String? {
        if let blocked { return blocked }
        guard let chosen, rows.contains(where: { $0.id == chosen }) else { return Copy.Document.choose }
        return requested.contains(chosen) ? Copy.Document.requested : nil
    }
}
