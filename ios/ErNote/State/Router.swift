import SwiftUI
import ErNoteKit

@MainActor
final class Router: ObservableObject {
    enum Route: Hashable {
        /// Without a tab, the chart opens where the clinician left it.
        case patient(UUID, tab: WorkspaceTab? = nil)
        /// That visit's record screen, above their chart.
        case recorder(UUID)
        case encounter(UUID, encounterID: String)
        case settings, preferences, closeout, sync
        /// One visit's held changes. The visit can be from an earlier shift.
        case heldChanges(UUID)
        #if DEBUG
        case connection, diagnostics
        #endif
    }
    enum Sheet: Identifiable, Equatable {
        case addPatient, switchPatient
        /// Over whatever is open, when the session expired or the account was turned off.
        case signIn
        /// That visit's consent and mode, over their chart.
        case consent(UUID), clinicalEntry(UUID, editing: ContextItem? = nil)
        case disposition(UUID)
        case reviewNote(UUID)
        case signNote(UUID, version: UInt64)
        case exportNote(UUID)
        case runPrompt(UUID)
        case document(UUID, documentID: UUID)
        case compareMDM(UUID, candidateID: UUID)
        case preference(SavedPreference)
        var id: String {
            switch self {
            case .addPatient: "add"
            case .switchPatient: "switch"
            case .signIn: "sign-in"
            case .consent(let id): "consent-" + id.uuidString
            case let .clinicalEntry(id, item): "clinical-" + id.uuidString + (item?.id.uuidString ?? "")
            case .disposition(let id): "disposition-" + id.uuidString
            case .reviewNote(let id): "review-" + id.uuidString
            case let .signNote(id, version): "sign-" + id.uuidString + "-\(version)"
            case .exportNote(let id): "export-" + id.uuidString
            case .runPrompt(let id): "prompt-" + id.uuidString
            case let .document(id, document): "document-" + id.uuidString + document.uuidString
            case let .compareMDM(id, candidate): "mdm-" + id.uuidString + candidate.uuidString
            case .preference(let item): item.id.uuidString
            }
        }
    }
    enum Cover: String, Identifiable {
        case gallery
        var id: String { rawValue }
    }

    @Published var path: [Route] = [] {
        didSet {
            // Only a chart that just opened follows its route. Coming back to one keeps the tab
            // the clinician chose there.
            if let opened = path.last, !oldValue.contains(opened), case let .patient(id, tab?) = opened {
                tabs[id] = tab
            }
        }
    }
    /// The tab each chart was left on, until the app closes. It lives here so that it can be
    /// turned from outside the chart without rebuilding it.
    @Published private var tabs: [UUID: WorkspaceTab] = [:]
    @Published var sheet: Sheet?
    @Published var cover: Cover?
    /// The chart whose documents come into view, once a prompt was run from its sheet. A document
    /// that arrives by sync never moves the screen.
    @Published var showingDocuments: UUID?

    init(path: [Route] = []) { self.path = path }

    func tab(for id: UUID) -> WorkspaceTab { tabs[id] ?? .overview }
    func setTab(_ tab: WorkspaceTab, for id: UUID) { tabs[id] = tab }

    // Popping the stack also changes the viewed patient. It never mutates the core.
    var viewedPatientID: UUID? {
        switch path.last {
        case let .patient(id, _), let .recorder(id), let .encounter(id, _): id
        default: nil
        }
    }

    /// Leaves the sheet for one chart, with that visit's consent sheet over it when asked.
    /// Replacing the path keeps Back one step from the board however many times the clinician
    /// switches. A chart that is already open stays as it is, so what was typed there survives.
    func showPatient(_ id: UUID, consent: Bool = false) {
        if viewedPatientID != id { path = [.patient(id)] }
        sheet = consent ? .consent(id) : nil
    }

    /// Start or return to a recording above its chart. Navigation alone never selects or resumes.
    func showRecorder(_ id: UUID) {
        switch path.last {
        case .recorder(id): break
        case .patient(id, _): path.append(.recorder(id))
        case .encounter(id, _): path[path.count - 1] = .recorder(id)
        default: path = [.patient(id), .recorder(id)]
        }
        sheet = nil
        cover = nil
    }
}
