#if DEBUG
import ErNoteDesign
import ErNoteKit
import SwiftUI
import UIKit
import XCTest
@testable import ErNote

/// 5.7 gate, "every note state is drawn": the real chart screen on its Note tab, in each state.
/// What a state says is asserted from its presenters; each picture stays in the test result.
@MainActor
final class NoteStateTests: XCTestCase {
    private typealias Change = (inout DeviceSnapshot, Int) -> Void

    private struct State {
        let name: String
        let scenario: FixtureDeviceService.Scenario
        let index: Int
        /// Words this state must show, from the note, the dock or the signature receipt.
        let says: String
        var capabilities: DeviceCapabilities?
        var change: Change = { _, _ in }
    }

    private static func job(_ status: MdmJob.Status) -> Change {
        { snapshot, index in
            snapshot.patients[index].mdmJob = MdmJob(status, requestedAt: Date(timeIntervalSince1970: 1_790_000_000))
            snapshot.patients[index].mdmRunning = [.waitingForConnection, .queued, .running].contains(status)
        }
    }

    private static func cleared(_ phase: ClinicalPhaseDto, encounters: Bool) -> Change {
        { snapshot, index in
            snapshot.patients[index].phase = phase
            snapshot.patients[index].sections = []
            if !encounters {
                snapshot.patients[index].encounters = []
                snapshot.patients[index].encounterCount = 0
            }
        }
    }

    /// Hall 2 is signed, with one document in the given state.
    private static func document(_ name: String, _ status: DerivedDocument.Status, text: String? = nil, says: String, change: @escaping (inout DerivedDocument) -> Void = { _ in }) -> State {
        State(name: name, scenario: .derivedDocumentReady, index: 4, says: says, change: { snapshot, index in
            snapshot.patients[index].derivedDocuments[0].status = status
            snapshot.patients[index].derivedDocuments[0].text = text
            change(&snapshot.patients[index].derivedDocuments[0])
        })
    }

    private let states: [State] = [
        State(name: "Empty", scenario: .fivePatients, index: 1, says: Copy.Note.emptyMessage, change: cleared(.registered, encounters: false)),
        State(name: "Empty, recording", scenario: .fivePatients, index: 0, says: Copy.Note.emptyRecording),
        State(name: "Empty, processing", scenario: .processing, index: 0, says: Copy.Note.emptyProcessing),
        State(name: "Empty, signed", scenario: .signed, index: 2, says: Copy.Note.emptyLocked, change: cleared(.signed, encounters: true)),
        State(name: "MDM not generated", scenario: .chartData, index: 1, says: Copy.Note.missingMDM),
        State(name: "MDM not in this build", scenario: .chartData, index: 1, says: Copy.Action.mdmNotInBuild, capabilities: DeviceCapabilities()),
        State(name: "MDM waiting for a connection", scenario: .chartData, index: 1, says: Copy.Note.Job.waiting, change: job(.waitingForConnection)),
        State(name: "MDM queued", scenario: .chartData, index: 1, says: Copy.Note.Job.queued, change: job(.queued)),
        State(name: "MDM running", scenario: .chartData, index: 1, says: Copy.Note.Job.running, change: job(.running)),
        State(name: "MDM failed", scenario: .chartData, index: 1, says: Copy.Note.Job.failed, change: job(.failed)),
        State(name: "MDM arriving", scenario: .chartData, index: 1, says: Copy.Note.Job.arriving, change: job(.done)),
        State(name: "Draft", scenario: .fivePatients, index: 2, says: Copy.Note.draft),
        State(name: "Draft, new information", scenario: .staleDraft, index: 2, says: Copy.Note.compare),
        State(name: "Draft, new information, no new draft", scenario: .staleDraft, index: 2, says: Copy.Note.preserved, capabilities: DeviceCapabilities()),
        State(name: "Draft, held change", scenario: .fivePatients, index: 2, says: Copy.Held.blocked("RM 12"), change: { snapshot, index in
            let visit = snapshot.patients[index]
            snapshot.conflicts = [SyncConflict(
                id: UUID(), patientID: visit.id, room: visit.displayLabel, complaint: visit.chiefComplaint,
                kind: "lab", occurredAt: Date(timeIntervalSince1970: 1_790_000_000), reason: "note_signed"
            )]
        }),
        State(name: "Awaiting signature", scenario: .pendingSignOff, index: 2, says: Copy.Action.sign),
        State(name: "Signed, queued", scenario: .signed, index: 2, says: Copy.Sign.queued, change: { snapshot, index in
            snapshot.patients[index].signatureConfirmed = false
        }),
        State(name: "Signed, confirmed", scenario: .signed, index: 2, says: Copy.Sign.confirmed),
        State(name: "Signed, prompts not in this build", scenario: .signed, index: 2, says: Copy.Action.promptsNotInBuild, capabilities: DeviceCapabilities()),
        document("Document waiting for a connection", .waitingForConnection, says: Copy.Note.Job.waiting),
        document("Document queued", .queued, says: Copy.Note.Job.queued),
        document("Document running", .running, says: Copy.Note.Job.running),
        document("Document failed", .failed, says: Copy.Document.failed),
        document("Document arriving", .done, says: Copy.Document.arriving),
        document("Document not reviewed", .done, text: "Synthetic", says: Copy.Document.unreviewed),
        document("Document reviewed", .done, text: "Synthetic", says: "Reviewed ", change: { $0.reviewedAt = $0.requestedAt }),
        document("Document copied", .done, text: "Synthetic", says: "Copied ", change: {
            $0.reviewedAt = $0.requestedAt
            $0.lastExport = .init(.copied, at: $0.requestedAt)
        })
    ]

