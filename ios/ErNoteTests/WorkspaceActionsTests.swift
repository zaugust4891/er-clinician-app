#if DEBUG
import XCTest
import ErNoteDesign
import ErNoteKit
@testable import ErNote

/// Task 5.4.1. The sweep states the core's guards a second time, in plain terms, and checks
/// every combination against them. The named tests below it follow the table in the plan.
@MainActor
final class WorkspaceActionsTests: XCTestCase {
    private typealias Action = WorkspaceActions.Action

    /// Who else is on the shift, because the core's guards look at the whole roster.
    private enum Other: CaseIterable { case quiet, recording, interrupted, stopping }

    private struct Visit {
        var phase = ClinicalPhaseDto.idle
        var recorder = RecorderStatus.paused
        var consent = ConsentStatus.granted
        var mode = CaptureMode.ambient
        var recording = true
        var mdmRequest = true
        var derivedDocuments = true
        var other = Other.quiet
        var selected = true
        var evidence = true
        var mdmRunning = false

        var capabilities: DeviceCapabilities {
            var value = DeviceCapabilities()
            value.recording = recording
            value.mdmRequest = mdmRequest
            value.derivedDocuments = derivedDocuments
            return value
        }

        /// What the core checks in `start_capture`, apart from the selection it makes first.
        var coreCanStart: Bool {
            recording && [.ready, .paused].contains(recorder) && [.registered, .idle, .finalizing].contains(phase)
                && (mode == .soloDictation || consent == .granted) && other != .interrupted && other != .stopping
        }

        var actions: WorkspaceActions {
            var patient = PatientView(
                id: UUID(uuidString: "00000000-0000-4000-8000-000000000001")!, displayLabel: "RM 4",
                chiefComplaint: "Synthetic", consent: consent, captureMode: mode, recorder: recorder,
                canRecord: selected && coreCanStart && other == .quiet
            )
            patient.phase = phase
            patient.mdmRunning = mdmRunning
            patient.dispositionKind = evidence ? "discharge" : nil
            var neighbor = PatientView(
                id: UUID(uuidString: "00000000-0000-4000-8000-000000000002")!, displayLabel: "RM 7",
                chiefComplaint: "Synthetic", consent: .granted
            )
            switch other {
            case .quiet: neighbor.recorder = .paused
            case .recording: neighbor.recorder = .recording
            case .interrupted: neighbor.recorder = .interrupted
            case .stopping: neighbor.recorder = .pendingStop
            }
            let snapshot = DeviceSnapshot(
                shiftID: UUID(), selectedPatientID: selected ? patient.id : neighbor.id, patients: [patient, neighbor]
            )
            return WorkspaceActions(patient, in: snapshot, capabilities: capabilities)
        }
    }

    private let phases: [ClinicalPhaseDto] = [.registered, .encountering, .idle, .finalizing, .pendingSignOff, .signed]
    private let recorders: [RecorderStatus] = [.unavailable, .ready, .recording, .paused, .interrupted, .waiting, .pendingStop]
    private let consents: [ConsentStatus] = [.unknown, .granted, .declined, .revoked]

    private func allVisits() -> [Visit] {
        let flags = [false, true]
        var visits = [Visit]()
        for phase in phases { for recorder in recorders { for consent in consents {
            for mode in [CaptureMode.ambient, .soloDictation] { for other in Other.allCases {
                // The core allows one active recorder, and a live one is the selected patient.
                let active = [.recording, .interrupted, .pendingStop].contains(recorder)
                if active && other != .quiet { continue }
                for selected in flags where selected ? other == .quiet : !active {
                    for recording in flags { for mdm in flags { for documents in flags {
                        for evidence in flags { for running in flags {
                            visits.append(Visit(
                                phase: phase, recorder: recorder, consent: consent, mode: mode,
                                recording: recording, mdmRequest: mdm, derivedDocuments: documents,
                                other: other, selected: selected, evidence: evidence, mdmRunning: running
                            ))
                        } }
                    } } }
                }
            } }
        } } }
        return visits
    }

