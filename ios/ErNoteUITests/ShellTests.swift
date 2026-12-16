import XCTest

final class ShellTests: XCTestCase {
    @MainActor
    private func audit(_ app: XCUIApplication) throws {
        // XCTest sets a deadline per call. Give the font-size sweep its own
        // window on slower Simulators and retain every other audit as well.
        try app.performAccessibilityAudit(for: .dynamicType)
        try app.performAccessibilityAudit(for: .all.subtracting(.dynamicType))
    }

    @MainActor
    func testFivePatientsAndReadWithoutSwitching() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-ErNoteFixture", "fivePatients"]
        app.launch()
        let rows = app.buttons.matching(identifier: "patientRow")
        XCTAssertTrue(rows.element(boundBy: 4).waitForExistence(timeout: 10))
        XCTAssertEqual(rows.count, 5)
        let active = rows.element(boundBy: 0).label
        XCTAssertTrue(active.contains("RM 7, Active, Chest pressure, Encountering, Recording"))
        XCTAssertTrue(active.contains("1 encounter"))
        XCTAssertFalse(rows.element(boundBy: 1).label.contains("Active"))
        XCTAssertTrue(app.staticTexts["Synthetic preview"].exists)
        try audit(app)
        rows.element(boundBy: 1).tap()
        XCTAssertTrue(app.navigationBars["RM 4"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Recording RM 7"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testProcessingBoardIsReadableAndNavigable() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-ErNoteFixture", "processing"]
        app.launch()
        let rows = app.buttons.matching(identifier: "patientRow")
        XCTAssertTrue(rows.element(boundBy: 4).waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["5 patients · 3 processing"].exists)
        XCTAssertTrue(rows.element(boundBy: 0).label.contains("Upload done, Transcript waiting"))
        XCTAssertTrue(rows.element(boundBy: 1).label.contains("Upload waiting, Transcript waiting"))
        XCTAssertTrue(rows.element(boundBy: 2).label.contains("Transcript done, Merge waiting"))
        XCTAssertTrue(app.buttons["Add patient"].isEnabled)
        try audit(app)
        rows.element(boundBy: 0).tap()
        XCTAssertTrue(app.navigationBars["RM 7"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.descendants(matching: .any)["liveRecording"].exists)
    }

    @MainActor
    func testIsolatedCore() {
        let app = XCUIApplication()
        app.launchArguments = ["-ErNoteTestCore"]
        app.launch()
        let start = app.buttons["Start shift"]
        XCTAssertTrue(start.waitForExistence(timeout: 10))
        start.tap()
        XCTAssertTrue(app.buttons["Add patient"].waitForExistence(timeout: 5))
        app.terminate()
        app.launch()
        XCTAssertTrue(start.waitForExistence(timeout: 10))
    }

    @MainActor
    func testGalleryAccessibility() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-ErNoteDesignGallery", "index"]
        app.launch()
        XCTAssertTrue(app.navigationBars["Components"].waitForExistence(timeout: 10))
        try audit(app)
    }
}
