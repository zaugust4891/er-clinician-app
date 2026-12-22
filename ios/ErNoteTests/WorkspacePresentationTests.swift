#if DEBUG
import XCTest
import ErNoteDesign
import ErNoteKit
@testable import ErNote

/// Tasks 5.4.3 to 5.4.8: the tab counts, what the dock shows, the Overview, its encounter
/// rows and the changes since the draft.
@MainActor
final class WorkspacePresentationTests: XCTestCase {
    private typealias Scenario = FixtureDeviceService.Scenario

    private func dock(
        _ scenario: Scenario, _ index: Int, capabilities: DeviceCapabilities? = nil,
        change: (inout DeviceSnapshot) -> Void = { _ in }
    ) -> WorkspaceDock {
        let fixture = FixtureDeviceService(scenario: scenario, capabilities: capabilities)
        var snapshot = fixture.snapshot
        change(&snapshot)
        return WorkspaceDock(snapshot.patients[index], in: snapshot, capabilities: fixture.capabilities)
    }

    private func patient(_ scenario: Scenario, _ index: Int) -> PatientView {
        FixtureDeviceService(scenario: scenario).snapshot.patients[index]
    }

    private func registered(_ scenario: Scenario = .emptyShift) -> PatientView {
        let fixture = FixtureDeviceService(scenario: scenario)
        let id = fixture.createPatient(displayLabel: "RM 9", chiefComplaint: "Synthetic")
        return fixture.snapshot.patients.first { $0.id == id }!
    }

    private func encounter(_ number: UInt32, seconds: Int64? = 60, solo: Bool = false) -> EncounterDto {
        EncounterDto(
            id: "e\(number)", number: number, solo: solo, startedAtMs: Int64(number) * 1_000_000,
            stoppedAtMs: seconds.map { Int64(number) * 1_000_000 + $0 * 1000 }, audioStatus: "transcribed",
            transcriptReady: true, summarized: true
        )
    }

    // MARK: Tabs

    func testTabCountsMatchWhatEachTabLists() {
        var full = patient(.chartData, 1)
        full.context = [ContextItem(category: .history, text: "Synthetic", source: "Synthetic", observedAt: nil)]
        let items = WorkspaceTab.items(full)
        XCTAssertEqual(items.map(\.title), ["Overview", "Chart data", "Note"])
        XCTAssertEqual(items.map(\.count), [nil, 9, 1], "7 items, 1 reviewed, 1 context; 1 section")
        // A disposition is not a chart entry.
        full.dispositionKind = "admit"
        XCTAssertEqual(WorkspaceTab.items(full)[1].count, 9)
        XCTAssertEqual(WorkspaceTab.items(registered()).map(\.count), [nil, nil, nil])
    }

    func testOnlyResultArrivalsBadgeTheBoardAndChartWithoutChangingCounts() {
        var snapshot = FixtureDeviceService(scenario: .staleDraft).snapshot
        let draft = snapshot.patients[2]
        XCTAssertEqual(RosterRow.rows(snapshot).map(\.resultUpdate), [nil, nil, .newResults, nil, nil])
        XCTAssertEqual(WorkspaceTab.items(draft).map(\.resultUpdate), [nil, .newResults, nil])
        XCTAssertEqual(WorkspaceTab.items(draft)[1].count, 3)
        snapshot.patients[2].changesSinceDraft.removeAll {
            if case .objective(let item) = $0.item { return item.category == .lab }
            return false
        }
        XCTAssertNil(snapshot.patients[2].resultUpdate, "A medication, encounter and consult are not results")
        snapshot.patients[2] = draft
        snapshot.patients[2].mdmIsStale = false
        XCTAssertNil(snapshot.patients[2].resultUpdate)
        XCTAssertNil(patient(.chartData, 1).resultUpdate, "An abnormal result alone is not new")
    }

    func testCorrectionIsExplicitVisitScopedAndSurvivesReview() async throws {
        let service = FixtureDeviceService(scenario: .fivePatients)
        let visit = service.snapshot.patients[0]
        try service.preview(.correctedResult, for: visit.id)
        let rows = RosterRow.rows(service.snapshot)
        XCTAssertEqual(rows.map(\.resultUpdate), [.corrected, nil, nil, nil, nil])
        XCTAssertEqual(rows[0].status, "Recording")
        let patient = service.snapshot.patients[0]
        XCTAssertEqual(WorkspaceTab.items(patient).map(\.resultUpdate), [nil, .corrected, nil])
        let row = try XCTUnwrap(ChartDataPresentation(patient).groups.first?.rows.first)
        XCTAssertEqual(row.badges, [.corrected, .needsReview, .stale])
        var edit = ClinicalEntryDraft.editing(try XCTUnwrap(row.context))
        edit.reviewed = true
        guard case .context(let item) = edit.command else { return XCTFail("Expected context") }
        try await service.saveContext(item, for: visit.id)
        let reviewed = ChartDataPresentation(service.snapshot.patients[0])
        XCTAssertEqual(reviewed.groups.first?.rows.first?.badges, [.corrected, .stale])
        XCTAssertThrowsError(try service.preview(.correctedResult, for: service.snapshot.patients[4].id))
    }

