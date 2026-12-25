#if DEBUG
import XCTest
import ErNoteDesign
import ErNoteKit
@testable import ErNote

@MainActor
final class SectionEditorTests: XCTestCase {
    private func addChartData(to service: FixtureDeviceService, id: UUID) throws {
        try service.recordDataReviewed("Outside records", for: id)
        try service.setDisposition(.ama, for: id)
    }

    func testAllSixSectionsSaveIndependentlyWithoutChangingChartOrRecording() async throws {
        let service = FixtureDeviceService(scenario: .fivePatients)
        let id = service.snapshot.patients[2].id
        try service.updateNote("Scratch", for: id)
        try addChartData(to: service, id: id)
        let model = WorkspaceModel(service: service)
        let before = model.snapshot
        let patient = before.patients[2]
        XCTAssertEqual(NoteSectionRevision("results", in: patient).text, "Outside records")
        XCTAssertEqual(NoteSectionRevision("disposition", in: patient).text, patient.disposition)
        for key in ["hpi", "ros", "exam", "results", "mdm", "disposition"] {
            let original = NoteSectionRevision(key, in: patient)
            await model.saveSection("Revised \(key)", replacing: original)
            XCTAssertNil(model.errors[.editSection(id)])
            let edited = try XCTUnwrap(model.snapshot.patients[2].sections.first { $0.section == key })
            XCTAssertEqual(edited.version, (original.section?.version ?? 0) + 1)
            XCTAssertEqual(edited.sourceEncounterIds, original.section?.sourceEncounterIds ?? [])
        }
        let revised = model.snapshot.patients[2]
        let cards = NotePresentation(revised).sections
        XCTAssertEqual(cards.map(\.text), cards.map { "Revised \($0.id)" })
        XCTAssertEqual(cards.first?.source, "version 2 · edited by hand · from encounter 1")
        XCTAssertEqual(revised.note, "Scratch")
        XCTAssertEqual(revised.dataReviewed, patient.dataReviewed)
        XCTAssertEqual(revised.disposition, patient.disposition)
        XCTAssertEqual(model.snapshot.selectedPatientID, before.selectedPatientID)
        XCTAssertEqual(model.snapshot.patients[0], before.patients[0])
    }

    func testEditRequiresReviewAgainAndInvalidatesAnOlderOffer() async {
        let service = FixtureDeviceService(scenario: .staleDraft)
        let model = WorkspaceModel(service: service)
        let id = model.snapshot.patients[2].id
        await model.reviewReady(for: id)
        let ready = model.snapshot.patients[2]
        XCTAssertEqual(ready.phase, .pendingSignOff)
        XCTAssertTrue(NotePresentation.canEdit(ready, capabilities: model.capabilities))
        await model.saveSection("Updated history", replacing: NoteSectionRevision("hpi", in: ready))
        let revised = model.snapshot.patients[2]
        XCTAssertEqual(revised.phase, .finalizing)
        XCTAssertEqual(revised.mdmCandidate?.isStale, true)
        XCTAssertTrue(NotePresentation(revised).isDraft)
    }

    func testManualMDMEditsKeepTheOriginalChangeFeedAndBlockAnOlderCandidate() async throws {
        let service = FixtureDeviceService(scenario: .staleDraft)
        let model = WorkspaceModel(service: service)
        let before = service.snapshot.patients[2]
        let offer = try XCTUnwrap(before.mdmCandidate)
        let generated = try XCTUnwrap(OverviewPresentation.changes(before)?.message)
        for text in ["First correction", "Second correction"] {
            let base = NoteSectionRevision("mdm", in: model.snapshot.patients[2])
            await model.saveSection(text, replacing: base)
            let edited = model.snapshot.patients[2]
            XCTAssertEqual(NoteSectionRevision("mdm", in: edited).text, text)
            XCTAssertEqual(OverviewPresentation.changes(edited)?.message, generated)
            XCTAssertEqual(edited.changesSinceDraft, before.changesSinceDraft)
            XCTAssertEqual(NotePresentation(edited).changeMessage, Copy.Note.checkEdits)
            XCTAssertNil(NotePresentation.Comparison(edited, capabilities: model.capabilities))
            XCTAssertFalse(OverviewPresentation.source(of: offer.draft, in: edited).contains(Copy.Note.edited))
        }
        let corrected = model.snapshot
        await model.resolveMDM(.useNew, candidateID: offer.id, for: before.id)
        XCTAssertNotNil(model.errors[.resolveMDM(before.id)])
        XCTAssertEqual(model.snapshot, corrected)
    }

