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

final class PatientBannerTests: XCTestCase {
    @MainActor
    func testSpokenLabelNamesEveryFactOnce() {
        func spoken(_ consent: ConsentToken, _ elapsed: TimeInterval?) -> String {
            PatientBanner(room: "RM 4", complaint: "left ankle injury", phase: .idle,
                          consent: consent, elapsed: elapsed).spokenLabel
        }
        XCTAssertEqual(spoken(.declined, 4920),
                       "RM 4, left ankle injury, Idle, Consent declined, 1 hour, 22 minutes elapsed")
        XCTAssertEqual(spoken(.unknown, nil), "RM 4, left ankle injury, Idle, Consent unknown")
    }

    func testConsentStatesNeverShareAWordOrASymbol() {
        XCTAssertEqual(Set(ConsentToken.allCases.map(\.title)).count, 4)
        XCTAssertEqual(Set(ConsentToken.allCases.map(\.symbol)).count, 4)
        XCTAssertFalse(ConsentToken.allCases.contains { $0.tone == .live }, "red means recording")
    }
}
