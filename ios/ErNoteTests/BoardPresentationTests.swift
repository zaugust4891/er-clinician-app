#if DEBUG
import XCTest
import SwiftUI
import ErNoteKit
import ErNoteDesign
@testable import ErNote

@MainActor
final class BoardPresentationTests: XCTestCase {
    private func board(_ snapshot: DeviceSnapshot, filter: BoardPresentation.Filter = .all) -> BoardPresentation {
        BoardPresentation(snapshot, availability: .syntheticPreview, capabilities: DeviceCapabilities(), filter: filter)
    }

    func testStartShiftAndEmptyShiftHaveDifferentActions() {
        let closed = board(DeviceSnapshot())
        guard case .empty("No open shift", _) = closed.content else { return XCTFail("Expected closed board") }
        XCTAssertEqual(closed.primary.title, "Start shift")
        XCTAssertTrue(closed.filters.isEmpty)
        XCTAssertFalse(closed.canEndShift)
        let open = board(FixtureDeviceService(scenario: .emptyShift).snapshot)
        guard case .empty("No patients yet", _) = open.content else { return XCTFail("Expected empty roster") }
        XCTAssertEqual(open.primary.title, "Add patient")
        XCTAssertTrue(open.filters.isEmpty)
        XCTAssertTrue(open.canEndShift)
    }

    func testNewPatientAndNewShiftReturnToAll() async {
        let model = WorkspaceModel(service: FixtureDeviceService(scenario: .fivePatients))
        model.boardFilter = .signed
        model.refresh()
        XCTAssertEqual(model.boardFilter, .signed)
        await model.createPatient(displayLabel: "RM 9", chiefComplaint: "Synthetic")
        XCTAssertEqual(model.boardFilter, .all)
        guard case let .roster(_, rows) = model.board.content else { return XCTFail("Missing roster") }
        XCTAssertEqual(rows.last?.label, "RM 9")

        model.boardFilter = .signed
        await model.endShift()
        await model.startShift()
        XCTAssertEqual(model.boardFilter, .all)
    }

    func testFiltersKeepShiftCountsOrderAndFallbackLabels() {
        var snapshot = FixtureDeviceService(scenario: .fivePatients).snapshot
        var draft = PatientView(id: UUID(), displayLabel: "", chiefComplaint: "Synthetic", mdmIsStale: true)
        draft.phase = .finalizing
        snapshot.patients[2] = draft
        let review = board(snapshot, filter: .needsReview)
        XCTAssertEqual(review.filters.map(\.title), ["All", "Needs review", "Signed"])
        XCTAssertEqual(review.filters.compactMap(\.count), [5, 2, 1])
        guard case let .roster(heading, rows) = review.content else { return XCTFail("Missing roster") }
        XCTAssertEqual(heading, "5 patients")
        XCTAssertEqual(rows.map(\.label), ["Patient 3", "RM 3"])
        XCTAssertEqual(rows.map(\.phase), [.finalizing, .pendingSignOff])
        XCTAssertEqual(rows.first?.status, "New results")

        snapshot.patients[2].phase = .signed
        let signed = board(snapshot, filter: .signed)
        XCTAssertEqual(signed.filters.compactMap(\.count), [5, 1, 2])
        XCTAssertTrue(signed.canEndShift)
        guard case let .roster(_, locked) = signed.content else { return XCTFail("Missing roster") }
        XCTAssertEqual(locked.map(\.label), ["Patient 3", "Hall 2"])
        XCTAssertFalse(signed.canClearSelection)
    }

    func testZeroMatchesKeepFiltersAndProcessingTotal() {
        var snapshot = FixtureDeviceService(scenario: .processing).snapshot
        snapshot.patients.removeLast(2)
        for filter in [BoardPresentation.Filter.needsReview, .signed] {
            let filtered = board(snapshot, filter: filter)
            guard case let .roster(heading, rows) = filtered.content else { return XCTFail("Missing filters") }
            XCTAssertTrue(rows.isEmpty)
            XCTAssertEqual(filtered.filters.compactMap(\.count), [3, 0, 0])
            XCTAssertEqual(heading, "3 patients · 3 processing")
            XCTAssertEqual(filtered.primary, .addPatient)
        }
        XCTAssertEqual(BoardPresentation.Filter.allCases.map(\.emptyTitle),
                       ["No patients yet", "No notes need review", "No signed notes"])
    }

    func testRosterKeepsCoreOrderAndDoesNotOfferClearWhileRecording() {
        var snapshot = FixtureDeviceService(scenario: .fivePatients).snapshot
        snapshot.patients.reverse()
        let presentation = board(snapshot)
        guard case let .roster(heading, rows) = presentation.content else { return XCTFail("Missing roster") }
        XCTAssertEqual(heading, "5 patients")
        XCTAssertEqual(rows.map(\.id), snapshot.patients.map(\.id))
        XCTAssertTrue(rows.allSatisfy { $0.pipeline == nil })
        XCTAssertFalse(presentation.canClearSelection)
        XCTAssertEqual(presentation.primary.title, "Add patient")
        snapshot.patients.removeLast(4)
        if case let .roster(title, _) = board(snapshot).content { XCTAssertEqual(title, "1 patient") }
    }

