import XCTest
@testable import ErNoteDesign

final class PatientRowTests: XCTestCase {
    func testElapsedTimeUsesCompletedMinutes() {
        XCTAssertEqual(PatientRow.duration(59), "<1m")
        XCTAssertEqual(PatientRow.duration(60), "1m")
        XCTAssertEqual(PatientRow.duration(3600), "1h")
        XCTAssertEqual(PatientRow.duration(5219), "1h 26m")
        XCTAssertEqual(PatientRow.duration(93_600), "26h")
    }
}