    func testStaleUnreviewedContextIsNotACorrection() {
        var visit = registered()
        visit.context = [ContextItem(category: .lab, text: "Corrected", source: "Synthetic",
                                     observedAt: nil, needsReview: true, isStale: true)]
        XCTAssertNil(visit.resultUpdate)
        XCTAssertEqual(ChartDataPresentation(visit).groups.first?.rows.first?.badges, [.needsReview, .stale])
    }

    /// All fixtures use the same five rooms. Pin their exceptions independently of the presenters.
    func testWorkspaceHeaderCountsOverviewAndMismatchAcrossFixtures() throws {
        for scenario in Scenario.allCases {
            let service = FixtureDeviceService(scenario: scenario)
            if scenario == .emptyShift {
                _ = service.createPatient(displayLabel: "", chiefComplaint: "Synthetic")
            }
            let snapshot = service.snapshot
            let rows = RosterRow.rows(snapshot)
            let empty = scenario == .emptyShift
            XCTAssertEqual(rows.map(\.label), empty ? ["Patient 1"] : ["RM 7", "RM 4", "RM 12", "RM 3", "Hall 2"])
            var phases: [NotePhaseToken] = [.encountering, .idle, .finalizing, .pendingSignOff, .signed]
            var notes: [Int?] = [nil, 1, 2, 2, 2]
            switch scenario {
            case .emptyShift:
                phases = [.registered]
                notes = [nil]
            case .processing:
                phases = [.idle, .idle, .idle, .pendingSignOff, .signed]
                notes = [nil, nil, nil, 2, 2]
            case .encounterGap: phases[0] = .idle
            case .pendingSignOff: phases[2] = .pendingSignOff
            case .signed: phases[2] = .signed
            case .closeoutComplete: phases = Array(repeating: .signed, count: 5)
            default: break
            }
            XCTAssertEqual(rows.map(\.phase), phases, scenario.rawValue)
            let live = ![Scenario.emptyShift, .processing, .interrupted, .stopping, .encounterGap, .closeoutComplete]
                .contains(scenario)
            for (index, patient) in snapshot.patients.enumerated() {
                let context = "\(scenario) row \(index)"
                let stale = scenario == .staleDraft && index == 2
                let full = scenario == .chartData && index == 1
                let signedHistory = scenario == .signed && index == 2
                let count: Int? = full ? 8 : stale ? 3 : signedHistory ? 1 : nil
                XCTAssertEqual(rows[index].complaint, patient.chiefComplaint, context)
                XCTAssertEqual(rows[index].consent, empty ? .unknown : .granted, context)
                XCTAssertEqual(WorkspaceTab.items(patient).map(\.count), [nil, count, notes[index]], context)
                let overview = OverviewPresentation(patient)
                XCTAssertEqual(overview.isEmpty, empty, context)
                XCTAssertEqual(overview.note?.text != nil, notes[index] != nil, context)
                XCTAssertEqual(overview.tiles.count, empty ? 0 : 4, context)
                XCTAssertEqual(overview.changes?.items.count, stale ? 4 : nil, context)
                XCTAssertEqual(overview.encounters.count, empty ? 0 : full ? 3 : 1, context)
                let warning = RecordingMismatch(patient, in: snapshot, capabilities: service.capabilities)
                if live && index != 0 {
                    let mismatch = try XCTUnwrap(warning, context)
                    XCTAssertEqual(mismatch.recordingID, rows[0].id, context)
                    XCTAssertEqual(mismatch.announcement, "Recording RM 7. You are reading \(rows[index].label).", context)
                    XCTAssertEqual(mismatch.pauseTitle, "Pause RM 7", context)
                    XCTAssertEqual(mismatch.switchTitle, "Switch recording to \(rows[index].label)", context)
                    XCTAssertEqual(mismatch.switchDisabledReason != nil,
                                   [.signed, .pendingSignOff].contains(phases[index]), context)
                } else {
                    XCTAssertNil(warning, context)
                }
            }
        }
    }

    func testMismatchUsesVisitIDsAndRespectsTheViewedPatientsRecordingRules() throws {
        let service = FixtureDeviceService(scenario: .fivePatients)
        _ = service.createPatient(displayLabel: "", chiefComplaint: "Synthetic")
        var snapshot = service.snapshot
        func warning() throws -> RecordingMismatch {
            try XCTUnwrap(RecordingMismatch(snapshot.patients[5], in: snapshot, capabilities: service.capabilities))
        }
        XCTAssertEqual(try warning().switchTitle, "Switch recording to Patient 6")
        for consent in [ConsentStatus.unknown, .declined, .revoked] {
            snapshot.patients[5].consent = consent
            XCTAssertEqual(try warning().switchDisabledReason, Copy.Recorder.consentHint)
        }
        snapshot.patients[5].captureMode = .soloDictation
        XCTAssertNil(try warning().switchDisabledReason)
        snapshot.patients[5].phase = .encountering
        XCTAssertEqual(try warning().switchDisabledReason, Copy.Recorder.openEncounterHint)
        let duplicate = service.createPatient(displayLabel: "RM 7", chiefComplaint: "Synthetic")
        let other = try XCTUnwrap(service.snapshot.patients.first { $0.id == duplicate })
        let sameRoom = try XCTUnwrap(RecordingMismatch(other, in: service.snapshot, capabilities: service.capabilities))
        XCTAssertEqual(sameRoom.pauseTitle, "Pause RM 7 (Patient 1)")
        XCTAssertEqual(sameRoom.switchTitle, "Switch recording to RM 7 (Patient 7)")
    }

