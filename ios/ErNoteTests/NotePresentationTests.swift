#if DEBUG
import XCTest
import ErNoteDesign
import ErNoteKit
@testable import ErNote

@MainActor
final class NotePresentationTests: XCTestCase {
    private func section(_ key: String, _ content: String, sources: [String] = []) -> NoteSectionDto {
        NoteSectionDto(section: key, content: content, version: 7, generatedAtMs: 0, sourceEncounterIds: sources)
    }

    func testCardsKeepClinicalOrderAndEachSectionsOwnSources() {
        var patient = FixtureDeviceService(scenario: .chartData).snapshot.patients[1]
        let ids = patient.encounters.map(\.id)
        let hpi = patient.sections[0]
        patient.sections = [
            section("disposition", "Generated plan"), section("mdm", "Draft", sources: [ids[2]]),
            section("exam", "Exam", sources: [ids[0], "unresolved"]), hpi,
            section("ros", "Systems"), section("results", "Reviewed")
        ]
        patient.disposition = "Structured disposition"
        let note = NotePresentation(patient)
        XCTAssertTrue(note.isDraft)
        XCTAssertFalse(note.offerDisposition)
        XCTAssertNil(note.emptyMessage)
        XCTAssertEqual(note.sections.map(\.title), [
            "HPI", "Review of systems", "Physical exam", "Results reviewed", "Medical decision making", "Disposition"
        ])
        XCTAssertEqual(note.sections.map(\.text), [hpi.content, "Systems", "Exam", "Reviewed", "Draft", "Generated plan"])
        XCTAssertEqual(note.sections.map(\.source), [
            "version 4 · from encounters 1–3", "version 7", "version 7 · from 2 encounters",
            "version 7", "version 7 · from encounter 3", "version 7"
        ])
    }

    func testOnlyExplicitlyReviewedDataAppearsAndFallbacksHaveNoGeneratedSource() {
        var patient = FixtureDeviceService(scenario: .chartData).snapshot.patients[1]
        patient.sections += [section("ros", "  "), section("disposition", "\n")]
        patient.dataReviewed = ["Reviewed first", " ", "Second\nline"]
        patient.disposition = "Admit"
        patient.dispositionText = "  "
        let note = NotePresentation(patient)
        XCTAssertEqual(note.sections.map(\.text), [patient.sections[0].content, nil, nil, "Reviewed first\nSecond\nline", nil, "Admit"])
        XCTAssertTrue(note.sections.dropFirst().allSatisfy { $0.source == nil })
        patient.dataReviewed = []
        patient.dispositionText = "Formatted plan"
        let updated = NotePresentation(patient)
        XCTAssertNil(updated.sections[3].text, "Chart results alone do not attest review")
        XCTAssertEqual(updated.sections.last?.text, "Formatted plan")
    }

    func testDraftEndsAtReviewAndDoesNotReturnAfterSigning() {
        for scenario in [FixtureDeviceService.Scenario.fivePatients, .staleDraft, .pendingSignOff, .signed] {
            let patient = FixtureDeviceService(scenario: scenario).snapshot.patients[2]
            let note = NotePresentation(patient)
            XCTAssertEqual(note.isDraft, scenario == .fivePatients || scenario == .staleDraft)
            XCTAssertFalse(note.offerDisposition)
            XCTAssertEqual(note.sections[4].text, "Synthetic decision making draft.")
        }
    }

    func testNoContentExplainsTheNextStepWithoutIncludingScratchOrSeparateText() {
        var patient = PatientView(id: UUID(), displayLabel: "", chiefComplaint: "Synthetic",
                                  note: "Scratch", separateDraft: "Separate")
        patient.sections = [section("hpi", "\n")]
        let empty = NotePresentation(patient)
        XCTAssertTrue(empty.sections.isEmpty)
        XCTAssertFalse(empty.isDraft)
        XCTAssertEqual(empty.emptyMessage, Copy.Note.emptyMessage)
        XCTAssertEqual(NotePresentation(FixtureDeviceService(scenario: .fivePatients).snapshot.patients[0]).emptyMessage,
                       Copy.Note.emptyRecording)
        XCTAssertEqual(NotePresentation(FixtureDeviceService(scenario: .processing).snapshot.patients[0]).emptyMessage,
                       Copy.Note.emptyProcessing)
        patient.phase = .signed
        XCTAssertEqual(NotePresentation(patient).emptyMessage, Copy.Note.emptyLocked)
    }

    func testDispositionIsOptionalAndOnlyOfferedBeforeGeneration() {
        var patient = FixtureDeviceService(scenario: .chartData).snapshot.patients[1]
        XCTAssertTrue(NotePresentation(patient).offerDisposition)
        patient.sections = []
        patient.dataReviewed = []
        let chartOnly = NotePresentation(patient)
        XCTAssertEqual(chartOnly.emptyMessage, Copy.Note.missingMDM)
        XCTAssertTrue(chartOnly.offerDisposition)
        patient.mdmRunning = true
        XCTAssertFalse(NotePresentation(patient).offerDisposition)
        XCTAssertNil(NotePresentation(patient).emptyMessage)
        patient.mdmRunning = false
        patient.dispositionKind = "admit"
        XCTAssertFalse(NotePresentation(patient).offerDisposition)
    }
}
#endif
