import XCTest

final class ShellTests: XCTestCase {
    @MainActor
    private func captureBoard(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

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
    func testBoardFiltersPreserveRecordingAndChartNavigation() {
        let app = XCUIApplication()
        app.launchArguments = ["-ErNoteFixture", "fivePatients"]
        app.launch()
        let rows = app.buttons.matching(identifier: "patientRow")
        let all = app.buttons["All, 5"]
        let review = app.buttons["Needs review, 2"]
        let signed = app.buttons["Signed, 1"]
        XCTAssertTrue(all.waitForExistence(timeout: 10))
        XCTAssertTrue(all.isSelected)
        review.tap()
        XCTAssertTrue(review.isSelected)
        XCTAssertEqual(rows.count, 2)
        XCTAssertTrue(rows.element(boundBy: 0).label.hasPrefix("RM 12,"))
        XCTAssertTrue(rows.element(boundBy: 1).label.hasPrefix("RM 3,"))
        XCTAssertTrue(app.staticTexts["Recording RM 7"].exists)
        captureBoard("Needs review")
        rows.element(boundBy: 0).tap()
        XCTAssertTrue(app.navigationBars["RM 12"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(review.waitForExistence(timeout: 5))
        XCTAssertTrue(review.isSelected)
        signed.tap()
        XCTAssertTrue(signed.isSelected)
        XCTAssertEqual(rows.count, 1)
        XCTAssertTrue(rows.firstMatch.label.hasPrefix("Hall 2,"))
        XCTAssertTrue(app.staticTexts["Recording RM 7"].exists)
        captureBoard("Signed")
        all.tap()
        XCTAssertEqual(rows.count, 5)
        XCTAssertTrue(rows.firstMatch.label.contains("RM 7, Active"))
    }

    @MainActor
    func testEmptyFilterCanReturnToRoster() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-ErNoteFixture", "emptyShift"]
        app.launch()
        let addPatient = app.buttons["Add patient"]
        XCTAssertTrue(addPatient.waitForExistence(timeout: 10))
        addPatient.tap()
        let complaint = app.textFields["Chief complaint"]
        XCTAssertTrue(complaint.waitForExistence(timeout: 5))
        complaint.tap()
        complaint.typeText("Synthetic")
        // The underlying board can still expose its dock while the sheet is open.
        let buttons = app.buttons.matching(identifier: "Add patient").allElementsBoundByIndex
        try XCTUnwrap(buttons.last(where: \.isHittable)).tap()
        let signed = app.buttons["Signed, 0"]
        XCTAssertTrue(signed.waitForExistence(timeout: 5))
        signed.tap()
        XCTAssertFalse(app.buttons["patientRow"].exists)
        let empty = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'No signed notes'"))
        XCTAssertTrue(empty.firstMatch.exists)
        captureBoard("No signed notes")
        app.buttons["All, 1"].tap()
        XCTAssertTrue(app.buttons["patientRow"].exists)
    }

    @MainActor
    func testProcessingBoardIsReadableAndNavigable() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-ErNoteFixture", "processing"]
        app.launch()
        let rows = app.buttons.matching(identifier: "patientRow")
        XCTAssertTrue(rows.element(boundBy: 4).waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["5 patients · 3 processing"].exists)
        XCTAssertEqual(app.descendants(matching: .any)["syncStatus"].label, "Sync: Pending")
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
    private func element(_ app: XCUIApplication, containing text: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    @MainActor
    func testOfflineBannerSitsUnderTheRecordingStrip() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-ErNoteFixture", "offlineQueue"]
        app.launch()
        let banner = element(app, containing: "Server unreachable")
        XCTAssertTrue(banner.waitForExistence(timeout: 10))
        XCTAssertTrue(banner.label.hasPrefix("Caution."))
        XCTAssertTrue(banner.label.contains("11 changes queued"))
        XCTAssertTrue(banner.label.contains("Last sync"))
        XCTAssertFalse(banner.label.lowercased().contains("lost"))
        let live = app.staticTexts["Recording RM 7"]
        XCTAssertTrue(live.exists)
        XCTAssertLessThan(live.frame.minY, banner.frame.minY, "the recorded patient stays on top")
        XCTAssertTrue(app.descendants(matching: .any)["syncStatus"].label == "Sync: Offline")
        // Synthetic previews have no sync to retry.
        XCTAssertFalse(app.buttons["Try again"].exists)
        captureBoard("Sync offline")
        try audit(app)
        // The banner belongs to the board, not to a patient's chart.
        app.buttons.matching(identifier: "patientRow").element(boundBy: 1).tap()
        XCTAssertTrue(app.navigationBars["RM 4"].waitForExistence(timeout: 5))
        XCTAssertFalse(element(app, containing: "Server unreachable").exists)
    }

    @MainActor
    func testEverySyncBannerState() {
        let cases = [
            ("networkBlocked", "Network blocking the server", "Sync: Network blocked"),
            ("signInNeeded", "Sign in to resume syncing", "Sync: Sign-in needed"),
            ("syncConflict", "1 change needs review", "Sync: Sync conflict"),
        ]
        for (scenario, title, pill) in cases {
            let app = XCUIApplication()
            app.launchArguments = ["-ErNoteFixture", scenario]
            app.launch()
            let banner = element(app, containing: title)
            XCTAssertTrue(banner.waitForExistence(timeout: 10), scenario)
            XCTAssertTrue(app.staticTexts["Recording RM 7"].exists, scenario)
            XCTAssertEqual(app.descendants(matching: .any)["syncStatus"].label, pill)
            XCTAssertFalse(app.buttons["Try again"].exists, scenario)
            captureBoard("Sync \(scenario)")
            app.terminate()
        }
        let app = XCUIApplication()
        app.launchArguments = ["-ErNoteFixture", "fivePatients"]
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["syncStatus"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.descendants(matching: .any)["syncStatus"].label, "Sync: Up to date")
        XCTAssertFalse(element(app, containing: "Caution.").exists)
    }

    @MainActor
    func testPinnedBannersAtTheLargestTextSize() {
        let app = XCUIApplication()
        app.launchArguments = [
            "-ErNoteFixture", "offlineQueue",
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
        ]
        app.launch()
        let banner = element(app, containing: "Server unreachable")
        XCTAssertTrue(banner.waitForExistence(timeout: 10))
        // The short pinned title still speaks the full notice and queue count.
        XCTAssertTrue(banner.label.contains("11 changes queued"))
        XCTAssertTrue(app.staticTexts["Recording RM 7"].exists)
        let dock = app.buttons["Add patient"]
        XCTAssertTrue(dock.isHittable)
        XCTAssertLessThan(banner.frame.maxY, dock.frame.minY, "both pinned banners clear the dock")
        captureBoard("Sync offline, accessibility 5")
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
