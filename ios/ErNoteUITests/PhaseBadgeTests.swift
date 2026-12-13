import XCTest

final class PhaseBadgeTests: XCTestCase {
    @MainActor
    func testBothVariantsExposeEachPhaseByName() {
        let app = XCUIApplication()
        app.launchArguments = ["-ErNoteDesignGallery", "badges"]
        app.launch()
        let expected = ["Registered", "Encountering", "Idle", "Finalizing", "Pending sign-off", "Signed"]
        for variant in ["full", "compact"] {
            let badges = app.descendants(matching: .any).matching(identifier: "phase.\(variant)")
            XCTAssertTrue(badges.firstMatch.waitForExistence(timeout: 10))
            XCTAssertEqual(badges.allElementsBoundByIndex.map(\.label), expected, variant)
        }
    }
}