    func testEditorAndReviewOmitProvenanceForBlankSectionWithFallbackText() {
        var patient = FixtureDeviceService(scenario: .fivePatients).snapshot.patients[2]
        patient.dataReviewed = ["Reviewed outside records"]
        patient.sections.append(NoteSectionDto(
            section: "results", content: "  ", version: 4, generatedAtMs: 0, sourceEncounterIds: []
        ))
        let revision = NoteSectionRevision("results", in: patient)
        XCTAssertEqual(revision.text, "Reviewed outside records")
        XCTAssertNil(NotePresentation.source(for: revision, in: patient))
        XCTAssertNil(NotePresentation(patient).sections.first { $0.id == "results" }?.source)
    }

    func testRefusesStaleVersionsAndChangedUnversionedEntries() async throws {
        let service = FixtureDeviceService(scenario: .fivePatients)
        let model = WorkspaceModel(service: service)
        let patient = service.snapshot.patients[2]
        let original = NoteSectionRevision("mdm", in: patient)
        await model.saveSection("First edit", replacing: original)
        try addChartData(to: service, id: patient.id)
        let before = service.snapshot
        for base in [original, NoteSectionRevision("results", in: patient)] {
            await model.saveSection("Late edit", replacing: base)
            XCTAssertNotNil(model.errors[.editSection(patient.id)])
            XCTAssertEqual(model.snapshot, before)
        }
    }

    func testEditorExplainsBlockedSavesAndRechecksAfterRefresh() {
        let service = FixtureDeviceService(scenario: .fivePatients)
        var snapshot = service.snapshot
        let hpi = NoteSectionRevision("hpi", in: snapshot.patients[2])
        func reason(_ text: String) -> String? {
            NotePresentation.editBlock(hpi, text: text, in: snapshot, capabilities: service.capabilities)
        }
        XCTAssertNil(reason("New text"))
        XCTAssertEqual(reason(hpi.text), Copy.Note.editUnchanged)
        XCTAssertEqual(reason("  "), Copy.Note.editEmpty)
        snapshot.patients[0].recorder = .pendingStop
        XCTAssertEqual(reason("New text"), Copy.SwitchPatient.stopping("RM 7"))
        snapshot = service.snapshot
        snapshot.patients[2].sections.removeFirst()
        XCTAssertEqual(reason("New text"), Copy.Note.editChanged)
        snapshot.patients[2].phase = .signed
        XCTAssertEqual(reason("New text"), Copy.Note.reviewUnavailable)
        snapshot.patients.removeAll()
        XCTAssertEqual(reason("New text"), Copy.Note.reviewUnavailable)
    }

    func testSectionGuardsRefuseWrites() async {
        for service in [FixtureDeviceService(scenario: .signed), FixtureDeviceService(scenario: .stopping),
                        FixtureDeviceService(scenario: .fivePatients, capabilities: DeviceCapabilities())] {
            let model = WorkspaceModel(service: service)
            let before = model.snapshot
            let patient = before.patients[2]
            if !before.patients.contains(where: { $0.recorder == .pendingStop }) {
                XCTAssertFalse(NotePresentation.canEdit(patient, capabilities: model.capabilities))
            }
            await model.saveSection("Change", replacing: NoteSectionRevision("hpi", in: patient))
            XCTAssertNotNil(model.errors[.editSection(patient.id)])
            XCTAssertEqual(model.snapshot, before)
        }
    }

    func testEmptyUnchangedAndUnknownSectionsDoNotCreateVersions() async {
        let model = WorkspaceModel(service: FixtureDeviceService(scenario: .fivePatients))
        let before = model.snapshot
        let patient = before.patients[2]
        let hpi = NoteSectionRevision("hpi", in: patient)
        for (base, text) in [(hpi, " \n"), (hpi, hpi.text), (NoteSectionRevision("other", in: patient), "New")] {
            await model.saveSection(text, replacing: base)
            XCTAssertNotNil(model.errors[.editSection(patient.id)])
            XCTAssertEqual(model.snapshot, before)
        }
    }
}
#endif