    func testStaleSwitchCannotStopANewRecordingOrBypassConsent() async throws {
        let service = FixtureDeviceService(scenario: .fivePatients)
        let model = WorkspaceModel(service: service)
        let original = model.snapshot.patients[0].id
        let target = model.snapshot.patients[1].id
        let other = model.snapshot.patients[2].id
        try service.setConsent(.revoked, for: target)
        let refused = await model.startRecording(for: target, switchingFrom: original)
        XCTAssertEqual(refused, .needsConsent)
        XCTAssertEqual(RecorderPresentation.current(model.snapshot)?.id, original)
        try service.setConsent(.granted, for: target)
        await model.startRecording(for: other, switchingFrom: original)
        XCTAssertEqual(RecorderPresentation.current(model.snapshot)?.id, other)
        let stale = await model.startRecording(for: target, switchingFrom: original)
        XCTAssertEqual(stale, .notSwitched)
        XCTAssertEqual(RecorderPresentation.current(model.snapshot)?.id, other)
    }

    func testFailedMismatchSwitchExplainsThatThePreviousRecordingStopped() async {
        let model = WorkspaceModel(service: FixtureDeviceService(scenario: .storageLow))
        let target = model.snapshot.patients[1].id
        let result = await model.startRecording(for: target, switchingFrom: model.snapshot.patients[0].id)
        XCTAssertEqual(result, .notRecording)
        XCTAssertNil(RecorderPresentation.current(model.snapshot))
        XCTAssertEqual(model.errors[.recording(target)], "The recording for RM 7 stopped. " + Copy.Failure.storageLow.message)
    }

    // MARK: Dock

    /// The gate: every fixture opens to the right primary action.
    func testPrimaryActionForEveryFixturePatient() {
        let expected: [WorkspaceActions.Action] = [.pause, .generateMDM, .reviewDraft, .sign, .copyNote]
        for scenario in Scenario.allCases where scenario != .emptyShift {
            var actions = expected
            switch scenario {
            case .closeoutComplete: actions = Array(repeating: .copyNote, count: 5)
            case .interrupted: actions[0] = .recover
            case .encounterGap:
                actions[0] = .record
                XCTAssertTrue(dock(scenario, 0).primary.isEnabled)
            case .processing: actions = [.record, .record, .record, .sign, .copyNote]
            case .pendingSignOff: actions[2] = .sign
            case .signed: actions[2] = .copyNote
            default: break
            }
            XCTAssertEqual((0..<5).map { dock(scenario, $0).primary.action }, actions, scenario.rawValue)
        }
    }

    /// A dock may never show a disabled button without its reason, or an action that does nothing.
    func testEveryDisabledActionHasItsReasonBesideIt() {
        var bare = DeviceCapabilities()
        bare.sync = true
        for scenario in Scenario.allCases where scenario != .emptyShift {
            for capabilities in [nil, bare] {
                for index in 0..<5 {
                    for consent in [ConsentStatus.granted, .unknown, .declined, .revoked] {
                        let dock = dock(scenario, index, capabilities: capabilities) { $0.patients[index].consent = consent }
                        for item in [dock.primary, dock.secondary].compactMap({ $0 }) {
                            if let reason = item.disabledReason {
                                XCTAssertTrue(dock.caption?.contains(reason) == true, "\(scenario) \(index) \(item)")
                            } else {
                                XCTAssertFalse(
                                    [.sign, .copyNote, .share, .runPrompt].contains(item.action),
                                    "\(item.title) has no screen yet"
                                )
                            }
                        }
                        XCTAssertFalse(!dock.primary.isEnabled && dock.pinnedCaption == nil, "\(scenario) \(index)")
                    }
                }
            }
        }
    }

    func testDockNamesWhoseRecordingStops() {
        let idle = dock(.fivePatients, 1)
        XCTAssertEqual(idle.secondary?.title, "Switch and record")
        // 5.7.2: Generate MDM is enabled, so only the switch needs words.
        XCTAssertEqual(idle.primary.title, "Generate MDM")
        XCTAssertTrue(idle.primary.isEnabled)
        XCTAssertEqual(idle.caption, "Switch and record stops the RM 7 recording.")
        XCTAssertNil(idle.pinnedCaption)
        var bare = DeviceCapabilities()
        bare.recording = true
        let release = dock(.fivePatients, 1, capabilities: bare)
        XCTAssertEqual(release.primary.disabledReason, "MDM generation isn't available in this build.")
        XCTAssertEqual(release.pinnedCaption, "Not in this build.")
        let waiting = dock(.fivePatients, 1) {
            $0.patients[1].mdmRunning = true
            $0.patients[1].mdmJob = MdmJob(.waitingForConnection, requestedAt: .now)
        }
        XCTAssertEqual(waiting.primary.disabledReason, "The MDM request is waiting for a connection.")
        XCTAssertEqual(waiting.pinnedCaption, "Waiting for a connection.")

        let notYet = dock(.fivePatients, 1) { $0.patients[1].sections = [] }
        XCTAssertEqual(notYet.primary.title, "Switch and record")
        XCTAssertEqual(notYet.caption, "Switch and record stops the RM 7 recording.")
        XCTAssertEqual(notYet.pinnedCaption, "Stops RM 7.")
        XCTAssertNil(dock(.fivePatients, 0).caption, "Pause stops this patient's own recording")
    }