    /// Everything the screen's presenters put in front of the clinician for this visit.
    private func words(_ patient: PatientView, in snapshot: DeviceSnapshot, _ capabilities: DeviceCapabilities) -> [String] {
        let note = NotePresentation(patient)
        let dock = WorkspaceDock(patient, in: snapshot, capabilities: capabilities)
        var words = [note.emptyMessage, dock.caption, dock.primary.title, dock.secondary?.title].compactMap { $0 }
        words += note.sections.flatMap { [$0.text, $0.source, $0.progress?.message].compactMap { $0 } }
        words += WorkspaceActions(patient, in: snapshot, capabilities: capabilities).others
            .filter { $0.action == .runPrompt }.compactMap(\.disabledReason)
        words += patient.derivedDocuments.map(DocumentPresentation.init)
            .map { $0.progress?.message ?? $0.detail }
        if note.isDraft { words.append(Copy.Note.draft) }
        if note.offerDisposition { words.append(Copy.Note.missingMDM) }
        if patient.mdmIsStale { words.append(note.changeMessage) }
        if NotePresentation.Comparison(patient, capabilities: capabilities) != nil { words.append(Copy.Note.compare) }
        if let block = NotePresentation.reviewBlock(patient, in: snapshot) { words.append(block) }
        if patient.phase == .signed { words.append(patient.signatureConfirmed ? Copy.Sign.confirmed : Copy.Sign.queued) }
        return words
    }

    func testEveryNoteStateIsDrawn() throws {
        var pictures = [Data: String]()
        for (offset, state) in states.enumerated() {
            let fixture = FixtureDeviceService(scenario: state.scenario, capabilities: state.capabilities)
            var snapshot = fixture.snapshot
            state.change(&snapshot, state.index)
            let service = StateService(snapshot, fixture.capabilities)
            let model = WorkspaceModel(service: service)
            let patient = snapshot.patients[state.index]
            XCTAssertTrue(words(patient, in: snapshot, fixture.capabilities).contains { $0.contains(state.says) }, state.name)

            // Alternate the appearance, so both are looked at without drawing every state twice.
            let picture = draw(patient, model, style: offset.isMultiple(of: 2) ? .light : .dark)
            let data = try XCTUnwrap(picture.pngData())
            XCTAssertNil(pictures[data], "\(state.name) looks the same as \(pictures[data] ?? "")")
            pictures[data] = state.name
            let attachment = XCTAttachment(image: picture)
            attachment.name = state.name
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }

    private func draw(_ patient: PatientView, _ model: WorkspaceModel, style: UIUserInterfaceStyle) -> UIImage {
        let row = RosterRow.rows(model.snapshot).first { $0.id == patient.id }!
        let screen = NavigationStack {
            PatientWorkspace(
                model: model, patient: patient, row: row, tab: .constant(.note), showingDocuments: .constant(false),
                openConsent: {}, addData: {},
                setDisposition: {}, reviewNote: {}, signNote: {}, exportNote: {}, runPrompt: {}, openDocument: { _ in }, compareMDM: { _ in },
                editContext: { _ in }, switchPatient: {}, reviewHeld: {}, showRecorder: {}
            )
        }.designRoot()
        // Tall enough to show a whole note without scrolling.
        let frame = CGRect(x: 0, y: 0, width: 402, height: 1500)
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map(UIWindow.init(windowScene:)) ?? UIWindow(frame: frame)
        window.frame = frame
        window.overrideUserInterfaceStyle = style
        window.rootViewController = UIHostingController(rootView: screen)
        window.makeKeyAndVisible()
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        defer { window.isHidden = true }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { window.layer.render(in: $0.cgContext) }
    }
}

/// Holds one snapshot still. It draws a state and runs nothing.
@MainActor
private final class StateService: DeviceService {
    let availability = ServiceAvailability.syntheticPreview
    let capabilities: DeviceCapabilities
    let snapshot: DeviceSnapshot

    init(_ snapshot: DeviceSnapshot, _ capabilities: DeviceCapabilities) {
        self.snapshot = snapshot
        self.capabilities = capabilities
    }

    func startShift() async throws { throw DeviceServiceError.unavailable }
    func createPatient(displayLabel: String, chiefComplaint: String) async throws -> UUID { throw DeviceServiceError.unavailable }
    func selectPatient(_ id: UUID) async throws { throw DeviceServiceError.unavailable }
    func setConsent(_ consent: ConsentStatus, for id: UUID) async throws { throw DeviceServiceError.unavailable }
    func setCaptureMode(_ mode: CaptureMode, for id: UUID) async throws { throw DeviceServiceError.unavailable }
    func replaceContext(_ context: [ContextItem], for id: UUID) async throws { throw DeviceServiceError.unavailable }
    func updateNote(_ text: String, for id: UUID) async throws { throw DeviceServiceError.unavailable }
    func savePreference(_ preference: SavedPreference) async throws { throw DeviceServiceError.unavailable }
}
#endif
