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

    func testReviewRequiresFinalizingAndTheCurrentNonblankMDM() {
        let snapshot = FixtureDeviceService(scenario: .staleDraft).snapshot
        var patient = snapshot.patients[2]
        func reason() -> String? { NotePresentation.reviewBlock(patient, in: snapshot) }
        XCTAssertNil(reason(), "Changes do not replace the current MDM or require accepting a candidate")
        patient.sections = []
        XCTAssertEqual(reason(), Copy.Note.reviewNeedsMDM)
        patient.sections = [section("mdm", " \n ")]
        XCTAssertEqual(reason(), Copy.Note.reviewNeedsMDM)
        patient.sections = [section("mdm", "Draft")]
        patient.encounters = []
        patient.encounterCount = 0
        XCTAssertNil(reason(), "Review also works without a recording")
        for phase in [ClinicalPhaseDto.registered, .encountering, .idle, .pendingSignOff, .signed] {
            patient.phase = phase
            XCTAssertEqual(reason(), Copy.Note.reviewUnavailable)
        }
    }

    func testReviewChecksEveryStopAndTranscriptButDoesNotRequireSummarization() {
        let snapshot = FixtureDeviceService(scenario: .staleDraft).snapshot
        var patient = snapshot.patients[2]
        func reason(stop: Int64?, ready: Bool) -> String? {
            patient.encounters[1] = EncounterDto(
                id: "second", number: 2, solo: false, startedAtMs: 0, stoppedAtMs: stop,
                audioStatus: "transcribed", transcriptReady: ready, summarized: false
            )
            return NotePresentation.reviewBlock(patient, in: snapshot)
        }
        XCTAssertEqual(reason(stop: nil, ready: true), "Encounter 2 is still open.")
        XCTAssertEqual(reason(stop: 1, ready: false), "Encounter 2 is waiting for a transcript.")
        XCTAssertNil(reason(stop: 1, ready: true))
        let stopping = FixtureDeviceService(scenario: .stopping).snapshot
        XCTAssertEqual(NotePresentation.reviewBlock(stopping.patients[2], in: stopping),
                       Copy.SwitchPatient.stopping("RM 7"))
    }

    func testComparisonRequiresThisDraftAndAnUnsignedVisitWithRefresh() throws {
        let fixture = FixtureDeviceService(scenario: .staleDraft)
        var patient = fixture.snapshot.patients[2]
        func comparison() -> NotePresentation.Comparison? {
            NotePresentation.Comparison(patient, capabilities: fixture.capabilities)
        }
        let offer = try XCTUnwrap(comparison())
        XCTAssertEqual(offer.currentSource, "version 2 · from encounter 1")
        XCTAssertEqual(offer.newSource, "version 3 · from encounters 1–2")
        XCTAssertEqual(NotePresentation(patient).sections[4].text, offer.current.content)
        XCTAssertFalse(patient.sections.contains(offer.candidate.draft))
        XCTAssertNil(NotePresentation.Comparison(patient, capabilities: DeviceCapabilities()))
        patient.phase = .signed
        XCTAssertNil(comparison())
        patient.phase = .pendingSignOff
        XCTAssertNotNil(comparison())
        patient.mdmIsStale = false
        XCTAssertNil(comparison())
        patient.mdmIsStale = true
        patient.sections = [section("mdm", "Later revision")]
        XCTAssertNil(comparison())
        patient.sections = []
        XCTAssertNil(comparison())
    }

    func testNoComparisonWhileAnMDMIsGeneratingOrWithoutTextToCompare() {
        let fixture = FixtureDeviceService(scenario: .staleDraft)
        var patient = fixture.snapshot.patients[2]
        func comparison() -> NotePresentation.Comparison? {
            NotePresentation.Comparison(patient, capabilities: fixture.capabilities)
        }
        XCTAssertNotNil(comparison())
        patient.mdmRunning = true
        XCTAssertNil(comparison())
        patient.mdmRunning = false
        patient.sections = [section("mdm", " \n ").with(version: 2)]
        XCTAssertNil(comparison(), "a blank draft is nothing to compare")
        patient.sections = [section("mdm", "Current").with(version: 2)]
        XCTAssertNotNil(comparison())
        patient.mdmCandidate = nil
        XCTAssertNil(comparison())
    }

    func testAHeldChangeBlocksReviewAndEditingOnItsOwnVisit() {
        let fixture = FixtureDeviceService(scenario: .staleDraft)
        var snapshot = fixture.snapshot
        let visit = snapshot.patients[2]
        let original = NoteSectionRevision("hpi", in: visit)
        func edit() -> String? {
            NotePresentation.editBlock(original, text: "Edited", in: snapshot, capabilities: fixture.capabilities)
        }
        func hold(on patient: PatientView) {
            snapshot.conflicts = [SyncConflict(
                id: UUID(), patientID: patient.id, room: patient.displayLabel, complaint: patient.chiefComplaint,
                kind: "lab", occurredAt: .now, reason: "note_signed"
            )]
        }
        hold(on: snapshot.patients[1])
        XCTAssertNil(NotePresentation.reviewBlock(visit, in: snapshot))
        XCTAssertNil(edit())
        hold(on: visit)
        XCTAssertEqual(NotePresentation.reviewBlock(visit, in: snapshot), Copy.Held.blocked("RM 12"))
        XCTAssertEqual(edit(), Copy.Held.blocked("RM 12"))
    }

    func testNoContentExplainsTheNextStepWithoutIncludingScratchOrSeparateText() {
        var patient = PatientView(id: UUID(), displayLabel: "", chiefComplaint: "Synthetic",
                                  note: "Scratch")
        let prompt = SavedPreference(name: "Work note", instructions: "Synthetic", version: 1, kind: .custom)
        patient.derivedDocuments = [DerivedDocument(prompt: prompt, noteVersion: 1, requestedAt: .now, status: .done, text: "Separate")]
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

    /// 5.7.2: the MDM card carries the request. Sent, Generating and Ready are the three steps.
    func testMDMCardShowsEachJobStateAndNeverHidesExistingText() {
        var patient = FixtureDeviceService(scenario: .chartData).snapshot.patients[1]
        let requested = Date(timeIntervalSince1970: 1_790_000_000)
        let expected: [(MdmJob.Status, [PipelineStage.State], String)] = [
            (.waitingForConnection, [.blocked, .waiting, .waiting], Copy.Note.Job.waiting),
            (.queued, [.done, .waiting, .waiting], Copy.Note.Job.queued),
            (.running, [.done, .active, .waiting], Copy.Note.Job.running),
            (.failed, [.done, .failed, .waiting], Copy.Note.Job.failed)
        ]
        for (status, states, message) in expected {
            patient.mdmJob = MdmJob(status, requestedAt: requested)
            let note = NotePresentation(patient)
            let mdm = note.sections[4]
            XCTAssertEqual(mdm.id, "mdm")
            XCTAssertNil(mdm.text)
            let first = status == .waitingForConnection ? "On this phone" : "Sent"
            XCTAssertEqual(mdm.progress?.stages.map(\.label), [first, "Generating", "Ready"], "nothing is called sent before it is")
            XCTAssertEqual(mdm.progress?.stages.map(\.state), states, "\(status)")
            XCTAssertEqual(mdm.progress?.message, message)
            XCTAssertEqual(mdm.progress?.detail,
                           Copy.Note.Job.requested(requested.formatted(date: .omitted, time: .shortened)))
            XCTAssertTrue(note.sections.filter { $0.id != "mdm" }.allSatisfy { $0.progress == nil })
        }
        // Done on the server, with the draft still to sync: say so, not "Not documented".
        patient.mdmJob = MdmJob(.done, requestedAt: requested)
        let arriving = NotePresentation(patient).sections[4].progress
        XCTAssertEqual(arriving?.stages.map(\.state), [.done, .done, .active])
        XCTAssertEqual(arriving?.message, Copy.Note.Job.arriving)
        XCTAssertFalse(NotePresentation(patient).offerDisposition, "the MDM exists, so it is too late to go first")
        var snapshot = FixtureDeviceService(scenario: .chartData).snapshot
        snapshot.patients[1] = patient
        let dock = WorkspaceDock(patient, in: snapshot, capabilities: FixtureDeviceService(scenario: .chartData).capabilities)
        XCTAssertEqual(dock.primary.action, .generateMDM)
        XCTAssertEqual(dock.primary.disabledReason, Copy.Note.Job.arriving, "a second request is not offered")
        XCTAssertEqual(dock.pinnedCaption, Copy.Action.pinnedMDMArriving)

        patient.sections.append(section("mdm", "Earlier draft"))
        XCTAssertNil(NotePresentation(patient).sections[4].progress, "a done request with its draft is the draft itself")
        patient.mdmJob = MdmJob(.failed, requestedAt: requested)
        let kept = NotePresentation(patient).sections[4]
        XCTAssertEqual(kept.text, "Earlier draft")
        XCTAssertEqual(kept.progress?.message, Copy.Note.Job.failed)
    }

    func testARequestOnAnEmptyNoteDrawsTheMDMCardInsteadOfEmptyGuidance() {
        var patient = FixtureDeviceService(scenario: .chartData).snapshot.patients[1]
        patient.sections = []
        patient.dataReviewed = []
        XCTAssertEqual(NotePresentation(patient).emptyMessage, Copy.Note.missingMDM)
        patient.mdmJob = MdmJob(.failed, requestedAt: .now)
        let failed = NotePresentation(patient)
        XCTAssertNil(failed.emptyMessage, "a failure is never hidden behind the empty state")
        XCTAssertEqual(failed.sections.first { $0.id == "mdm" }?.progress?.stages[1].state, .failed)
        XCTAssertTrue(failed.offerDisposition, "a failed request can still take a disposition first")

        // A core that only reports the running flag still draws the steps, with no time.
        patient.mdmJob = nil
        patient.mdmRunning = true
        let running = NotePresentation(patient).sections.first { $0.id == "mdm" }?.progress
        XCTAssertEqual(running?.stages[1].state, .active)
        XCTAssertNil(running?.detail)
    }
}

private extension NoteSectionDto {
    func with(version: UInt64) -> NoteSectionDto {
        NoteSectionDto(section: section, content: content, version: version,
                       generatedAtMs: generatedAtMs, sourceEncounterIds: sourceEncounterIds)
    }
}
#endif