    func testDockWithoutConsentOffersSoloDictation() {
        let dock = dock(.processing, 0) { $0.patients[0].consent = .declined }
        XCTAssertEqual(dock.primary.action, .record)
        XCTAssertFalse(dock.primary.isEnabled)
        XCTAssertEqual(dock.secondary?.action, .useSoloDictation)
        XCTAssertTrue(dock.secondary?.isEnabled == true)
        XCTAssertEqual(dock.caption, Copy.Recorder.consentHint)
        XCTAssertEqual(dock.pinnedCaption, "Consent not granted.")
    }

    func testAStopThatDidNotFinishIsNamedOnce() {
        let dock = dock(.stopping, 1) { $0.patients[1].sections = [] }
        XCTAssertEqual(dock.caption, "The recording for RM 7 has not finished stopping.")
        XCTAssertEqual(dock.pinnedCaption, "RM 7 is stopping.")
    }

    // MARK: Overview

    func testRegisteredPatientWithoutAudioIsEmpty() {
        let overview = OverviewPresentation(registered())
        XCTAssertTrue(overview.isEmpty)
        XCTAssertNil(overview.note)
        XCTAssertTrue(overview.tiles.isEmpty)
        XCTAssertTrue(overview.encounters.isEmpty)
    }

    /// Path D: value must not depend on recording.
    func testChartDataShowsWithoutARecording() {
        var patient = registered()
        patient.objectiveItems = self.patient(.chartData, 1).objectiveItems
        let overview = OverviewPresentation(patient)
        XCTAssertTrue(overview.isEmpty)
        XCTAssertEqual(overview.tiles.map(\.value), ["4", "2", "1", "Not set"])

        var decided = registered()
        decided.dispositionKind = "lwbs"
        XCTAssertEqual(OverviewPresentation(decided).tiles.map(\.value), ["0", "0", "0", "LWBS"])
    }

    func testTilesStateFlagsAndTheMissingDisposition() {
        var patient = patient(.chartData, 1)
        let tiles = OverviewPresentation(patient).tiles
        XCTAssertEqual(tiles.map(\.label), ["Results", "Medications", "Diagnoses", "Disposition"])
        XCTAssertEqual(tiles[0].detail, "1 critical · 1 abnormal")
        XCTAssertTrue(tiles[0].needsAttention)
        XCTAssertNil(tiles[1].detail)
        XCTAssertEqual(tiles[3].detail, "The MDM is weaker without it")
        XCTAssertTrue(tiles[3].valueIsGap)

        // No flag is not the same as a normal result, so nothing claims it.
        patient.objectiveItems = patient.objectiveItems.filter { $0.flag == nil || $0.flag == "normal" }
        XCTAssertNil(OverviewPresentation(patient).tiles[0].detail)

        patient.phase = .signed
        let locked = OverviewPresentation(patient).tiles[3]
        XCTAssertEqual(locked.value, "Not set")
        XCTAssertFalse(locked.needsAttention)
        for (kind, word) in [("discharge", "Discharge"), ("admit", "Admit"), ("transfer", "Transfer"), ("ama", "AMA")] {
            patient.dispositionKind = kind
            XCTAssertEqual(OverviewPresentation(patient).tiles[3].value, word)
        }
    }

    func testNoteSoFarNamesItsSources() {
        var patient = patient(.chartData, 1)
        XCTAssertEqual(OverviewPresentation(patient).note?.source, "HPI · version 4 · from encounters 1–3")

        func source(_ ids: [String]) -> String? {
            patient.encounters = [encounter(1), encounter(2), encounter(3)]
            patient.sections = [NoteSectionDto(
                section: "hpi", content: "Synthetic", version: 2, generatedAtMs: 0, sourceEncounterIds: ids
            )]
            return OverviewPresentation(patient).note?.source
        }
        XCTAssertEqual(source(["e2"]), "HPI · version 2 · from encounter 2")
        XCTAssertEqual(source(["e3", "e1"]), "HPI · version 2 · from encounters 1 and 3")
        XCTAssertEqual(source([]), "HPI · version 2")
        XCTAssertEqual(source(["e1", "elsewhere"]), "HPI · version 2 · from 2 encounters", "never a partial list")
    }

    func testMissingHPIIsStatedOnceThereIsAnEncounter() {
        let waiting = OverviewPresentation(patient(.processing, 1))
        XCTAssertFalse(waiting.isEmpty)
        XCTAssertEqual(waiting.note, .init(text: nil, source: nil))
        var blank = patient(.chartData, 1)
        blank.sections = [NoteSectionDto(
            section: "hpi", content: " \n", version: 1, generatedAtMs: 0, sourceEncounterIds: []
        )]
        XCTAssertEqual(OverviewPresentation(blank).note, .init(text: nil, source: nil))
    }