    func testEveryCombinationOffersOnlyWhatTheCoreAccepts() {
        var checked = 0
        for visit in allVisits() {
            let actions = visit.actions
            let items = [actions.primary] + actions.others
            let kinds = items.map(\.action)
            func check(_ condition: Bool, _ rule: String) {
                if !condition { XCTFail("\(rule): \(visit) gave \(items)") }
            }
            func item(_ action: Action) -> WorkspaceActions.Item? { items.first { $0.action == action } }

            check(Set(kinds).count == kinds.count, "no action twice")
            for item in items {
                check(!item.title.isEmpty, "every action has a title")
                check(item.disabledReason?.isEmpty != true, "a disabled action says why")
            }

            switch visit.recorder {
            case .interrupted:
                check(kinds == [.recover] && actions.primary.isEnabled, "an interruption is recovered first")
            case .recording, .pendingStop:
                check(kinds == [.pause, .switchPatient] && items.allSatisfy(\.isEnabled), "a live recorder can be paused")
            case .unavailable, .ready, .paused, .waiting:
                check(item(.pause) == nil && item(.recover) == nil, "nothing to pause or recover")
                check((item(.record) == nil) == (visit.phase == .signed), "Record shows until the note is signed")
                if let record = item(.record) {
                    check(record.isEnabled == visit.coreCanStart, "Record matches the core")
                }
                if let solo = item(.useSoloDictation) {
                    check(visit.mode == .ambient && visit.consent != .granted, "solo is offered for missing consent")
                    check(solo.isEnabled == (visit.other != .stopping), "a pending stop blocks a mode change")
                }
                var withConsent = visit
                withConsent.consent = .granted
                check(visit.coreCanStart || !withConsent.coreCanStart || item(.useSoloDictation)?.isEnabled == true,
                      "solo is one tap away when only consent is missing")
                check((item(.addData) == nil) == (visit.phase == .signed), "data can be added until signing")
                if let add = item(.addData) {
                    check(add.isEnabled == (visit.other != .stopping), "a pending stop blocks edits")
                }
                check((item(.generateMDM) != nil) == (visit.phase == .idle), "the MDM is requested from Idle only")
                if let generate = item(.generateMDM) {
                    check(generate.isEnabled == (visit.mdmRequest && visit.evidence && !visit.mdmRunning),
                          "Generate needs a build, something to use and no running job")
                }
                check((actions.primary.action == .reviewDraft) == (visit.phase == .finalizing), "review a finalizing note")
                check((actions.primary.action == .sign) == (visit.phase == .pendingSignOff), "sign only when pending")
                check((actions.primary.action == .copyNote) == (visit.phase == .signed), "copy a signed note")
                if let prompt = item(.runPrompt) {
                    check(prompt.isEnabled == visit.derivedDocuments, "prompts follow the capability")
                }
            }
            checked += 1
        }
        XCTAssertGreaterThan(checked, 10_000)
    }

    private func titles(_ actions: WorkspaceActions) -> [String] {
        ([actions.primary] + actions.others).map(\.title)
    }

    func testEachRowOfTheTable() {
        XCTAssertEqual(titles(Visit(phase: .registered, recorder: .ready).actions), ["Record", "Add data"])
        XCTAssertEqual(titles(Visit(phase: .encountering, recorder: .recording).actions), ["Pause", "Switch patient"])
        XCTAssertEqual(titles(Visit(phase: .idle).actions), ["Generate MDM", "Resume", "Add data"])
        XCTAssertEqual(titles(Visit(phase: .finalizing).actions), ["Review draft", "Resume", "Add data"])
        XCTAssertEqual(titles(Visit(phase: .pendingSignOff).actions), ["Sign", "Add data", "Record"])
        XCTAssertEqual(titles(Visit(phase: .signed).actions), ["Copy note", "Share", "Run a saved prompt"])
        XCTAssertEqual(titles(Visit(phase: .encountering, recorder: .interrupted).actions), ["Recover recording"])
    }

