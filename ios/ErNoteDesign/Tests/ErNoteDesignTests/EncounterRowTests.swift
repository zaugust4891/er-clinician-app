import XCTest
@testable import ErNoteDesign

final class EncounterRowTests: XCTestCase {
    func testStatusesNeverShareAWordOrASymbol() {
        let all = EncounterStatusToken.allCases
        XCTAssertEqual(Set(all.map(\.title)).count, all.count)
        XCTAssertEqual(Set(all.map(\.symbol)).count, all.count)
    }

    /// Red means a recording is running now, and nothing else.
    func testOnlyRecordingIsLive() {
        XCTAssertEqual(EncounterStatusToken.allCases.filter { $0.tone == .live }, [.recording])
        XCTAssertFalse(DataFlagToken.allCases.contains { $0.tone == .live })
    }

    /// Both flags are cautions, so the critical one must outweigh the abnormal one some other way.
    func testACriticalFlagIsHeavierThanAnAbnormalOne() {
        XCTAssertEqual(DataFlagToken.critical.style, .solid)
        XCTAssertEqual(DataFlagToken.abnormal.style, .soft)
        XCTAssertNotEqual(DataFlagToken.critical.symbol, DataFlagToken.abnormal.symbol)
    }

    func testProblemsNeedAttentionAndProgressDoesNot() {
        let attention = EncounterStatusToken.allCases.filter(\.needsAttention)
        XCTAssertEqual(Set(attention), [.stopping, .interrupted, .gap, .noAudio, .unassigned])
    }

    @MainActor
    func testSpokenLabelsNameEveryFactOnce() {
        XCTAssertEqual(
            EncounterRow(number: 3, solo: true, status: .merged, summary: "Used in HPI").spokenLabel,
            "Encounter 3, Solo dictation, Merged, Used in HPI"
        )
        XCTAssertEqual(EncounterRow(number: 1, solo: false, status: nil).spokenLabel, "Encounter 1, Ambient")
        XCTAssertEqual(
            DataRow(category: .lab, text: "Synthetic troponin I: 0.08 ng/mL", flag: .abnormal).spokenLabel,
            "Lab, Abnormal, Synthetic troponin I: 0.08 ng/mL"
        )
        XCTAssertEqual(DataRow(category: .dataReviewed, text: "Synthetic consult").spokenLabel, "Data reviewed, Synthetic consult")
    }

    /// 5.6.1: the value column, the in-row time and the badges are each spoken once, in order.
    @MainActor
    func testADataRowSpeaksItsValueTimeAndBadges() {
        XCTAssertEqual(
            DataRow(category: .lab, text: "Synthetic potassium", value: "3.1", unit: "mmol/L", time: "16:11",
                    flag: .abnormal, badges: [.enteredByHand, .needsReview, .enteredByHand]).spokenLabel,
            "Lab, Abnormal, Synthetic potassium, 3.1 mmol/L, 16:11, Needs review, Entered by hand"
        )
        XCTAssertEqual(
            DataRow(category: .history, text: "Synthetic stent", detail: "Clinician pasted", badges: [.stale]).spokenLabel,
            "History, Synthetic stent, Clinician pasted, Stale"
        )
        // A unit means nothing without its figure.
        XCTAssertEqual(DataRow(category: .vital, text: "Synthetic", unit: "bpm").spokenLabel, "Vital sign, Synthetic")
    }

    func testBadgesHaveTheirOwnWordAndSymbolAndOnlyTheSourceIsQuiet() {
        let all = DataBadgeToken.allCases
        XCTAssertEqual(Set(all.map(\.title)).count, all.count)
        XCTAssertEqual(Set(all.map(\.symbol)).count, all.count)
        XCTAssertTrue(Set(all.map(\.symbol)).isDisjoint(with: DataCategoryToken.allCases.map(\.symbol)))
        XCTAssertFalse(all.contains { $0.tone == .live })
        XCTAssertEqual(all.filter { $0.tone == .caution }, [.corrected, .needsReview, .stale])
        XCTAssertEqual(DataBadgeToken.enteredByHand.tone, .neutral)
    }

    func testEveryCategoryHasItsOwnWordAndSymbol() {
        let all = DataCategoryToken.allCases
        XCTAssertEqual(Set(all.map(\.title)).count, all.count)
        XCTAssertEqual(Set(all.map(\.symbol)).count, all.count)
    }

    func testTheUsedInLineJoinsSectionNames() {
        XCTAssertNil(Copy.Encounter.usedIn([]))
        XCTAssertEqual(Copy.Encounter.usedIn(["HPI"]), "Used in HPI")
        XCTAssertEqual(Copy.Encounter.usedIn(["HPI", "Physical exam"]), "Used in HPI and Physical exam")
    }

    func testChangesTitleCountsOnlyWhenTheListIsKnown() {
        XCTAssertEqual(Copy.Overview.changesTitle(nil), "New information since this draft")
        XCTAssertEqual(Copy.Overview.changesTitle(0), "New information since this draft")
        XCTAssertEqual(Copy.Overview.changesTitle(1), "1 change since this draft")
        XCTAssertEqual(Copy.Overview.changesTitle(3), "3 changes since this draft")
        XCTAssertEqual(
            Copy.Overview.changesDraft(version: 7, time: "00:58", sources: "from encounters 1–3"),
            "MDM version 7 was generated at 00:58 from encounters 1–3."
        )
        XCTAssertEqual(Copy.Overview.changesDraft(version: 7, time: "00:58", sources: nil),
                       "MDM version 7 was generated at 00:58.")
    }
}