    func testEncountersAreNewestFirstAndOnlyStoppedOnesHaveADuration() {
        var patient = registered()
        patient.encounters = [encounter(1, seconds: 450), encounter(2, seconds: nil, solo: true)]
        let encounters = OverviewPresentation(patient).encounters
        XCTAssertEqual(encounters.map(\.number), [2, 1])
        XCTAssertEqual(encounters.map(\.duration), [nil, "7m 30s"])
        XCTAssertEqual(encounters.map(\.solo), [true, false])
    }

    // MARK: Encounter rows (5.4.5)

    private func audio(
        _ code: String, open: Bool = false, transcript: Bool = false, merged: Bool = false
    ) -> EncounterDto {
        EncounterDto(
            id: "e1", number: 1, solo: false, startedAtMs: 1_000_000, stoppedAtMs: open ? nil : 1_060_000,
            audioStatus: code, transcriptReady: transcript, summarized: merged
        )
    }

    private func status(_ encounter: EncounterDto, recorder: RecorderStatus = .paused) -> EncounterStatusToken? {
        var patient = registered()
        patient.recorder = recorder
        return OverviewPresentation.status(of: encounter, in: patient)
    }

    /// Every code `note_view` emits (crates/er-device/src/core.rs), with the flags beside it.
    func testEveryAudioCodeHasOneStatus() {
        XCTAssertEqual(status(audio("recorded")), .waitingToUpload)
        XCTAssertEqual(status(audio("uploaded")), .awaitingTranscript)
        XCTAssertEqual(status(audio("transcribed")), .awaitingTranscript, "every chunk back, not assembled")
        XCTAssertEqual(status(audio("transcribed", transcript: true)), .awaitingMerge)
        XCTAssertEqual(status(audio("transcribed", transcript: true, merged: true)), .merged)
        XCTAssertEqual(status(audio("failed")), .gap)
        XCTAssertEqual(status(audio("failed", transcript: true, merged: true)), .gap, "a gap outranks merged")
        XCTAssertEqual(status(audio("missing")), .noAudio)
        XCTAssertEqual(status(audio("unfinished")), .interrupted)
        XCTAssertEqual(status(audio("unknown")), .otherDevice)
        XCTAssertEqual(status(audio("unknown", transcript: true, merged: true)), .merged)
        XCTAssertNil(status(audio("a_code_from_a_newer_core")), "nothing is guessed")
        XCTAssertEqual(status(audio("a_code_from_a_newer_core", merged: true)), .merged)
    }

    /// Principle 4: a recorder that is not recording never looks like it is.
    func testOnlyARunningRecorderDrawsTheOpenEncounterAsRecording() {
        for code in ["recording", "recorded", "uploaded"] {
            XCTAssertEqual(status(audio(code, open: true), recorder: .recording), .recording)
            XCTAssertEqual(status(audio(code, open: true), recorder: .pendingStop), .stopping)
            XCTAssertEqual(status(audio(code, open: true), recorder: .interrupted), .interrupted)
            XCTAssertEqual(status(audio(code, open: true), recorder: .paused), .interrupted)
        }
        // Recorded on another phone: this phone's recorder says nothing about it.
        XCTAssertEqual(status(audio("unknown", open: true), recorder: .interrupted), .otherDevice)

        let interrupted = OverviewPresentation(patient(.interrupted, 0)).encounters[0]
        XCTAssertEqual(interrupted.status, .interrupted)
        XCTAssertEqual(OverviewPresentation(patient(.stopping, 0)).encounters[0].status, .stopping)
        XCTAssertEqual(OverviewPresentation(patient(.fivePatients, 0)).encounters[0].status, .recording)
    }

    func testTheSummaryLineNamesWhereTheEncounterWasUsedOrWhatIsMissing() {
        let rows = OverviewPresentation(patient(.chartData, 1)).encounters
        XCTAssertEqual(rows.map(\.summary), Array(repeating: "Used in HPI", count: 3))

        var gap = patient(.chartData, 1)
        gap.encounters[0] = EncounterDto(
            id: gap.encounters[0].id, number: 1, solo: false, startedAtMs: 0, stoppedAtMs: 60_000,
            audioStatus: "failed", transcriptReady: true, summarized: true
        )
        XCTAssertEqual(OverviewPresentation(gap).encounters.last?.summary, "Part of the audio is missing.")

        // Waiting on the pipeline: nothing used it yet, and there is nothing else to say.
        XCTAssertNil(OverviewPresentation(patient(.processing, 1)).encounters[0].summary)
    }

    /// The board row and the encounter row say the same words for the same audio.
    func testTheBoardAndTheEncounterRowAgree() {
        let snapshot = FixtureDeviceService(scenario: .processing).snapshot
        let rows = RosterRow.rows(snapshot)
        for index in 0..<3 {
            let encounter = OverviewPresentation(snapshot.patients[index]).encounters[0]
            XCTAssertEqual(rows[index].status, encounter.status?.title, snapshot.patients[index].displayLabel)
        }
        let live = FixtureDeviceService(scenario: .interrupted).snapshot
        XCTAssertEqual(RosterRow.rows(live)[0].status, OverviewPresentation(live.patients[0]).encounters[0].status?.title)
    }

    // MARK: Changes since this draft (5.4.6)

