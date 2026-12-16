import Foundation
import ErNoteDesign
import ErNoteKit

/// What the switch sheet shows. Opening the sheet or choosing a row changes nothing in the core.
///
/// The active patient is never a choice: the core treats selecting them again as no change, and
/// the sheet names them in words instead.
struct SwitchPresentation {
    /// The row order, decided once when the sheet opens. A transcript that arrives a moment
    /// later must not move another patient under the clinician's finger.
    struct Order {
        static let recentLimit = 3

        let recent: [UUID]
        let others: [UUID]

        /// - Parameter viewing: The patient whose chart is open. Reading it is recent activity
        ///   that the core doesn't record, so this patient comes first.
        init(_ snapshot: DeviceSnapshot, viewing: UUID? = nil) {
            let candidates = snapshot.patients.filter { $0.id != snapshot.selectedPatientID }
            func lastActivity(_ patient: PatientView) -> Date {
                if patient.id == viewing { return .distantFuture }
                return patient.lastActivityAt ?? patient.createdAt ?? .distantPast
            }
            // Equal times keep the roster order.
            let ranked = candidates.enumerated().sorted { a, b in
                let (first, second) = (lastActivity(a.element), lastActivity(b.element))
                return first == second ? a.offset < b.offset : first > second
            }
            recent = ranked.prefix(Self.recentLimit).map(\.element.id)
            others = candidates.map(\.id).filter { [recent] in !recent.contains($0) }
        }
    }

    struct Section: Identifiable {
        /// Nil when every choice is recent: one short list needs no headings.
        let title: String?
        let rows: [RosterRow]
        var id: String { title ?? "" }
    }

    enum Notice: Equatable {
        /// This patient's recording stops when anyone is selected.
        case stops(String)
        /// The core refuses any selection until this recording is recovered.
        case interrupted(id: UUID, label: String)
        /// Who is active while nothing is recording.
        case idle(active: String?)
    }

    enum Recording: Equatable {
        case ready
        /// Opens the Record tab for consent or solo dictation. Nothing is selected or stopped.
        case needsConsent
        case blocked
    }

    struct Choice: Equatable {
        let id: UUID
        let label: String
        let canSelect: Bool
        let recording: Recording
        let caption: String
        /// The few words that stay beside Switch and record at accessibility text sizes.
        let pinnedCaption: String
    }

    let sections: [Section]
    let notice: Notice
    let recordingInBuild: Bool
    /// The only patient on the shift when they are already active.
    let onlyPatient: String?
    private let choices: [UUID: Choice]

    func choice(_ id: UUID?) -> Choice? { id.flatMap { choices[$0] } }

    init(_ snapshot: DeviceSnapshot, capabilities: DeviceCapabilities, order: Order) {
        let roster = RosterRow.rows(snapshot)
        let rows = Dictionary(uniqueKeysWithValues: roster.filter { !$0.active }.map { ($0.id, $0) })
        let recent = order.recent.compactMap { rows[$0] }
        let others = order.others.compactMap { rows[$0] }
        sections = [
            Section(title: others.isEmpty ? nil : Copy.SwitchPatient.recent, rows: recent),
            Section(title: Copy.SwitchPatient.others, rows: others)
        ].filter { !$0.rows.isEmpty }
        recordingInBuild = capabilities.recording
        onlyPatient = rows.isEmpty ? roster.first?.label : nil

        func label(_ status: RecorderStatus) -> (id: UUID, label: String)? {
            guard let id = snapshot.patients.first(where: { $0.recorder == status })?.id else { return nil }
            return roster.first { $0.id == id }.map { (id, $0.label) }
        }
        let interrupted = label(.interrupted)
        let stopping = label(.pendingStop)
        let live = label(.recording)?.label
        if let interrupted {
            notice = .interrupted(id: interrupted.id, label: interrupted.label)
        } else if let stopped = live ?? stopping?.label {
            notice = .stops(stopped)
        } else {
            notice = .idle(active: roster.first(where: \.active)?.label)
        }

        choices = Dictionary(uniqueKeysWithValues: snapshot.patients.compactMap { patient in
            guard let row = rows[patient.id] else { return nil }
            let recording: Recording
            var caption: String
            var pinned: String?
            let recorder = RecorderPresentation(patient, in: snapshot, capabilities: capabilities)
            if let interrupted {
                (recording, caption) = (.blocked, Copy.SwitchPatient.recover(interrupted.label))
                pinned = Copy.SwitchPatient.pinnedRecover(interrupted.label)
            } else {
                switch recorder.block {
                case nil:
                    (recording, caption) = (.ready, Copy.SwitchPatient.records(row.label, stopping: live))
                    pinned = Copy.SwitchPatient.pinnedRecords(row.label)
                case .consent:
                    (recording, caption) = (.needsConsent, Copy.SwitchPatient.consentFirst(row.label))
                    pinned = Copy.SwitchPatient.pinnedConsent(row.label)
                case .locked:
                    (recording, caption) = (.blocked, Copy.SwitchPatient.locked(row.label))
                    pinned = Copy.SwitchPatient.pinnedLocked(row.label)
                case .unfinished:
                    let label = stopping?.label ?? row.label
                    (recording, caption) = (.blocked, Copy.SwitchPatient.stopping(label))
                    pinned = Copy.SwitchPatient.pinnedStopping(label)
                case .notReady, .notNow:
                    (recording, caption) = (.blocked, recorder.hint ?? recorder.line)
                }
                // The caption sits above both buttons, and Select only stops the recording too.
                if let live, recording != .ready { caption += " " + Copy.SwitchPatient.selectStops(live) }
            }
            return (patient.id, Choice(
                id: patient.id, label: row.label, canSelect: interrupted == nil,
                recording: recording, caption: caption, pinnedCaption: pinned ?? caption
            ))
        })
    }
}