    func testMissingConsentKeepsRecordVisibleBesideSoloDictation() {
        for consent in [ConsentStatus.unknown, .declined, .revoked] {
            let actions = Visit(phase: .registered, recorder: .ready, consent: consent).actions
            XCTAssertEqual(titles(actions), ["Record", "Use solo dictation", "Add data"])
            XCTAssertEqual(actions.primary.disabledReason, Copy.Recorder.consentHint)
            XCTAssertEqual(actions.others.map(\.isEnabled), [true, true])
        }
        let solo = Visit(phase: .registered, recorder: .ready, consent: .declined, mode: .soloDictation).actions
        XCTAssertEqual(titles(solo), ["Record", "Add data"])
        XCTAssertTrue(solo.primary.isEnabled)
    }

    func testNothingToGenerateFromLeavesResumeInFront() {
        let waiting = Visit(phase: .idle, evidence: false).actions
        XCTAssertEqual(titles(waiting), ["Resume", "Add data", "Generate MDM"])
        XCTAssertTrue(waiting.primary.isEnabled)
        XCTAssertEqual(waiting.others.last?.disabledReason, "The MDM needs an HPI, chart data or a disposition.")
    }

    func testWhatCountsAsSomethingToGenerateFrom() {
        var patient = PatientView(id: UUID(), displayLabel: "RM 4", chiefComplaint: "Synthetic",
                                  consent: .granted, recorder: .paused)
        patient.phase = .idle
        var capabilities = DeviceCapabilities()
        capabilities.mdmRequest = true
        func primary(_ change: (inout PatientView) -> Void) -> Action {
            var copy = patient
            change(&copy)
            return WorkspaceActions(copy, in: DeviceSnapshot(patients: [copy]), capabilities: capabilities).primary.action
        }
        func section(_ name: String, _ text: String) -> NoteSectionDto {
            NoteSectionDto(section: name, content: text, version: 1, generatedAtMs: 0, sourceEncounterIds: [])
        }
        XCTAssertEqual(primary { $0.sections = [section("hpi", "Synthetic")] }, .generateMDM)
        XCTAssertEqual(primary { $0.dataReviewed = ["Synthetic"] }, .generateMDM)
        XCTAssertEqual(primary { $0.dispositionKind = "admit" }, .generateMDM)
        XCTAssertEqual(primary {
            $0.objectiveItems = [ObjectiveDto(flag: nil, value: nil, unit: nil, id: "1", category: .diagnosis,
                                              summary: "Synthetic", source: "manual", clinicalAtMs: nil)]
        }, .generateMDM)
        // The worker ignores all of these.
        XCTAssertEqual(primary { $0.sections = [section("hpi", " \n"), section("exam", "Synthetic")] }, .record)
        XCTAssertEqual(primary { $0.note = "Synthetic scratch note" }, .record)
        XCTAssertEqual(primary {
            $0.context = [ContextItem(category: .history, text: "Synthetic", source: "Synthetic", observedAt: nil)]
        }, .record)
    }

    func testReasonsNameTheCause() {
        func record(_ visit: Visit) -> WorkspaceActions.Item? {
            ([visit.actions.primary] + visit.actions.others).first { $0.action == .record }
        }
        XCTAssertEqual(record(Visit(phase: .pendingSignOff))?.disabledReason,
                       "This note is ready to sign. It can't take another recording.")
        XCTAssertEqual(record(Visit(phase: .encountering, recorder: .ready))?.disabledReason,
                       "An encounter is still open on this note.")
        XCTAssertEqual(record(Visit(recorder: .unavailable))?.disabledReason, "Microphone unavailable")
        XCTAssertEqual(record(Visit(recording: false))?.disabledReason, "Recording isn't available in this build.")
        XCTAssertEqual(record(Visit(other: .interrupted, selected: false))?.disabledReason,
                       "Recover the recording for RM 7 first.")
        XCTAssertEqual(Visit(phase: .pendingSignOff, other: .stopping, selected: false).actions.primary.disabledReason,
                       "The recording for RM 7 has not finished stopping.")
        XCTAssertEqual(Visit(mdmRequest: false).actions.primary.disabledReason,
                       "MDM generation isn't available in this build.")
        XCTAssertEqual(Visit(mdmRunning: true).actions.primary.disabledReason, "The MDM is already being generated.")
        XCTAssertEqual(record(Visit(other: .recording, selected: false))?.title, "Switch and record")
    }
}
#endif