    func testStaleDraftLeadsWithWhatArrivedAfterIt() throws {
        let rm12 = patient(.staleDraft, 2)
        let overview = OverviewPresentation(rm12)
        let changes = try XCTUnwrap(overview.changes)
        XCTAssertEqual(changes.title, "4 changes since this draft")
        let mdm = try XCTUnwrap(rm12.sections.first { $0.section == "mdm" })
        let time = Date(timeIntervalSince1970: Double(mdm.generatedAtMs) / 1000).formatted(date: .omitted, time: .shortened)
        XCTAssertEqual(
            changes.message,
            "MDM version 2 was generated at \(time) from encounter 1."
        )
        XCTAssertEqual(changes.items.map(\.id), rm12.changesSinceDraft.map(\.id), "the service's order")
        guard case .data(.dataReviewed, _, nil) = changes.items[0].row,
              case .data(.lab, "Synthetic troponin I: 0.08 ng/mL", .abnormal) = changes.items[1].row,
              case .encounter(let reevaluation) = changes.items[2].row,
              case .data(.medication, _, nil) = changes.items[3].row else {
            return XCTFail("rows: \(changes.items.map(\.row))")
        }
        XCTAssertEqual(reevaluation.number, 2)
        XCTAssertEqual(reevaluation.status, .merged)
        XCTAssertEqual(reevaluation.summary, "Used in HPI")

        // The change names the encounter; its state is the note's, so the feed cannot lag it.
        var later = rm12
        let index = try XCTUnwrap(later.encounters.firstIndex { $0.number == 2 })
        let e = later.encounters[index]
        later.encounters[index] = EncounterDto(
            id: e.id, number: e.number, solo: e.solo, startedAtMs: e.startedAtMs, stoppedAtMs: e.stoppedAtMs,
            audioStatus: e.audioStatus, transcriptReady: true, summarized: false
        )
        guard case .encounter(let read) = try XCTUnwrap(OverviewPresentation(later).changes).items[2].row else {
            return XCTFail("the re-evaluation row")
        }
        XCTAssertEqual(read.status, .awaitingMerge)

        // The re-evaluation is listed once, and everything left came before the draft.
        XCTAssertEqual(overview.encountersTitle, "Before the draft")
        XCTAssertEqual(overview.encounters.map(\.number), [1])
        // The tabs count the new entries like any other.
        XCTAssertEqual(WorkspaceTab.items(rm12)[1].count, 3)
    }

    /// Membership is the core's. A lab drawn before the draft and resulted after it is still
    /// new, and an entry the core did not list is not, whatever its time says.
    func testTheFeedIsWhatTheServiceListedNeverWhatTheTimesSuggest() throws {
        var rm12 = patient(.staleDraft, 2)
        let mdm = try XCTUnwrap(rm12.sections.first { $0.section == "mdm" })
        let troponin = try XCTUnwrap(rm12.objectiveItems.first { $0.summary.contains("troponin") })
        XCTAssertLessThan(try XCTUnwrap(troponin.clinicalAtMs), mdm.generatedAtMs, "drawn before the draft")
        XCTAssertTrue(OverviewPresentation(rm12).changes?.items.contains { $0.id == troponin.id } == true)

        let late = ObjectiveDto(
            flag: "critical", value: nil, unit: nil, id: "late", category: .imaging, summary: "Synthetic CT",
            source: "manual", clinicalAtMs: mdm.generatedAtMs + 3_600_000
        )
        rm12.objectiveItems.append(late)
        XCTAssertFalse(OverviewPresentation(rm12).changes?.items.contains { $0.id == "late" } == true)

        rm12.changesSinceDraft = [DraftChange(id: "late", item: .objective(late), arrivedAt: .distantPast)]
        let changes = try XCTUnwrap(OverviewPresentation(rm12).changes)
        XCTAssertEqual(changes.title, "1 change since this draft")
        guard case .data(.imaging, _, .critical) = changes.items[0].row else { return XCTFail("\(changes.items)") }

        // An encounter the note does not hold is neither drawn nor counted.
        rm12.changesSinceDraft.append(DraftChange(id: "ghost", item: .encounter(id: "ghost"), arrivedAt: .distantPast))
        XCTAssertEqual(OverviewPresentation(rm12).changes?.items.map(\.id), ["late"])
        XCTAssertEqual(OverviewPresentation(rm12).changes?.title, "1 change since this draft")
    }

    func testAStaleDraftWithNoListSaysSoWithoutACount() throws {
        let fixture = FixtureDeviceService(scenario: .fivePatients)
        let id = fixture.snapshot.patients[2].id
        try fixture.preview(.staleMdm, for: id)
        let overview = OverviewPresentation(fixture.snapshot.patients[2])
        let changes = try XCTUnwrap(overview.changes)
        XCTAssertEqual(changes.title, "New information since this draft")
        XCTAssertTrue(changes.items.isEmpty)
        XCTAssertEqual(overview.encountersTitle, "Encounters", "nothing says which came first")

        // No MDM to name: the banner keeps its title and says nothing it can't back.
        var noDraft = fixture.snapshot.patients[2]
        noDraft.sections.removeAll { $0.section == "mdm" }
        XCTAssertNil(OverviewPresentation(noDraft).changes?.message)
    }

