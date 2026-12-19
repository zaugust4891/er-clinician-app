import Foundation
import XCTest
@testable import ErNoteDesign

/// Task 5.5.1–5.5.2: which answers each consent state offers, the warning on an answer that
/// pauses a recording, and the words for when consent was recorded.
final class ConsentControlTests: XCTestCase {
    func testEachStateOffersAYesOrANoUntilGrantedThenAWithdrawal() {
        XCTAssertEqual(ConsentToken.unknown.answers, [.granted, .declined])
        XCTAssertEqual(ConsentToken.declined.answers, [.granted, .declined])
        XCTAssertEqual(ConsentToken.granted.answers, [.granted, .revoked])
        XCTAssertEqual(ConsentToken.revoked.answers, [.granted, .revoked])
        for state in ConsentToken.allCases {
            XCTAssertFalse(state.answers.contains(.unknown), "\(state): unknown is never chosen")
            // The row just tapped stays on screen, checked.
            if state != .unknown { XCTAssertTrue(state.answers.contains(state), "\(state)") }
        }
    }

    #if os(iOS)
    func testAnAnswerThatPausesTheRecordingSaysSo() {
        let pauses = Copy.Consent.pauses("RM 7")
        XCTAssertEqual(pauses, "Pauses the RM 7 recording.")
        let revoke = ConsentControl.detail(.revoked, current: .granted, pausing: "RM 7")
        XCTAssertEqual(revoke, "Consent was given, then withdrawn. Pauses the RM 7 recording.")
        // Solo dictation pauses too: the core checks the answer, not the mode.
        XCTAssertTrue(ConsentControl.detail(.declined, current: .unknown, pausing: "RM 7")?.hasSuffix(pauses) == true)
        // Granted never pauses, and the current answer records nothing new.
        XCTAssertFalse(ConsentControl.detail(.granted, current: .revoked, pausing: "RM 7")?.contains(pauses) == true)
        XCTAssertFalse(ConsentControl.detail(.declined, current: .declined, pausing: "RM 7")?.contains(pauses) == true)
        // Nothing of this patient's is recording.
        XCTAssertEqual(ConsentControl.detail(.revoked, current: .granted, pausing: nil), "Consent was given, then withdrawn.")
    }
    #endif

    func testRecordedTimeIsAbsoluteWithTheDateOnEarlierDays() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        let now = Date(timeIntervalSince1970: 1_790_000_252)
        XCTAssertEqual(Copy.Consent.recorded(nil, now: now, calendar: calendar), "Not recorded for this visit")
        let today = Copy.Consent.recorded(now.addingTimeInterval(-60), now: now, calendar: calendar)
        XCTAssertTrue(today.hasPrefix("Recorded "))
        XCTAssertEqual(today, "Recorded " + now.addingTimeInterval(-60).formatted(date: .omitted, time: .shortened))
        let earlier = now.addingTimeInterval(-3 * 86_400)
        XCTAssertEqual(
            Copy.Consent.recorded(earlier, now: now, calendar: calendar),
            "Recorded " + earlier.formatted(date: .abbreviated, time: .shortened)
        )
    }

    func testEveryStateSaysWhatItAllows() {
        XCTAssertEqual(Copy.Consent.meaning(.granted), "Applies to this visit only.")
        XCTAssertEqual(Copy.Consent.meaning(.unknown), "Ambient recording stays off until everyone present agrees.")
        XCTAssertEqual(Copy.Consent.meaning(.declined), "Ambient recording is off for this visit.")
        XCTAssertEqual(Copy.Consent.meaning(.revoked), Copy.Consent.meaning(.declined))
        for answer in [ConsentToken.granted, .declined, .revoked] {
            XCTAssertNotNil(Copy.Consent.answerDetail(answer), "\(answer)")
            XCTAssertNotEqual(Copy.Consent.answer(answer), answer.title, "the answer is a word, the state a phrase")
        }
    }

    func testModesHaveOneWordAndOneSymbolEach() {
        XCTAssertEqual(CaptureModeToken.ambient.title, "Ambient")
        XCTAssertEqual(CaptureModeToken.soloDictation.title, "Solo dictation")
        XCTAssertNotEqual(CaptureModeToken.ambient.symbol, CaptureModeToken.soloDictation.symbol)
        XCTAssertEqual(Copy.Mode.soloMeaning, "Solo dictation is clinician-only narration.")
        XCTAssertTrue(Copy.Mode.lockedRecording("RM 7").contains("RM 7"))
    }
}
