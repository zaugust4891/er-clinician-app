import Foundation
import XCTest
@testable import ErNoteDesign

/// Task 5.5.4: the record screen's hero. Red only while the microphone is on, and a clock only
/// from a segment start.
final class RecorderViewTests: XCTestCase {
    private func hero(_ status: RecorderView.Status) -> RecorderView {
        RecorderView(label: "RM 7", complaint: "Chest pressure", mode: .ambient, encounter: 3, status: status)
    }

    func testTheClockIsMinutesAndSecondsThenHours() {
        XCTAssertEqual(RecorderView.clock(0), "00:00")
        XCTAssertEqual(RecorderView.clock(252), "04:12")
        XCTAssertEqual(RecorderView.clock(3_725), "1:02:05")
        XCTAssertEqual(RecorderView.clock(-5), "00:00", "a start in the future is not a negative clock")
    }

    func testOnlyARunningRecorderIsRed() {
        XCTAssertEqual(hero(.recording(since: .now)).tone, .live)
        XCTAssertEqual(hero(.recording(since: nil)).tone, .live)
        XCTAssertEqual(hero(.stopping).tone, .caution)
        XCTAssertEqual(hero(.interrupted).tone, .caution)
        XCTAssertEqual(hero(.stopped(title: "Paused", reason: nil)).tone, .neutral)
    }

    func testEveryStatusHasAWord() {
        XCTAssertEqual(hero(.recording(since: nil)).title, Copy.encounterStatusTitle(.recording))
        XCTAssertEqual(hero(.stopping).title, Copy.encounterStatusTitle(.stopping))
        XCTAssertEqual(hero(.interrupted).title, Copy.encounterStatusTitle(.interrupted))
        XCTAssertEqual(hero(.stopped(title: "Paused", reason: "Stopped when you switched patients")).title, "Paused")
    }
}