    func testAFreshDraftShowsNoChanges() {
        var rm12 = patient(.staleDraft, 2)
        rm12.mdmIsStale = false
        let overview = OverviewPresentation(rm12)
        XCTAssertNil(overview.changes)
        XCTAssertEqual(overview.encountersTitle, "Encounters")
        XCTAssertEqual(overview.encounters.map(\.number), [2, 1])
        XCTAssertNil(OverviewPresentation(patient(.fivePatients, 2)).changes)
    }

    /// The fixture has to behave like the core here, or every preview of a pause is wrong.
    func testFixtureRecordingOpensAndClosesAnEncounter() async throws {
        let model = WorkspaceModel(service: FixtureDeviceService(scenario: .fivePatients, referenceDate: .now))
        let target = model.snapshot.patients[1].id
        await model.startRecording(for: target)
        XCTAssertNotNil(model.snapshot.patients[0].encounters.last?.stoppedAtMs, "the switch closed RM 7's")
        XCTAssertEqual(OverviewPresentation(model.snapshot.patients[1]).encounters.map(\.duration).first, .some(nil))
        XCTAssertEqual(model.snapshot.patients[1].encounters.count, 2)
        await model.pauseRecording(for: target)
        XCTAssertNotNil(model.snapshot.patients[1].encounters.last?.stoppedAtMs)
    }

    // MARK: Chart data

    func testSigningLocksChartEntryWithoutHidingResultsOrContext() {
        var visit = patient(.chartData, 1)
        visit.context = patient(.signed, 2).context
        visit.phase = .pendingSignOff
        XCTAssertNil(visit.chartLockReason)
        let entries = ChartDataPresentation(visit).groups.flatMap(\.rows)
        visit.phase = .signed
        XCTAssertEqual(visit.chartLockReason, Copy.Chart.locked)
        XCTAssertEqual(ChartDataPresentation(visit).groups.flatMap(\.rows), entries)
        XCTAssertEqual(patient(.fivePatients, 4).chartLockReason, Copy.Chart.locked)
    }

    private func objective(
        _ summary: String, value: Double? = nil, unit: String? = nil, flag: String? = nil,
        category: ChartCategory = .lab, source: String = "manual", at: Int64? = nil
    ) -> ObjectiveDto {
        ObjectiveDto(flag: flag, value: value, unit: unit, id: summary, category: category,
                     summary: summary, source: source, clinicalAtMs: at)
    }

    func testAMeasuredResultDrawsItsNameAndItsFigureOnce() throws {
        let row = ChartDataPresentation.row(
            objective("Synthetic potassium: 3.1 mmol/L abnormal", value: 3.1, unit: "mmol/L", flag: "abnormal"), now: .now
        )
        XCTAssertEqual(row.text, "Synthetic potassium")
        XCTAssertEqual(row.value, "3.1")
        XCTAssertEqual(row.unit, "mmol/L")
        XCTAssertEqual(row.flag, .abnormal)

        // The figure is the core's own text, never a reformatted Double.
        let tiny = try XCTUnwrap(ChartDataPresentation.reading(
            objective("Synthetic troponin: 0.0000001 ng/mL", value: 0.0000001, unit: "ng/mL")
        ))
        XCTAssertEqual(tiny.value, "0.0000001")
        let whole = try XCTUnwrap(ChartDataPresentation.reading(objective("Synthetic sodium: 139 mmol/L", value: 139, unit: "mmol/L")))
        XCTAssertEqual(whole.value, "139")
    }

    func testASummaryOfAnyOtherShapeIsDrawnWhole() {
        for item in [
            // The flag word stays when no badge would carry it.
            objective("Synthetic potassium: 3.1 mmol/L abnormal", value: 3.1, unit: "mmol/L", flag: "normal"),
            objective("Synthetic potassium: 3.1 mmol/L hemolyzed", value: 3.1, unit: "mmol/L"),
            objective("Synthetic potassium: 3.2 mmol/L", value: 3.1, unit: "mmol/L"),
            objective("Synthetic potassium 3.1 mmol/L", value: 3.1, unit: "mmol/L"),
            objective("Synthetic potassium: 3.1 mEq/L", value: 3.1, unit: "mmol/L"),
            objective("Synthetic ankle X-ray: lateral malleolus fracture critical", flag: "critical", category: .imaging)
        ] {
            let row = ChartDataPresentation.row(item, now: .now)
            XCTAssertEqual(row.text, item.summary)
            XCTAssertNil(row.value, item.summary)
            XCTAssertNil(row.unit, item.summary)
        }
    }

    func testOnlyAManualSourceIsCalledEnteredByHand() {
        XCTAssertEqual(ChartDataPresentation.row(objective("Synthetic"), now: .now).badges, [.enteredByHand])
        for source in ["unspecified", "fhir_pull", "hl7_feed", ""] {
            XCTAssertEqual(ChartDataPresentation.row(objective("Synthetic", source: source), now: .now).badges, [], source)
        }
    }