    func testProcessingDistinguishesUploadTranscriptAndMerge() {
        var snapshot = FixtureDeviceService(scenario: .processing).snapshot
        snapshot.audio = AudioPresentation(awaitingUpload: 100)
        guard case let .roster(heading, rows) = board(snapshot).content else { return XCTFail("Missing roster") }
        XCTAssertEqual(heading, "5 patients · 3 processing")
        XCTAssertEqual(rows.map(\.id), snapshot.patients.map(\.id))
        XCTAssertEqual(rows.map(\.status), ["Awaiting transcript", "Waiting to upload", "Awaiting merge",
                                           "Ready to sign", "Note locked"])
        XCTAssertEqual(rows[0].pipeline?.stages.map(\.state), [.done, .done, .waiting])
        XCTAssertEqual(rows[1].pipeline?.stages.map(\.state), [.done, .waiting, .waiting])
        XCTAssertEqual(rows[2].pipeline?.stages.last, PipelineStage("Merge", .waiting))
        XCTAssertNil(rows[3].pipeline)
        XCTAssertNil(rows[4].pipeline)
        let mdm = FixtureDeviceService(scenario: .mdmRunning).snapshot
        XCTAssertEqual(RosterRow.rows(mdm)[1].pipeline?.stages[1], PipelineStage("MDM", .active))
        // 5.7.2: a request still on the phone is not running.
        var waiting = mdm
        waiting.patients[1].mdmJob = MdmJob(.waitingForConnection, requestedAt: .now)
        let row = RosterRow.rows(waiting)[1].pipeline
        XCTAssertEqual(row?.stages.map(\.state), [.blocked, .waiting, .waiting])
        XCTAssertEqual(row?.status.0, "MDM waiting for connection")
    }

    func testProcessingRowGrowsAtAccessibilitySizes() throws {
        let snapshot = FixtureDeviceService(scenario: .processing).snapshot
        let row = try XCTUnwrap(RosterRow.rows(snapshot).first)
        let pipeline = try XCTUnwrap(row.pipeline)
        let content = PatientRow(
            room: row.label, complaint: row.complaint, phase: row.phase, active: row.active,
            encounters: row.encounterCount, elapsed: 300, status: row.status, symbol: row.symbol,
            tone: row.tone, pipeline: pipeline.stages
        )
        // A compact phone with the standard board gutters.
        let width = 375 - 2 * Metrics.gutter
        func render(_ size: DynamicTypeSize) throws -> CGFloat {
            let renderer = ImageRenderer(content: content.environment(\.dynamicTypeSize, size))
            renderer.proposedSize = ProposedViewSize(width: width, height: nil)
            let image = try XCTUnwrap(renderer.uiImage)
            XCTAssertEqual(image.size.width, width, accuracy: 1)
            let attachment = XCTAttachment(image: image)
            attachment.name = "Processing row \(size)"
            attachment.lifetime = .keepAlways
            add(attachment)
            return image.size.height
        }
        let standard = try render(.large)
        XCTAssertGreaterThan(try render(.accessibility5), standard)
    }

    private func encounter(_ number: UInt32, _ status: String, stopped: Bool = true) -> EncounterDto {
        EncounterDto(id: UUID().uuidString, number: number, solo: false, startedAtMs: 1000,
                     stoppedAtMs: stopped ? 2000 : nil, audioStatus: status, transcriptReady: false, summarized: false)
    }

    func testFailureTakesPriorityAndPatientsAreCountedOnce() {
        var snapshot = FixtureDeviceService(scenario: .fivePatients).snapshot
        snapshot.patients[1].encounters = [encounter(2, "recorded"), encounter(1, "uploaded")]
        let pending = RosterRow.rows(snapshot)[1]
        XCTAssertEqual(pending.pipeline?.detail, "Encounter 1 · 1 more pending")
        XCTAssertEqual(pending.status, "Awaiting transcript")
        snapshot.patients[1].encounters.append(encounter(3, "missing"))
        let issue = RosterRow.rows(snapshot)[1]
        XCTAssertEqual(issue.pipeline?.detail, "Encounter 3 · 2 more pending")
        XCTAssertEqual(issue.status, "Check audio")
        XCTAssertEqual(issue.pipeline?.stages.map(\.state), [.failed, .blocked, .blocked])
        XCTAssertEqual(CloseoutCounts(snapshot).processing, 1)
        snapshot.patients[1].encounters = [encounter(1, "failed")]
        XCTAssertEqual(CloseoutCounts(snapshot).processing, 0)
    }

    func testPartialChunksDoNotImplyStoppedRecordingOrReadyTranscript() {
        var snapshot = FixtureDeviceService(scenario: .fivePatients).snapshot
        snapshot.patients[0].encounters = [encounter(1, "uploaded", stopped: false)]
        XCTAssertNil(RosterRow.rows(snapshot)[0].pipeline)
        XCTAssertEqual(CloseoutCounts(snapshot).processing, 0)
        snapshot.patients[1].encounters = [encounter(1, "transcribed")]
        XCTAssertEqual(RosterRow.rows(snapshot)[1].status, "Awaiting transcript")
        snapshot.patients[1].encounters = [encounter(1, "unknown")]
        XCTAssertNil(RosterRow.rows(snapshot)[1].pipeline)
    }
}
#endif
