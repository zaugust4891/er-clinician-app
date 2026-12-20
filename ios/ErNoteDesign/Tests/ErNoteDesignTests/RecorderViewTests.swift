import Foundation
import SwiftUI
import XCTest
@testable import ErNoteDesign

/// The recorder hero and strip. Red only while the microphone is on, and a clock only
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

    #if os(iOS)
    /// Measure a steady input at fixed text sizes. The live meter updates ten times per
    /// second, so an audit that compares successive frames can miss the size change.
    @MainActor
    func testInputLevelGrowsWithTheRecorderAtLargestTextSize() {
        let now = Date.now
        func height(_ size: DynamicTypeSize, input: (@Sendable () -> Double?)?) -> CGFloat {
            let view = RecorderView(
                label: "RM 1", complaint: "Ankle pain", mode: .soloDictation, encounter: 1,
                status: .recording(since: now.addingTimeInterval(-15)), now: now, inputLevel: input
            )
            return UIHostingController(rootView: view.dynamicTypeSize(size))
                .sizeThatFits(in: CGSize(width: 343, height: 1600)).height
        }
        let standard = height(.large, input: nil)
        let largest = height(.accessibility5, input: nil)
        XCTAssertGreaterThan(largest, standard)
        let meter = height(.large, input: { 0.5 }) - standard
        XCTAssertGreaterThan(meter, 0)
        XCTAssertGreaterThan(height(.accessibility5, input: { 0.5 }) - largest, meter)
    }

    @MainActor
    func testStripPreservesTheTapTargetAndWrapsAtLargeSizes() {
        let now = Date.now
        let strip = RecorderView(
            label: "RM 7", complaint: "", mode: .ambient, encounter: 1,
            status: .recording(since: now.addingTimeInterval(-252)), size: .strip, now: now
        )
        func height(_ size: DynamicTypeSize) -> CGFloat {
            UIHostingController(rootView: strip.dynamicTypeSize(size))
                .sizeThatFits(in: CGSize(width: 390, height: 800)).height
        }
        let standard = height(.large)
        XCTAssertGreaterThanOrEqual(standard, Metrics.Control.minimum)
        XCTAssertLessThanOrEqual(standard, Metrics.Row.minimum)
        XCTAssertGreaterThan(height(.accessibility5), standard)
    }
    #endif
}
