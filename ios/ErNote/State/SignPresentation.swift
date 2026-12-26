import ErNoteDesign
import ErNoteKit
import Foundation

/// The route binds attestation to one visit and one clinical version. A refresh for
/// another visit, a sync retry or a scratch edit does not change that version.
struct SignPresentation {
    struct Source: Identifiable, Equatable {
        let id: String
        let detail: String
        var title: String { Copy.Section.title(id) }
    }

    enum State: Equatable {
        case ready
        case unavailable(String)
        case signed(confirmed: Bool)
    }

    let state: State
    let version: UInt64
    let sources: [Source]
    /// An unsaved stop or a held change: the core would refuse the signature.
    let saveBlock: String?

    init(patientID: UUID, version: UInt64, in snapshot: DeviceSnapshot) {
        let patient = snapshot.patients.first { $0.id == patientID }
        self.version = patient?.noteVersion ?? version
        saveBlock = patient.flatMap { NotePresentation.saveBlock($0, in: snapshot) }
        guard let patient else {
            state = .unavailable(Copy.Sign.unavailable)
            sources = []
            return
        }
        if patient.phase == .signed {
            state = .signed(confirmed: patient.signatureConfirmed)
        } else if patient.noteVersion != version {
            state = .unavailable(Copy.Sign.changed)
        } else if patient.phase != .pendingSignOff {
            state = .unavailable(Copy.Sign.unavailable)
        } else {
            state = .ready
        }

        sources = NotePresentation(patient).sections.compactMap { section in
            guard section.text != nil else { return nil }
            if let source = section.source { return Source(id: section.id, detail: source) }
            // The two unversioned fallbacks are chart entries, not generated sections.
            switch section.id {
            case "results": return Source(id: section.id, detail: Copy.Sign.results)
            case "disposition": return Source(id: section.id, detail: Copy.Sign.disposition)
            default: return nil
            }
        }
    }

    func block(attested: Bool) -> String? {
        guard state == .ready else { return Copy.Sign.unavailable }
        return saveBlock ?? (attested ? nil : Copy.Sign.confirm)
    }
}