    func testNoClinicalTimeDrawsNoTimeAndAnOldOneNamesItsDay() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertNil(ChartDataPresentation.row(objective("Synthetic", category: .diagnosis), now: now).time)
        let today = ChartDataPresentation.row(objective("Synthetic", at: 1_800_000_000_000 - 60_000), now: now)
        XCTAssertEqual(today.time, now.addingTimeInterval(-60).formatted(date: .omitted, time: .shortened))
        let old = Date(timeIntervalSince1970: 1_500_000_000)
        let context = ChartDataPresentation.row(
            ContextItem(category: .history, text: "Synthetic stent", source: "Synthetic outside record", observedAt: old),
            now: now
        )
        XCTAssertEqual(context.time, old.formatted(date: .abbreviated, time: .shortened))
    }

    func testContextKeepsItsSourceLineAndItsReviewAndStaleBadges() {
        let item = ContextItem(
            category: .treatment, text: "Synthetic splint", source: "Clinician supplied", observedAt: nil,
            needsReview: true, isStale: true
        )
        let row = ChartDataPresentation.row(item, now: .now)
        XCTAssertEqual(row.category, .treatment)
        XCTAssertEqual(row.text, "Synthetic splint")
        XCTAssertEqual(row.detail, "Clinician supplied")
        XCTAssertEqual(row.time, "Time unverified", "no clinical time never reads as current")
        XCTAssertEqual(row.badges, [.needsReview, .stale])
        XCTAssertEqual(ChartDataPresentation.row(
            ContextItem(category: .lab, text: "Synthetic", source: "Clinician supplied", observedAt: nil), now: .now
        ).badges, [])
        for category in ContextCategory.allCases {
            XCTAssertEqual(ChartDataPresentation.category(category).rawValue, category.rawValue)
        }
    }

    func testTheChartTabListsEveryEntryTheTabCounts() {
        var patient = patient(.chartData, 1)
        patient.context = [
            ContextItem(category: .treatment, text: "Synthetic splint", source: "Clinician supplied", observedAt: nil),
            ContextItem(category: .history, text: "Synthetic history", source: "Clinician supplied", observedAt: nil),
            ContextItem(category: .lab, text: "Synthetic prior lab", source: "Outside record", observedAt: nil, needsReview: true)
        ]
        let groups = ChartDataPresentation(patient).groups
        XCTAssertEqual(groups.map(\.title), [
            "Labs", "Imaging", "Vitals", "Medications", "Diagnoses", "History", "Treatments", "Data reviewed"
        ])
        XCTAssertEqual(groups.map { $0.rows.count }, [3, 1, 1, 2, 1, 1, 1, 1])
        let rows = groups.flatMap(\.rows)
        XCTAssertEqual(rows.count, WorkspaceTab.items(patient).first { $0.id == .chart }?.count)
        XCTAssertEqual(Set(rows.map(\.id)).count, rows.count)
        let labs = groups.first?.rows
        XCTAssertEqual(labs?.map(\.text), ["Synthetic potassium", "Synthetic sodium", "Synthetic prior lab"])
        XCTAssertEqual(labs?.first?.value, "3.1")
        XCTAssertEqual(labs?.map(\.flag), [.abnormal, nil, nil])
        XCTAssertEqual(labs?.last?.badges, [.needsReview])
    }

    func testEmptyAndPartialChartsOnlyShowCategoriesWithEntries() {
        var patient = registered()
        patient.dispositionKind = "admit"
        XCTAssertTrue(ChartDataPresentation(patient).groups.isEmpty)
        patient.dataReviewed = ["Synthetic record", "Synthetic record"]
        let reviewed = ChartDataPresentation(patient).groups
        XCTAssertEqual(reviewed.map(\.id), [.dataReviewed])
        XCTAssertEqual(reviewed.first?.rows.map(\.id), ["reviewed-0", "reviewed-1"])

        patient.objectiveItems = [objective("Synthetic result", flag: "unknown")]
        let groups = ChartDataPresentation(patient).groups
        XCTAssertEqual(groups.map(\.id), [.lab, .dataReviewed])
        XCTAssertNil(groups.first?.rows.first?.flag)
    }

    /// The split depends on the core's result line, so check it against the real core.
    func testTheRealCoresResultLineSplitsIntoNameAndFigure() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let service = RustDeviceService(databaseURL: directory.appendingPathComponent("device.sqlite"), accountScope: "synthetic-row")
        try await service.load()
        try await service.startShift()
        let id = try await service.createPatient(displayLabel: "RM 1", chiefComplaint: "Synthetic")
        try await service.recordObjective(.lab(name: "Synthetic potassium", value: 5.8, unit: "mmol/L", abnormal: true), for: id)
        try await service.recordObjective(.lab(name: "Synthetic sodium", value: 139, unit: "mmol/L", abnormal: false), for: id)
        let items = try XCTUnwrap(service.snapshot.patients.first { $0.id == id }).objectiveItems
        let rows = items.map { ChartDataPresentation.row($0, now: .now) }
        XCTAssertEqual(rows.map(\.text), ["Synthetic potassium", "Synthetic sodium"], items.map(\.summary).description)
        XCTAssertEqual(rows.map(\.value), ["5.8", "139"])
        XCTAssertEqual(rows.map(\.flag), [.abnormal, nil])
        XCTAssertEqual(rows.map(\.badges), [[.enteredByHand], [.enteredByHand]])
        try await service.close()
    }
}
#endif
