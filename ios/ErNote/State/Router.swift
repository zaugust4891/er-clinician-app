import SwiftUI
import ErNoteKit

@MainActor
final class Router: ObservableObject {
    enum Route: Hashable {
        case patient(UUID), preferences
        #if DEBUG
        case connection
        #endif
    }
    enum Sheet: Identifiable {
        case addPatient, preference(SavedPreference)
        var id: String {
            switch self {
            case .addPatient: "add"
            case .preference(let item): item.id.uuidString
            }
        }
    }
    enum Cover: String, Identifiable {
        case gallery
        var id: String { rawValue }
    }

    @Published var path: [Route] = []
    @Published var sheet: Sheet?
    @Published var cover: Cover?

    // Popping the stack also changes the viewed patient. It never mutates the core.
    var viewedPatientID: UUID? {
        guard case let .patient(id) = path.last else { return nil }
        return id
    }
}
