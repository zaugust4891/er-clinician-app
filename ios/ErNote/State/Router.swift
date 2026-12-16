import SwiftUI
import ErNoteKit

@MainActor
final class Router: ObservableObject {
    enum Route: Hashable {
        case patient(UUID, page: PatientWorkspace.Page = .note), preferences, closeout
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
            // A chart opens on its route's page. Closing one leaves the page alone, so the
            // chart does not change while it slides away.
            if path.last != oldValue.last, case let .patient(_, page) = path.last { self.page = page }
        }
    }
    /// The open chart's page. It lives here so that switching can turn the page without
    /// rebuilding the chart.
    @Published var page = PatientWorkspace.Page.note
    @Published var sheet: Sheet?
    @Published var cover: Cover?

    init(path: [Route] = []) { self.path = path }

    // Popping the stack also changes the viewed patient. It never mutates the core.
    var viewedPatientID: UUID? {
        guard case let .patient(id, _) = path.last else { return nil }
        return id
    }

    /// Leaves the sheet for one chart. Replacing the path keeps Back one step from the board
    /// however many times the clinician switches. A chart that is already open only turns to
    /// the page, so what was typed there survives.
    func showPatient(_ id: UUID, page: PatientWorkspace.Page = .note) {
        if viewedPatientID != id { path = [.patient(id, page: page)] }
        self.page = page
        sheet = nil
    }
}
