import SwiftUI
import ErNoteKit

@MainActor
final class Router: ObservableObject {
    enum Route: Hashable {
        /// Without a tab, the chart opens where the clinician left it.
        case patient(UUID, tab: WorkspaceTab? = nil)
        /// Consent, mode and the recorder, on top of that patient's chart.
        case recording(UUID)
        case preferences, closeout
        #if DEBUG
        case connection
        #endif
    }
    enum Sheet: Identifiable {
        case addPatient, switchPatient, preference(SavedPreference)
        var id: String {
            switch self {
            case .addPatient: "add"
            case .switchPatient: "switch"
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

    init(path: [Route] = []) { self.path = path }

    func tab(for id: UUID) -> WorkspaceTab { tabs[id] ?? .overview }
    func setTab(_ tab: WorkspaceTab, for id: UUID) { tabs[id] = tab }

    // Popping the stack also changes the viewed patient. It never mutates the core.
    var viewedPatientID: UUID? {
        switch path.last {
        case let .patient(id, _), let .recording(id): return id
        default: return nil
        }
    }

    /// Leaves the sheet for one chart. Replacing the path keeps Back one step from the board
    /// however many times the clinician switches. A chart that is already open stays as it is,
    /// so what was typed there survives.
    func showPatient(_ id: UUID, recordingSetup: Bool = false) {
        if viewedPatientID != id { path = [.patient(id)] }
        let onSetup = path.last == .recording(id)
        if recordingSetup && !onSetup { path.append(.recording(id)) }
        if !recordingSetup && onSetup { path.removeLast() }
        sheet = nil
    }
}
