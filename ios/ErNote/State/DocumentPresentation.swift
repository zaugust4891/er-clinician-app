import ErNoteDesign
import ErNoteKit
import Foundation

/// One separate document (5.8.4): the prompt that made it, the versions it came from, and where
/// its request is or, once its text is here, whether it was reviewed and copied or shared (5.8.5).
struct DocumentPresentation: Identifiable, Equatable {
    struct State: Equatable {
        let title: String
        let symbol: Symbol
        let tone: Tone
    }

    let id: UUID
    let title: String
    let text: String?
    /// "Prompt version 2 · note version 4 · Requested 2:31 PM". The time tells apart two runs of
    /// the same prompt.
    let source: String
    let progress: NoteSectionCard.Progress?
    let review: State
    let export: State?
    /// What this state means, with the document's name, for VoiceOver.
    let spoken: String

    init(_ document: DerivedDocument) {
        id = document.id
        title = document.promptName
        source = Copy.Document.source(prompt: document.promptVersion, note: document.noteVersion) + " · "
            + Copy.Note.Job.requested(Self.time(document.requestedAt))
        text = document.finishedText
        review = document.reviewedAt.map {
            State(title: Copy.Document.reviewed(Self.time($0)), symbol: .success, tone: .ok)
        } ?? State(title: Copy.Document.unreviewed, symbol: .needsReview, tone: .caution)
        export = document.lastExport.map {
            $0.kind == .copied
                ? State(title: Copy.Document.copied(Self.time($0.at)), symbol: .copy, tone: .neutral)
                : State(title: Copy.Document.shared(Self.time($0.at)), symbol: .share, tone: .neutral)
        }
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

    /// The latest thing that happened to a finished document. An export implies a review.
    var state: State { export ?? review }

    /// The row on the Note tab: that state on its own line, then the versions.
    var detail: String { state.title + "\n" + source }

    /// What to say when the list changes under the clinician: each document that is new or whose
    /// request moved on. A review or a copy is announced where it is made.
    static func news(_ old: [Self], _ new: [Self]) -> [String] {
        new.filter { item in !old.contains { $0.id == item.id && $0.spoken == item.spoken } }.map(\.spoken)
    }

    private static func time(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }
}

/// One finished document in its reader: what can be done with it, or why nothing can.
struct DocumentReaderPresentation {
    /// Nil when it is gone, or its text is not here.
    let document: DocumentPresentation?
    /// Why it can't be reviewed, copied or shared at all.
    let notice: String?

    init(patientID: UUID, documentID: UUID, in snapshot: DeviceSnapshot) {
        let patient = snapshot.patients.first { $0.id == patientID }
        guard let patient, let found = patient.derivedDocuments.first(where: { $0.id == documentID }),
              found.finishedText != nil else {
            document = nil
            notice = Copy.Document.missing
            return
        }
        document = DocumentPresentation(found)
        notice = found.matches(patient) ? nil : Copy.Document.outdated
        isReviewed = found.reviewedAt != nil
    }

    private(set) var isReviewed = false
    var canReview: Bool { notice == nil && !isReviewed }
    /// The exact text that may leave the app. Nil until it is reviewed.
    var exportText: String? { notice == nil && isReviewed ? document?.text : nil }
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
