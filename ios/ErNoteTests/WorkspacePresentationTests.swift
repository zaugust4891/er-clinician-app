#if DEBUG
import XCTest
import ErNoteDesign
import ErNoteKit
@testable import ErNote

/// Tasks 5.4.3 and 5.4.4: the tab counts, what the dock shows, and the Overview.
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

    // MARK: Dock

    /// The gate: every fixture opens to the right primary action.
    func testPrimaryActionForEveryFixturePatient() {
        let expected: [WorkspaceActions.Action] = [.pause, .generateMDM, .reviewDraft, .sign, .copyNote]
        for scenario in Scenario.allCases where scenario != .emptyShift {
            var actions = expected
            switch scenario {
            case .closeoutComplete: actions = Array(repeating: .copyNote, count: 5)
            case .interrupted: actions[0] = .recover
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
                                    [.generateMDM, .sign, .copyNote, .share, .runPrompt].contains(item.action),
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
        XCTAssertEqual(
            idle.caption,
            "MDM generation isn't available in this build. Switch and record stops the RM 7 recording."
        )
        XCTAssertEqual(idle.pinnedCaption, "Not in this build.")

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
}
#endif
