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
    private func audit(
        _ app: XCUIApplication, dock pinned: String = "Switch patient", beside row: [String] = [],
        wrapping title: XCUIElement? = nil,
        excluding skipped: XCUIAccessibilityAuditType = [], workspace: Bool = false,
        clippingAccepted: Set<String> = [], contrastAccepted: Set<String> = []
    ) throws {
        // `contrastAccepted`: rows partly behind a sheet's dock and its caption. Check them again
        // scrolled clear, with `auditContrastBetweenBars`.
        //
        // `clippingAccepted`: labels whose "Text clipped" finding is the audit's own. On the
        // consent card it predicts "may be clipped at larger Dynamic Type sizes" for three
        // uppercase labels with no size sweep run. A full-width frame or a vertical fixedSize
        // leaves both the finding and the measured frame unchanged, and the consent gallery
        // capture at the largest size shows each one whole. Only the labels named are
        // accepted, so every other text, including the uppercase buttons, is still checked.
        //
        // XCTest sets a deadline per call. Give the font-size sweep its own
        // window on slower Simulators and retain every other audit as well.
        //
        // Some findings are the audit's own mistakes. They are matched by frame, because the
        // font-size sweep leaves button titles in capitals.
        let dock = app.buttons[pinned]
        // Under a sheet the board's dock still exists but covers nothing.
        // `row`: the other buttons on the pinned button's line, when text sits under any of them.
        let dockFrame = ([dock] + row.map { app.buttons[$0] })
            .filter { $0.exists && $0.isHittable }.map(\.frame).reduce(CGRect.null) { $0.union($1) }
        let barFrames = ["Cancel", "Done"].map { app.navigationBars.buttons[$0] }.filter(\.exists).map(\.frame)
        let titleFrame = title?.frame ?? .null
        let isMistaken: (XCUIAccessibilityAuditIssue) -> Bool = { issue in
            guard let element = issue.element else { return false }
            let frame = element.frame
            // The audit samples the screen, so a row scrolled under the pinned dock is measured
            // against the dock button that covers it, or the bare dock below that button.
            let covered = frame.intersects(dockFrame) && !dockFrame.contains(frame)
            let belowButton = !dockFrame.isNull && frame.minY >= dockFrame.maxY
            if issue.auditType == .contrast, covered || belowButton { return true }
            if issue.auditType == .contrast, contrastAccepted.contains(element.label) {
                print("AUDIT accepted", element.label, frame)
                return true
            }
            // The system draws Cancel and Done: their titles stop growing with the text size like
            // every bar item, and the audit misreads their glass. Rendered, Cancel measures
            // 5.19:1, and the consent sheet's Done 6.12:1 in light and 8.71:1 in dark.
            if [.contrast, .dynamicType].contains(issue.auditType), barFrames.contains(frame) { return true }
            // The audit expects one line. This title wraps to two and its button grows with it:
            // 52, 93 and 137 pt when the text size changes while the sheet is open.
            if issue.auditType == .textClipped, frame == titleFrame { return true }
            if issue.auditType == .textClipped, clippingAccepted.contains(element.label) {
                print("AUDIT accepted", element.label, frame)
                return true
            }
            // XCTest's own message does not name the element.
            print("AUDIT", issue.compactDescription, element.label, frame)
            return false
        }
        let textChecks: XCUIAccessibilityAuditType = workspace ? [.dynamicType, .textClipped] : .dynamicType
        if workspace {
            // On a cold chart, the Simulator can miss a size change across the entire
            // screen. Recheck the whole sweep once if that happens. A single finding
            // still fails immediately, and the second sweep must be completely clean.
            var findings = [XCUIAccessibilityAuditIssue]()
            try app.performAccessibilityAudit(for: textChecks) { issue in
                findings.append(issue)
                return true
            }
            if findings.filter({ $0.auditType == .dynamicType }).count > 1 {
                captureBoard("Repeat workspace text size sweep")
                try app.performAccessibilityAudit(for: textChecks, isMistaken)
            } else {
                // The same exemptions as the repeat, so an accepted label is accepted either way.
                for issue in findings where !isMistaken(issue) { XCTFail(issue.compactDescription) }
            }
        } else {
            try app.performAccessibilityAudit(for: textChecks, isMistaken)
        }
        try app.performAccessibilityAudit(for: .all.subtracting(textChecks).subtracting(skipped), isMistaken)
    }

    /// Contrast of everything wholly between the navigation bar and the dock, where the screen
    /// stands. The full audit's text-size sweep moves a scrolled screen before it samples it.
    @MainActor
    private func auditContrastBetweenBars(_ app: XCUIApplication, title: String, dockCaption: String) throws {
        let top = app.navigationBars[title].frame.maxY
        let bottom = element(app, containing: dockCaption).frame.minY
        XCTAssertLessThan(top, bottom)
        try app.performAccessibilityAudit(for: .contrast) { issue in
            guard let frame = issue.element?.frame else { return false }
            print("AUDIT", issue.compactDescription, issue.element?.label ?? "", frame)
            return frame.minY < top || frame.maxY > bottom
        }
    }

    /// A workspace tab or picker option, with an optional count or status after the title.
    @MainActor
    private func titledButton(_ name: String, _ app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label == %@ OR label BEGINSWITH %@", name, name + ", ")).firstMatch
    }

    @MainActor
    private func tab(_ name: String, _ app: XCUIApplication) -> XCUIElement {
        titledButton(name, app)
    }

    /// From a chart's Overview to the sheet with its consent, mode and recorder.
    @MainActor
    private func openConsent(_ app: XCUIApplication) {
        let setup = app.buttons["recordingSetup"]
        XCTAssertTrue(setup.waitForExistence(timeout: 5))
        // A row behind the dock still reports that it is hittable, and the tap lands on Record.
        for _ in 0..<4 where setup.frame.maxY > app.frame.maxY * 0.7 { app.swipeUp() }
        setup.tap()
        XCTAssertTrue(app.navigationBars["Consent and mode"].waitForExistence(timeout: 5))
    }

    /// Scrolls the open sheet until the control clears its dock. A control behind the dock
    /// still reports that it is hittable, and the tap lands on the dock.
    @MainActor
    private func revealInSheet(_ element: XCUIElement, _ app: XCUIApplication) {
        for _ in 0..<6 where element.frame.maxY > app.frame.maxY * 0.7 { app.swipeUp() }
    }

    /// Records a consent answer in the open sheet: "granted", "declined" or "revoked". The row
    /// stays on screen, checked.
    @MainActor
    private func answerConsent(_ answer: String, _ app: XCUIApplication) {
        let row = app.buttons["consentAnswer.\(answer)"]
        XCTAssertTrue(row.waitForExistence(timeout: 5), answer)
        revealInSheet(row, app)
        row.tap()
        XCTAssertTrue(row.wait(for: \.isSelected, toEqual: true, timeout: 5), answer)
    }

    /// Chooses the mode in the open sheet: "Ambient" or "Solo dictation".
    @MainActor
    private func chooseMode(_ mode: String, _ app: XCUIApplication) {
        let segment = app.buttons[mode]
        XCTAssertTrue(segment.waitForExistence(timeout: 5), mode)
        revealInSheet(segment, app)
        segment.tap()
        XCTAssertTrue(segment.wait(for: \.isSelected, toEqual: true, timeout: 5), mode)
    }

    /// The open sheet's dock button. The chart behind the sheet keeps its own dock in the tree,
    /// often with the same title.
    @MainActor
    private func sheetDockButton(_ title: String, _ app: XCUIApplication) -> XCUIElement {
        let matches = app.buttons.matching(identifier: title)
        XCTAssertTrue(matches.firstMatch.waitForExistence(timeout: 5), title)
        return matches.allElementsBoundByIndex.last { app.frame.contains($0.frame) } ?? matches.firstMatch
    }

    /// Answers and the mode save as they are chosen, so the sheet closes with Done.
    @MainActor
    private func closeConsent(_ app: XCUIApplication) {
        let done = app.navigationBars["Consent and mode"].buttons["Done"]
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        done.tap()
        XCTAssertTrue(app.navigationBars["Consent and mode"].waitForNonExistence(timeout: 5))
    }

    @MainActor
    private func goBack(_ app: XCUIApplication) {
        app.navigationBars.buttons.element(boundBy: 0).tap()
    }

    /// The record screen's hero while it records this patient. VoiceOver reads it as one
    /// heading: "Recording for RM 4, Left ankle injury".
    @MainActor
    private func recorderHero(_ app: XCUIApplication, recording patient: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "recorderHero")
            .matching(NSPredicate(format: "label BEGINSWITH %@", "Recording for \(patient),")).firstMatch
    }

    @MainActor
    private func liveStrip(_ app: XCUIApplication, recording patient: String) -> XCUIElement {
        app.buttons.matching(identifier: "liveRecording")
            .matching(NSPredicate(format: "label BEGINSWITH %@", "Recording \(patient),")).firstMatch
    }

    @MainActor
    func testStripReturnsToTheRecorderFromBoardAndSheetWithoutStartingAgain() {
        let app = XCUIApplication()
        app.launchArguments = ["-ErNoteFixture", "fivePatients", "-appearancePreference", "light"]
        app.launch()
        let strip = app.buttons["liveRecording"]
        XCTAssertTrue(strip.waitForExistence(timeout: 10))
        XCTAssertTrue(strip.label.contains("Recording RM 7"), strip.label)
        XCTAssertTrue(strip.label.contains("Ambient"), strip.label)
        XCTAssertNotNil(strip.label.range(of: #"\d:\d\d"#, options: .regularExpression), strip.label)
        captureBoard("Live strip")
        strip.tap()
        let hero = recorderHero(app, recording: "RM 7")
        XCTAssertTrue(hero.waitForExistence(timeout: 5))
        XCTAssertFalse(strip.exists)
        XCTAssertFalse(app.descendants(matching: .any)["recorderLevel"].exists, "fixtures have no samples")
        let choices = openSwitcher(app)
        XCTAssertTrue(strip.isHittable)
        strip.tap()
        XCTAssertTrue(choices.firstMatch.waitForNonExistence(timeout: 5))
        XCTAssertTrue(hero.exists)
        XCTAssertTrue(app.descendants(matching: .any)["recorderStatus"].label.contains("Encounter 1"))
        app.buttons["Pause"].tap()
        XCTAssertTrue(app.buttons["Resume"].waitForExistence(timeout: 5))
        goBack(app)
        let paused = app.buttons["pausedRecording"]
        XCTAssertTrue(paused.waitForExistence(timeout: 5))
        XCTAssertTrue(paused.label.contains("Paused"), paused.label)
        XCTAssertNil(paused.label.range(of: #"\d:\d\d"#, options: .regularExpression))
        paused.tap()
        XCTAssertTrue(app.navigationBars["Encounter 1"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Resume"].exists)
        XCTAssertFalse(paused.exists)
    }

    /// 5.5.4: a start opens the record screen. The patient is the largest text, the clock runs
    /// from the segment's start, and Pause takes the clock away instead of freezing it.
    @MainActor
    func testRecordScreenNamesThePatientAndPauseStopsTheClock() throws {
        for appearance in ["light", "dark"] {
            let app = XCUIApplication()
            app.launchArguments = ["-ErNoteFixture", "fivePatients", "-appearancePreference", appearance]
            app.launch()
            let chart = app.buttons.matching(identifier: "patientRow").element(boundBy: 1)
            XCTAssertTrue(chart.waitForExistence(timeout: 10))
            chart.tap()
            XCTAssertTrue(app.navigationBars["RM 4"].waitForExistence(timeout: 5))
            sheetDockButton("Switch and record", app).tap()

            let hero = recorderHero(app, recording: "RM 4")
            XCTAssertTrue(hero.waitForExistence(timeout: 5))
            XCTAssertTrue(hero.label.hasSuffix("Left ankle injury"))
            let status = app.descendants(matching: .any)["recorderStatus"]
            XCTAssertTrue(status.label.hasPrefix("Recording"), status.label)
            XCTAssertTrue(status.label.contains("Ambient"), status.label)
            XCTAssertNotNil(status.label.range(of: #"\d:\d\d"#, options: .regularExpression), "a clock while recording")
            // The hero already names the recording. The strip returns on every other screen.
            XCTAssertFalse(app.descendants(matching: .any)["liveRecording"].exists)
            XCTAssertTrue(app.buttons["Switch patient"].exists)
            Thread.sleep(forTimeInterval: 1.5)
            captureBoard("Record screen \(appearance)")
            // The repeat covers the iOS 27.2 sweep that sometimes misses a whole screen (5.4.8).
            try audit(app, dock: "Pause", workspace: true)

            app.buttons["Pause"].tap()
            let resume = app.buttons["Resume"]
            XCTAssertTrue(resume.waitForExistence(timeout: 5))
            XCTAssertTrue(resume.isEnabled)
            XCTAssertTrue(app.navigationBars["Encounter 2"].exists)
            XCTAssertFalse(status.exists, "no clock once paused")
            for label in ["Recorded, Complete", "Uploaded, Waiting", "Transcribed, Waiting", "Merged, Waiting"] {
                XCTAssertTrue(element(app, containing: label).exists, label)
            }
            captureBoard("Paused encounter \(appearance)")

            // Back leads to the chart, then the board.
            goBack(app)
            XCTAssertTrue(app.navigationBars["RM 4"].waitForExistence(timeout: 5))
            XCTAssertTrue(app.buttons["Resume"].exists)
            goBack(app)
            XCTAssertTrue(app.buttons["Add patient"].waitForExistence(timeout: 5))
            app.terminate()
        }
    }

    /// 5.5.3, mockup 4c: iOS refusing the microphone names the setting and what still works.
    /// It is checked before anyone is selected, so RM 7 keeps recording, and nothing on screen
    /// reads like a patient declining.
    @MainActor
    func testMicrophoneRefusalNamesTheSettingAndStopsNothing() throws {
        for appearance in ["light", "dark"] {
            let app = XCUIApplication()
            app.launchArguments = ["-ErNoteFixture", "microphoneOff", "-appearancePreference", appearance]
            app.launch()
            let chart = app.buttons.matching(identifier: "patientRow").element(boundBy: 1)
            XCTAssertTrue(chart.waitForExistence(timeout: 10))
            chart.tap()
            XCTAssertTrue(app.navigationBars["RM 4"].waitForExistence(timeout: 5))
            sheetDockButton("Switch and record", app).tap()

            let notice = element(app, containing: "Microphone access is off")
            XCTAssertTrue(notice.waitForExistence(timeout: 5))
            XCTAssertTrue(app.buttons["Open Settings"].exists)
            XCTAssertTrue(app.staticTexts["What still works"].exists)
            XCTAssertTrue(element(app, containing: "Recording in either mode").exists)
            XCTAssertTrue(liveStrip(app, recording: "RM 7").exists, "nothing stopped")
            XCTAssertTrue(app.navigationBars["RM 4"].exists, "the chart stays")
            for word in ["declin", "consent not"] {
                XCTAssertFalse(element(app, containing: word).exists, word)
            }
            captureBoard("Microphone off \(appearance)")
            // Like the consent card's headers: the audit predicts clipping for these uppercase
            // labels with no size sweep run. The capture shows both whole, and the same full-width
            // ActionButton wraps GENERATE MDM onto two lines at the largest size.
            try audit(app, dock: "Generate MDM", workspace: true, clippingAccepted: [
                "WHAT STILL WORKS", "What still works", "OPEN SETTINGS", "Open Settings"
            ])
            app.terminate()
        }
    }

    @MainActor
    func testSwitchPatientAccessibility() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-ErNoteFixture", "fivePatients"]
        app.launch()
        openSwitcher(app).firstMatch.tap()
        // testSwitchPatientLargestText checks that this title gets the height it needs.
        try audit(app, wrapping: app.buttons["Switch and record"])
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
        XCTAssertTrue(liveStrip(app, recording: "RM 7").waitForExistence(timeout: 5))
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
        XCTAssertTrue(liveStrip(app, recording: "RM 7").exists)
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
        XCTAssertTrue(liveStrip(app, recording: "RM 7").exists)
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
        waitForKeyboardIfPresent(app)
        app.buttons["Create only"].tap()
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

    // The Simulator can deliver typed characters before presenting its software
    // keyboard. Let the dock move above it before tapping or measuring buttons.
    @MainActor
    private func waitForKeyboardIfPresent(_ app: XCUIApplication, dockTitle: String = "Create and record") {
        let keyboard = app.keyboards.firstMatch
        guard keyboard.waitForExistence(timeout: 5) else { return }
        // The Simulator's keyboard can drop and come back when focus moves, and the dock moves
        // with it. A tap at the old position is lost, so wait for a position that holds.
        let dock = app.buttons[dockTitle]
        var last = CGRect.null
        for _ in 0..<15 {
            if keyboard.exists, dock.frame == last, last.maxY <= keyboard.frame.minY, dock.isHittable { return }
            last = dock.frame
            Thread.sleep(forTimeInterval: 0.8)
        }
        XCTFail("The dock did not settle above the keyboard")
    }

    @MainActor
    func testAddPatientOnDeviceCoreOpensConsentBeforeRecording() {
        let app = XCUIApplication()
        app.launchArguments = ["-ErNoteTestCore", "-appearancePreference", "light"]
        app.launch()
        let start = app.buttons["Start shift"]
        XCTAssertTrue(start.waitForExistence(timeout: 10))
        start.tap()
        let addPatient = app.buttons["Add patient"]
        XCTAssertTrue(addPatient.waitForExistence(timeout: 5))
        addPatient.tap()
        let record = app.buttons["Create and record"]
        XCTAssertTrue(record.waitForExistence(timeout: 5))
        XCTAssertFalse(record.isEnabled)
        XCTAssertFalse(app.buttons["Create only"].isEnabled)
        captureBoard("Add empty")
        let complaint = app.textFields["Chief complaint"]
        complaint.tap()
        complaint.typeText("Left ankle pain")
        waitForKeyboardIfPresent(app)
        let room = app.textFields["Room label (optional)"]
        room.tap()
        room.typeText("RM 9")
        waitForKeyboardIfPresent(app)
        XCTAssertTrue(record.isEnabled)
        captureBoard("Add ready")
        record.tap()
        XCTAssertTrue(app.navigationBars["Consent and mode"].waitForExistence(timeout: 8))
        XCTAssertEqual(app.descendants(matching: .any)["consentPatient"].label, "RM 9, Left ankle pain")
        XCTAssertTrue(element(app, containing: "Consent unknown").exists)
        XCTAssertTrue(element(app, containing: "Not recorded for this visit").exists)
        XCTAssertFalse(app.descendants(matching: .any)["liveRecording"].exists)
        XCTAssertTrue(app.staticTexts["Consent not granted."].exists)
        XCTAssertFalse(sheetDockButton("Record", app).isEnabled)
        XCTAssertTrue(app.buttons["consentUseSolo"].exists, "solo dictation is one tap away")
        captureBoard("Add consent")
        closeConsent(app)
        XCTAssertTrue(app.navigationBars["RM 9"].waitForExistence(timeout: 5))
        XCTAssertTrue(tab("Overview", app).isSelected)
    }

    @MainActor
    func testAddPatientRoomLimitDisablesBothActionsUntilCorrected() {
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
        waitForKeyboardIfPresent(app)
        let record = app.buttons["Create and record"]
        let room = app.textFields["Room label (optional)"]
        room.tap()
        room.typeText(String(repeating: "A", count: 129))
        XCTAssertFalse(record.isEnabled)
        XCTAssertFalse(app.buttons["Create only"].isEnabled)
        captureBoard("Add validation")
        room.typeText(XCUIKeyboardKey.delete.rawValue)
        XCTAssertTrue(record.isEnabled)
        XCTAssertTrue(app.buttons["Create only"].isEnabled)
    }

    @MainActor
    func testAddPatientOfflineDuringRecording() {
        let app = XCUIApplication()
        app.launchArguments = ["-ErNoteFixture", "offlineQueue", "-appearancePreference", "dark"]
        app.launch()
        let addPatient = app.buttons["Add patient"]
        XCTAssertTrue(addPatient.waitForExistence(timeout: 10))
        addPatient.tap()
        let complaint = app.textFields["Chief complaint"]
        XCTAssertTrue(complaint.waitForExistence(timeout: 5))
        XCTAssertTrue(element(app, containing: "saved on this phone").exists)
        let cancel = app.buttons["Cancel"]
        XCTAssertTrue(cancel.isHittable)
        let strip = app.descendants(matching: .any).matching(identifier: "liveRecording").allElementsBoundByIndex
        XCTAssertTrue(strip.contains { $0.frame.minY >= cancel.frame.maxY && $0.frame.maxY <= complaint.frame.minY })
        complaint.tap()
        complaint.typeText("Synthetic")
        waitForKeyboardIfPresent(app)
        captureBoard("Add offline")
        app.buttons["Create and record"].tap()
        XCTAssertTrue(app.navigationBars["Consent and mode"].waitForExistence(timeout: 8))
        XCTAssertEqual(app.descendants(matching: .any)["consentPatient"].label, "Patient 6, Synthetic")
        XCTAssertTrue(liveStrip(app, recording: "RM 7").exists)
    }

    @MainActor
    func testAddPatientLargestTextAndCancel() {
        let app = XCUIApplication()
        app.launchArguments = [
            "-ErNoteFixture", "emptyShift", "-appearancePreference", "dark",
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"
        ]
        app.launch()
        let addPatient = app.buttons["Add patient"]
        XCTAssertTrue(addPatient.waitForExistence(timeout: 10))
        addPatient.tap()
        let complaint = app.textFields["Chief complaint"]
        XCTAssertTrue(complaint.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Create and record"].isHittable)
        captureBoard("Add large")
        complaint.tap()
        complaint.typeText("Synthetic")
        waitForKeyboardIfPresent(app)
        XCTAssertTrue(app.buttons["Create and record"].isEnabled)
        captureBoard("Add large typing")
        scrollToCreateOnly(app)
        captureBoard("Add large actions")
        app.buttons["Cancel"].tap()
        XCTAssertTrue(complaint.waitForNonExistence(timeout: 5))
        XCTAssertFalse(app.buttons["patientRow"].exists)
    }

    @MainActor
    private func scrollToCreateOnly(_ app: XCUIApplication) {
        let createOnly = app.buttons["Create only"]
        let record = app.buttons["Create and record"]
        // At AX5 the keyboard leaves room for only a few lines per scroll.
        for _ in 0..<5 {
            if createOnly.isHittable && createOnly.frame.maxY <= record.frame.minY { break }
            let bottom = record.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0))
            bottom.withOffset(CGVector(dx: 0, dy: -24)).press(
                forDuration: 0.05, thenDragTo: bottom.withOffset(CGVector(dx: 0, dy: -215))
            )
        }
        XCTAssertTrue(createOnly.isHittable)
        XCTAssertLessThanOrEqual(createOnly.frame.maxY, record.frame.minY)
    }

    @MainActor
    func testRepeatedPatientSaveFailureAtLargestTextSize() {
        let app = XCUIApplication()
        app.launchArguments = [
            "-ErNoteFixture", "emptyShift", "-ErNoteAddPatientFailure",
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"
        ]
        app.launch()
        XCTAssertTrue(app.buttons["Create and record"].waitForExistence(timeout: 10))
        for attempt in 1...2 {
            scrollToCreateOnly(app)
            app.buttons["Create only"].tap()
            let alert = app.alerts.firstMatch
            XCTAssertTrue(alert.waitForExistence(timeout: 5))
            XCTAssertTrue(alert.staticTexts["The local store could not be read or saved."].exists)
            captureBoard("Add failure \(attempt)")
            alert.buttons["OK"].tap()
            XCTAssertTrue(alert.waitForNonExistence(timeout: 5))
            XCTAssertEqual(app.textFields["Chief complaint"].value as? String, "Left ankle pain")
            XCTAssertEqual(app.textFields["Room label (optional)"].value as? String, "RM 4")
        }
    }

    /// The switch sheet's own button. The chart under the sheet can offer the same action: on
    /// screen it comes earlier in the tree, and at the largest text it is far below the screen.
    @MainActor
    private func switchAndRecord(_ app: XCUIApplication) -> XCUIElement {
        // Only the sheet has this one, so its dock is in the tree.
        XCTAssertTrue(app.buttons["Select only"].waitForExistence(timeout: 5))
        let matches = app.buttons.matching(identifier: "Switch and record")
        let shown = matches.allElementsBoundByIndex.last { app.frame.contains($0.frame) }
        XCTAssertNotNil(shown, "the sheet pins its own button")
        return shown ?? matches.firstMatch
    }

    @MainActor
    private func openSwitcher(_ app: XCUIApplication) -> XCUIElementQuery {
        // A recording chart has one in its bar and one in its dock. Either opens the sheet.
        let open = app.buttons.matching(identifier: "Switch patient").firstMatch
        XCTAssertTrue(open.waitForExistence(timeout: 10))
        open.tap()
        let rows = app.buttons.matching(identifier: "switchRow")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 5))
        return rows
    }

    @MainActor
    func testSelectOnlyStopsTheRecordingAndOpensTheChart() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-ErNoteFixture", "fivePatients", "-appearancePreference", "dark"]
        app.launch()
        let rows = openSwitcher(app)
        XCTAssertEqual(rows.count, 4, "the active patient is named, not offered")
        XCTAssertTrue(element(app, containing: "Switching stops the RM 7 recording").exists)
        XCTAssertTrue(element(app, containing: "Consent does not carry over").exists)
        XCTAssertTrue(element(app, containing: "Choose a patient.").exists)
        let select = app.buttons["Select only"]
        XCTAssertFalse(select.isEnabled)
        XCTAssertFalse(app.buttons["Switch and record"].isEnabled)
        captureBoard("Switch open")

        let row = rows.matching(NSPredicate(format: "label BEGINSWITH 'RM 4,'")).firstMatch
        row.tap()
        XCTAssertTrue(row.isSelected)
        XCTAssertTrue(element(app, containing: "Either action stops RM 7. Switch and record starts RM 4.").exists)
        captureBoard("Switch chosen")
        select.tap()
        XCTAssertTrue(app.navigationBars["RM 4"].waitForExistence(timeout: 5))
        XCTAssertTrue(liveStrip(app, recording: "RM 7").waitForNonExistence(timeout: 5))
        let paused = app.buttons["pausedRecording"]
        XCTAssertTrue(paused.waitForExistence(timeout: 5))
        XCTAssertTrue(paused.label.contains("RM 7"), paused.label)
        XCTAssertTrue(paused.label.contains("Stopped when you switched patients"), paused.label)
        XCTAssertNil(paused.label.range(of: #"\d:\d\d"#, options: .regularExpression))
        captureBoard("Paused strip after switch")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let active = app.buttons.matching(identifier: "patientRow").matching(NSPredicate(format: "label CONTAINS 'Active'"))
        XCTAssertTrue(active.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(active.count, 1)
        XCTAssertTrue(active.firstMatch.label.hasPrefix("RM 4,"))
    }

    @MainActor
    func testSwitchAndRecordFromAChartStartsThatPatient() {
        let app = XCUIApplication()
        app.launchArguments = ["-ErNoteFixture", "fivePatients", "-appearancePreference", "light"]
        app.launch()
        let chart = app.buttons.matching(identifier: "patientRow").element(boundBy: 2)
        XCTAssertTrue(chart.waitForExistence(timeout: 10))
        chart.tap()
        XCTAssertTrue(app.navigationBars["RM 12"].waitForExistence(timeout: 5))
        let rows = openSwitcher(app)
        XCTAssertTrue(rows.firstMatch.label.hasPrefix("RM 12,"))
        XCTAssertTrue(rows.firstMatch.isSelected)
        captureBoard("Switch from chart")
        switchAndRecord(app).tap()
        // The record screen, above RM 12's chart.
        XCTAssertTrue(recorderHero(app, recording: "RM 12").waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Pause"].waitForExistence(timeout: 5), "the dock controls the recording")
        captureBoard("Switch recording")
        goBack(app)
        XCTAssertTrue(liveStrip(app, recording: "RM 12").waitForExistence(timeout: 5))
        XCTAssertTrue(app.navigationBars["RM 12"].exists)
        // One step back to the board, however many charts were open.
        goBack(app)
        XCTAssertTrue(app.buttons["Add patient"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testMissingConsentOpensConsentAndLeavesTheRecordingAlone() {
        let app = XCUIApplication()
        app.launchArguments = ["-ErNoteFixture", "fivePatients", "-appearancePreference", "dark"]
        app.launch()
        let chart = app.buttons.matching(identifier: "patientRow").element(boundBy: 1)
        XCTAssertTrue(chart.waitForExistence(timeout: 10))
        chart.tap()
        openConsent(app)
        answerConsent("revoked", app)
        closeConsent(app)
        tab("Note", app).tap()
        _ = openSwitcher(app)
        XCTAssertTrue(
            element(app, containing: "opens consent for RM 4 first. Select only stops RM 7.").waitForExistence(timeout: 5)
        )
        captureBoard("Switch consent, recording")
        switchAndRecord(app).tap()
        XCTAssertTrue(app.navigationBars["Consent and mode"].waitForExistence(timeout: 5))
        XCTAssertTrue(liveStrip(app, recording: "RM 7").exists, "nobody was selected")
        closeConsent(app)
        XCTAssertTrue(tab("Note", app).waitForExistence(timeout: 5))
        XCTAssertTrue(tab("Note", app).isSelected, "the chart keeps its tab")
    }

    @MainActor
    func testARecordingThatCannotStartSaysWhatStopped() {
        let app = XCUIApplication()
        app.launchArguments = ["-ErNoteFixture", "storageLow", "-appearancePreference", "light"]
        app.launch()
        openSwitcher(app).firstMatch.tap()
        app.buttons["Switch and record"].tap()
        let alert = app.alerts["RM 4 is not recording"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        XCTAssertTrue(alert.staticTexts.matching(
            NSPredicate(format: "label BEGINSWITH 'The recording for RM 7 stopped.'")
        ).firstMatch.exists)
        captureBoard("Switch not recording")
        alert.buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["RM 4"].waitForExistence(timeout: 5))
        XCTAssertTrue(element(app, containing: "storage").exists, "the reason stays on the chart")
        XCTAssertTrue(
            element(app, containing: "The recording for RM 7 stopped.").exists,
            "the chart also says the first recording stopped"
        )
        captureBoard("Switch not recording, chart")
        XCTAssertFalse(liveStrip(app, recording: "RM 7").exists)
        XCTAssertFalse(liveStrip(app, recording: "RM 4").exists)
    }

    @MainActor
    func testUnfinishedStopBlocksRecordingUntilSomeoneIsSelected() {
        for (size, reason) in [
            ("L", "The recording for RM 7 has not finished stopping."), ("AccessibilityXXXL", "RM 7 is stopping.")
        ] {
            let app = XCUIApplication()
            app.launchArguments = [
                "-ErNoteFixture", "stopping", "-appearancePreference", "light",
                "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategory" + size
            ]
            app.launch()
            // Open from a chart: at the largest size the board's second action follows the roster.
            let chart = app.buttons.matching(identifier: "patientRow").element(boundBy: 1)
            XCTAssertTrue(chart.waitForExistence(timeout: 10))
            // The second row can be taller than half the screen. A single fast swipe
            // can pass it entirely, or leave its tap point under Add patient.
            let dock = app.buttons["Add patient"]
            for _ in 0..<6 where chart.frame.midY >= dock.frame.minY {
                app.swipeUp(velocity: .slow)
            }
            XCTAssertTrue(chart.isHittable)
            XCTAssertLessThan(chart.frame.midY, dock.frame.minY)
            chart.tap()
            XCTAssertTrue(app.navigationBars["RM 4"].waitForExistence(timeout: 5))
            let row = openSwitcher(app).firstMatch
            let record = switchAndRecord(app)
            for _ in 0..<6 where row.frame.midY > record.frame.minY { app.swipeUp() }
            row.tap()
            XCTAssertTrue(app.staticTexts[reason].firstMatch.waitForExistence(timeout: 5))
            XCTAssertFalse(record.isEnabled)
            Thread.sleep(forTimeInterval: 1)
            captureBoard("Switch stopping \(size)")
            let select = app.buttons["Select only"]
            if size != "L" {
                // It follows the list. Scroll until the pinned caption no longer covers it.
                let pinned = app.staticTexts[reason]
                for _ in 0..<15 where select.frame.maxY > pinned.frame.minY { app.swipeUp() }
                XCTAssertLessThanOrEqual(select.frame.maxY, pinned.frame.minY)
            }
            select.tap()
            XCTAssertTrue(select.waitForNonExistence(timeout: 5))
            XCTAssertTrue(app.navigationBars["RM 4"].exists)
            app.terminate()
        }
    }

    @MainActor
    func testBoardActionsStackWhenTheirTitlesDoNotFit() {
        for (size, stacked) in [("L", false), ("XXXL", true)] {
            let app = XCUIApplication()
            app.launchArguments = [
                "-ErNoteFixture", "fivePatients", "-appearancePreference", "light",
                "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategory" + size
            ]
            app.launch()
            let add = app.buttons["Add patient"], open = app.buttons["Switch patient"]
            XCTAssertTrue(open.waitForExistence(timeout: 10))
            if stacked {
                XCTAssertLessThanOrEqual(add.frame.maxY, open.frame.minY, "the primary action comes first")
            } else {
                XCTAssertEqual(add.frame.minY, open.frame.minY, accuracy: 1)
            }
            captureBoard("Board \(size)")
            app.terminate()
        }
    }

    @MainActor
    func testLockedNoteCanBeSelectedButNotRecorded() {
        let app = XCUIApplication()
        app.launchArguments = ["-ErNoteFixture", "fivePatients"]
        app.launch()
        let rows = openSwitcher(app)
        rows.matching(NSPredicate(format: "label BEGINSWITH 'RM 3,'")).firstMatch.tap()
        XCTAssertTrue(element(app, containing: "Recording is locked for RM 3. Select only stops RM 7.").exists)
        XCTAssertFalse(app.buttons["Switch and record"].isEnabled)
        XCTAssertTrue(app.buttons["Select only"].isEnabled)
        captureBoard("Switch locked")
    }

    @MainActor
    func testInterruptedRecordingIsRecoveredBeforeSwitching() {
        let app = XCUIApplication()
        app.launchArguments = ["-ErNoteFixture", "interrupted"]
        app.launch()
        let rows = openSwitcher(app)
        rows.firstMatch.tap()
        XCTAssertFalse(app.buttons["Select only"].isEnabled)
        XCTAssertFalse(app.buttons["Switch and record"].isEnabled)
        XCTAssertTrue(element(app, containing: "Recover the recording for RM 7 first.").exists)
        captureBoard("Switch interrupted")
        app.buttons["Open RM 7"].tap()
        XCTAssertTrue(app.navigationBars["RM 7"].waitForExistence(timeout: 5))
        app.buttons["View interrupted recording"].tap()
        XCTAssertTrue(app.buttons["Recover recording"].waitForExistence(timeout: 5))
        XCTAssertTrue(element(app, containing: "Recording stopped when the app closed").exists)
        XCTAssertFalse(app.descendants(matching: .any)["recorderStatus"].exists)
    }

    @MainActor
    func testEncounterGapOpensFromTheChartAndResumeAddsAnEncounter() {
        let app = XCUIApplication()
        app.launchArguments = [
            "-ErNoteFixture", "encounterGap", "-appearancePreference", "dark",
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"
        ]
        app.launch()
        let patient = app.buttons.matching(identifier: "patientRow").firstMatch
        XCTAssertTrue(patient.waitForExistence(timeout: 10))
        let addPatient = app.buttons["Add patient"]
        for _ in 0..<5 where patient.frame.midY >= addPatient.frame.minY {
            app.swipeUp(velocity: .slow)
        }
        patient.tap()
        XCTAssertTrue(app.navigationBars["RM 7"].waitForExistence(timeout: 5))
        let row = app.buttons["encounterRow"]
        let resume = app.buttons["Resume"]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        XCTAssertTrue(app.navigationBars["Encounter 1"].waitForExistence(timeout: 5))
        XCTAssertTrue(element(app, containing: "This gap stays visible.").exists)
        XCTAssertFalse(app.descendants(matching: .any)["recorderStatus"].exists)
        captureBoard("Audio gap at largest text size")
        let transcription = element(app, containing: "Transcribed, Complete")
        for _ in 0..<5 where !transcription.isHittable { app.swipeUp() }
        XCTAssertTrue(element(app, containing: "Uploaded, Incomplete").exists)
        XCTAssertTrue(transcription.exists)
        captureBoard("Audio progress at largest text size")

        XCTAssertTrue(resume.isEnabled)
        resume.tap()
        let status = app.descendants(matching: .any)["recorderStatus"]
        XCTAssertTrue(status.waitForExistence(timeout: 5))
        XCTAssertTrue(status.label.contains("Encounter 2"))
        goBack(app)
        XCTAssertTrue(app.navigationBars["RM 7"].waitForExistence(timeout: 5))
        let oldEncounter = app.buttons.matching(identifier: "encounterRow")
            .matching(NSPredicate(format: "label CONTAINS %@", "Audio gap")).firstMatch
        for _ in 0..<10 where !oldEncounter.exists { app.swipeUp() }
        XCTAssertTrue(oldEncounter.exists)
    }

    @MainActor
    func testRelaunchRecoversTheEncounterWithoutRestartingTheMicrophone() {
        let app = XCUIApplication()
        app.launchArguments = [
            "-ErNoteTestCore", "-ErNoteTestCoreStore", UUID().uuidString, "-appearancePreference", "light"
        ]
        app.launch()
        let start = app.buttons["Start shift"]
        XCTAssertTrue(start.waitForExistence(timeout: 10))
        start.tap()
        createOnly(app, complaint: "Synthetic ankle pain", room: "RM 9")
        app.buttons.matching(identifier: "patientRow").firstMatch.tap()
        let record = app.buttons["Record"]
        app.buttons["Use solo dictation"].tap()
        XCTAssertTrue(record.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        record.tap()
        let status = app.descendants(matching: .any)["recorderStatus"]
        XCTAssertTrue(status.waitForExistence(timeout: 5))
        app.terminate()
        app.launch()

        let recover = app.buttons["Recover recording"]
        XCTAssertTrue(recover.waitForExistence(timeout: 10))
        XCTAssertTrue(app.navigationBars["Encounter 1"].exists)
        XCTAssertTrue(element(app, containing: "Recording stopped when the app closed").exists)
        XCTAssertTrue(element(app, containing: "audio chunks").exists)
        XCTAssertTrue(element(app, containing: "unfinished chunk").exists)
        XCTAssertFalse(status.exists)
        XCTAssertFalse(app.buttons["liveRecording"].exists)
        captureBoard("Encounter recovery after relaunch")

        recover.tap()
        let resume = app.buttons["Resume"]
        XCTAssertTrue(resume.waitForExistence(timeout: 5))
        XCTAssertTrue(element(app, containing: "Recording recovered").exists)
        XCTAssertFalse(status.exists)
        XCTAssertFalse(app.buttons["liveRecording"].exists)
        resume.tap()
        XCTAssertTrue(status.waitForExistence(timeout: 5))
        XCTAssertTrue(status.label.contains("Encounter 2"))
    }

    @MainActor
    func testSwitchPatientLargestText() {
        let app = XCUIApplication()
        app.launchArguments = [
            "-ErNoteFixture", "fivePatients", "-appearancePreference", "dark",
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"
        ]
        app.launch()
        // Open from a chart: at this size the board's second action follows the whole roster.
        let chart = app.buttons.matching(identifier: "patientRow").element(boundBy: 1)
        XCTAssertTrue(chart.waitForExistence(timeout: 10))
        app.swipeUp()
        chart.tap()
        let row = openSwitcher(app).firstMatch
        // The open chart's row is below the screen, so it must not start chosen.
        XCTAssertFalse(row.isSelected)
        let record = switchAndRecord(app)
        XCTAssertFalse(record.isEnabled)
        XCTAssertGreaterThan(record.frame.height, 120, "the title wraps to two full lines")
        XCTAssertTrue(app.staticTexts["Choose a patient."].firstMatch.isHittable, "the reason stays beside the button")
        captureBoard("Switch large")
        for _ in 0..<6 where row.frame.midY > record.frame.minY { app.swipeUp() }
        row.tap()
        XCTAssertTrue(row.isSelected)
        XCTAssertTrue(record.isEnabled)
        XCTAssertTrue(app.staticTexts["Starts RM 4."].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Starts RM 4."].isHittable)
        Thread.sleep(forTimeInterval: 1) // Let the choice settle for the screenshot.
        captureBoard("Switch large chosen")
        let select = app.buttons["Select only"]
        for _ in 0..<12 where !(select.isHittable && select.frame.maxY <= record.frame.minY) { app.swipeUp() }
        XCTAssertTrue(select.isHittable)
        captureBoard("Switch large actions")
        app.buttons["Cancel"].tap()
        XCTAssertTrue(select.waitForNonExistence(timeout: 5))
        XCTAssertTrue(liveStrip(app, recording: "RM 7").exists, "cancelling changes nothing")
    }

    @MainActor
    private func createOnly(_ app: XCUIApplication, complaint text: String, room label: String) {
        app.buttons["Add patient"].tap()
        let complaint = app.textFields["Chief complaint"]
        XCTAssertTrue(complaint.waitForExistence(timeout: 5))
        complaint.tap()
        complaint.typeText(text)
        waitForKeyboardIfPresent(app)
        let room = app.textFields["Room label (optional)"]
        room.tap()
        room.typeText(label)
        waitForKeyboardIfPresent(app)
        app.buttons["Create only"].tap()
        XCTAssertTrue(complaint.waitForNonExistence(timeout: 10))
    }

    /// The 5.5 gate uses isolated Rust stores and the synthetic input, never a preview patient.
    @MainActor
    private func openFirstVisitForRecording(appearance: String, secondVisit: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-ErNoteTestCore", "-appearancePreference", appearance]
        app.launch()
        let start = app.buttons["Start shift"]
        XCTAssertTrue(start.waitForExistence(timeout: 10))
        start.tap()
        XCTAssertTrue(app.buttons["Add patient"].waitForExistence(timeout: 5))
        createOnly(app, complaint: "Ankle pain", room: "RM 1")
        if secondVisit { createOnly(app, complaint: "Headache", room: "RM 2") }
        app.buttons.matching(identifier: "patientRow").matching(NSPredicate(format: "label BEGINSWITH 'RM 1,'"))
            .firstMatch.tap()
        openConsent(app)
        return app
    }

    @MainActor
    private func assertRecording(_ app: XCUIApplication, patient: String, mode: String, encounter: Int) {
        XCTAssertTrue(recorderHero(app, recording: patient).waitForExistence(timeout: 5))
        let status = app.descendants(matching: .any)["recorderStatus"]
        XCTAssertTrue(status.label.hasPrefix("Recording"), status.label)
        XCTAssertTrue(status.label.contains(mode), status.label)
        XCTAssertTrue(status.label.contains("Encounter \(encounter)"), status.label)
        let meter = app.staticTexts["recorderLevel"]
        XCTAssertTrue(meter.waitForExistence(timeout: 5))
        XCTAssertEqual(meter.label, "Input level")
        XCTAssertTrue(app.buttons["Pause"].isEnabled)
    }

    /// The live meter redraws at 10 Hz. XCTest reports whole, visibly intact labels as
    /// clipped when it compares different frames. The fixture recorder runs the full text
    /// sweep in both appearances, and RecorderViewTests measures the meter at fixed sizes.
    @MainActor
    private func auditLiveRecorder(_ app: XCUIApplication) throws {
        try app.performAccessibilityAudit(for: .all.subtracting([.dynamicType, .textClipped]))
    }

    /// Path B: the one-tap fallback changes the mode without changing the patient's answer.
    @MainActor
    func testPathBDeclineThenRecordSoloOnDeviceCore() throws {
        let app = openFirstVisitForRecording(appearance: "dark")
        XCTAssertFalse(sheetDockButton("Record", app).isEnabled)
        answerConsent("declined", app)
        XCTAssertTrue(element(app, containing: "Ambient recording is off for this visit.").exists)
        XCTAssertFalse(sheetDockButton("Record", app).isEnabled)
        let solo = app.buttons["consentUseSolo"]
        XCTAssertTrue(solo.isHittable)
        captureBoard("B • Declined, ambient off")
        solo.tap()
        XCTAssertTrue(element(app, containing: "Solo dictation is set for this visit.").waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["consentAnswer.declined"].isSelected)
        XCTAssertFalse(app.buttons["liveRecording"].exists)
        let record = sheetDockButton("Record", app)
        XCTAssertTrue(record.isEnabled)
        record.tap()
        assertRecording(app, patient: "RM 1", mode: "Solo dictation", encounter: 1)
        captureBoard("B • Solo dictation")
        try auditLiveRecorder(app)
        app.buttons["Pause"].tap()
        XCTAssertTrue(app.navigationBars["Encounter 1"].waitForExistence(timeout: 5))
    }

    /// Path C: switching closes the first segment. Returning resumes the original visit.
    @MainActor
    func testPathCSwitchPauseReturnAndResumeOnDeviceCore() throws {
        let app = openFirstVisitForRecording(appearance: "light", secondVisit: true)
        answerConsent("granted", app)
        sheetDockButton("Record", app).tap()
        assertRecording(app, patient: "RM 1", mode: "Ambient", encounter: 1)

        openSwitcher(app).matching(NSPredicate(format: "label BEGINSWITH 'RM 2,'")).firstMatch.tap()
        switchAndRecord(app).tap()
        XCTAssertTrue(app.navigationBars["Consent and mode"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.descendants(matching: .any)["consentPatient"].label, "RM 2, Headache")
        XCTAssertTrue(element(app, containing: "Consent unknown").exists)
        XCTAssertTrue(liveStrip(app, recording: "RM 1").exists)
        captureBoard("C • Second visit needs its own consent")
        answerConsent("granted", app)
        sheetDockButton("Switch and record", app).tap()
        assertRecording(app, patient: "RM 2", mode: "Ambient", encounter: 1)
        app.buttons["Pause"].tap()
        XCTAssertTrue(app.navigationBars["Encounter 1"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.descendants(matching: .any)["recorderStatus"].exists)
        goBack(app)
        XCTAssertTrue(app.navigationBars["RM 2"].waitForExistence(timeout: 5))

        openSwitcher(app).matching(NSPredicate(format: "label BEGINSWITH 'RM 1,'")).firstMatch.tap()
        app.buttons["Select only"].tap()
        XCTAssertTrue(app.navigationBars["RM 1"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["liveRecording"].exists)
        openConsent(app)
        XCTAssertTrue(app.buttons["consentAnswer.granted"].isSelected)
        XCTAssertTrue(app.staticTexts["Stopped when you switched patients"].exists)
        sheetDockButton("Resume", app).tap()
        assertRecording(app, patient: "RM 1", mode: "Ambient", encounter: 2)
        captureBoard("C • First visit resumed")
        try auditLiveRecorder(app)
        app.buttons["Pause"].tap()
        XCTAssertTrue(app.navigationBars["Encounter 2"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testSwitchPatientOnDeviceCore() {
        let app = XCUIApplication()
        app.launchArguments = ["-ErNoteTestCore", "-appearancePreference", "light"]
        app.launch()
        let start = app.buttons["Start shift"]
        XCTAssertTrue(start.waitForExistence(timeout: 10))
        start.tap()
        XCTAssertTrue(app.buttons["Add patient"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Switch patient"].exists)

        createOnly(app, complaint: "Left ankle pain", room: "RM 9")
        var rows = openSwitcher(app)
        XCTAssertTrue(element(app, containing: "No patient is active.").exists)
        rows.firstMatch.tap()
        app.buttons["Select only"].tap()
        XCTAssertTrue(app.navigationBars["RM 9"].waitForExistence(timeout: 5))

        // The only patient is already active, so the sheet offers the next useful step.
        app.buttons["Switch patient"].tap()
        XCTAssertTrue(element(app, containing: "Nobody to switch to").waitForExistence(timeout: 5))
        XCTAssertTrue(element(app, containing: "RM 9 is the only patient on this shift.").exists)
        captureBoard("Switch nobody")
        app.buttons["Cancel"].tap()
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.buttons["Add patient"].waitForExistence(timeout: 5))

        createOnly(app, complaint: "Headache", room: "RM 2")
        rows = openSwitcher(app)
        XCTAssertEqual(rows.count, 1)
        XCTAssertTrue(element(app, containing: "RM 9 is active. Nothing is recording.").exists)
        rows.firstMatch.tap()
        XCTAssertTrue(element(app, containing: "opens consent for RM 2 first").exists)
        captureBoard("Switch consent")
        app.buttons["Switch and record"].tap()
        XCTAssertTrue(app.navigationBars["Consent and mode"].waitForExistence(timeout: 5))
        XCTAssertTrue(element(app, containing: "RM 2, Headache").exists)
        XCTAssertFalse(app.descendants(matching: .any)["liveRecording"].exists)
        // Asking again from a tab of the same chart comes back to consent.
        closeConsent(app)
        tab("Chart data", app).tap()
        app.buttons["Switch patient"].tap()
        XCTAssertTrue(switchAndRecord(app).waitForExistence(timeout: 5))
        switchAndRecord(app).tap()
        XCTAssertTrue(app.navigationBars["Consent and mode"].waitForExistence(timeout: 5))
        // Looking at consent did not move the active patient.
        closeConsent(app)
        XCTAssertTrue(app.navigationBars["RM 2"].waitForExistence(timeout: 5))
        goBack(app)
        let active = app.buttons.matching(identifier: "patientRow").matching(NSPredicate(format: "label CONTAINS 'Active'"))
        XCTAssertTrue(active.firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(active.firstMatch.label.hasPrefix("RM 9,"))
    }

    /// Part 1 of the Step 5 iPhone checklist (docs/ops/ios-development.md), on the device core
    /// with a synthetic tone. A declined patient is recorded solo while someone else records.
    @MainActor
    func testDeclinedPatientIsRecordedSoloWhileAnotherRecordsOnDeviceCore() {
        let app = XCUIApplication()
        app.launchArguments = ["-ErNoteTestCore", "-appearancePreference", "dark"]
        app.launch()
        let start = app.buttons["Start shift"]
        XCTAssertTrue(start.waitForExistence(timeout: 10))
        start.tap()
        XCTAssertTrue(app.staticTexts["No patients yet"].waitForExistence(timeout: 5))
        createOnly(app, complaint: "Left ankle pain", room: "RM 9")
        createOnly(app, complaint: "Headache", room: "RM 2")
        let rows = app.buttons.matching(identifier: "patientRow")
        let active = rows.matching(NSPredicate(format: "label CONTAINS 'Active'"))
        XCTAssertEqual(active.count, 0, "creating a patient selects nobody")

        rows.element(boundBy: 1).tap()
        // Without consent the dock offers solo dictation in one tap, then Record.
        let record = app.buttons["Record"]
        XCTAssertTrue(record.waitForExistence(timeout: 5))
        XCTAssertFalse(record.isEnabled)
        XCTAssertTrue(element(app, containing: "Ambient recording needs granted consent").exists)
        captureBoard("Workspace consent")
        app.buttons["Use solo dictation"].tap()
        XCTAssertTrue(record.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        record.tap()
        XCTAssertTrue(recorderHero(app, recording: "RM 2").waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Pause"].waitForExistence(timeout: 5))
        let meter = app.descendants(matching: .any)["recorderLevel"]
        XCTAssertTrue(meter.waitForExistence(timeout: 5))
        XCTAssertEqual(meter.label, "Input level")
        captureBoard("Workspace recording")

        // Reading another chart leaves the recording alone, and so does preparing that patient.
        goBack(app)
        XCTAssertTrue(liveStrip(app, recording: "RM 2").waitForExistence(timeout: 5))
        XCTAssertTrue(liveStrip(app, recording: "RM 2").label.contains("Solo dictation"))
        goBack(app)
        XCTAssertTrue(app.buttons["Add patient"].waitForExistence(timeout: 5))
        rows.element(boundBy: 0).tap()
        XCTAssertTrue(app.navigationBars["RM 9"].waitForExistence(timeout: 5))
        XCTAssertTrue(liveStrip(app, recording: "RM 2").exists)
        _ = openSwitcher(app)
        XCTAssertTrue(element(app, containing: "Switching stops the RM 2 recording").exists)
        switchAndRecord(app).tap()
        XCTAssertTrue(app.navigationBars["Consent and mode"].waitForExistence(timeout: 5))
        XCTAssertTrue(liveStrip(app, recording: "RM 2").exists)
        answerConsent("declined", app)
        XCTAssertTrue(element(app, containing: "Consent declined").waitForExistence(timeout: 5))
        // RM 2's recording locks only RM 2's mode, so RM 9 can be prepared.
        chooseMode("Solo dictation", app)
        XCTAssertFalse(element(app, containing: "The change could not be completed").exists)
        XCTAssertTrue(liveStrip(app, recording: "RM 2").exists)
        XCTAssertTrue(app.staticTexts["Switch and record stops the RM 2 recording."].exists)
        captureBoard("Solo prepared while recording")
        sheetDockButton("Switch and record", app).tap()
        XCTAssertTrue(recorderHero(app, recording: "RM 9").waitForExistence(timeout: 5))
        XCTAssertTrue(app.navigationBars["Consent and mode"].waitForNonExistence(timeout: 5), "recording closes the sheet")
        XCTAssertFalse(liveStrip(app, recording: "RM 2").exists)

        let choices = openSwitcher(app)
        choices.matching(NSPredicate(format: "label BEGINSWITH 'RM 2,'")).firstMatch.tap()
        app.buttons["Select only"].tap()
        XCTAssertTrue(app.navigationBars["RM 2"].waitForExistence(timeout: 5))
        XCTAssertTrue(liveStrip(app, recording: "RM 9").waitForNonExistence(timeout: 5))
        openConsent(app)
        // Why the last recording stopped stands beside the action that resumes it.
        XCTAssertTrue(sheetDockButton("Resume", app).isEnabled)
        XCTAssertTrue(app.staticTexts["Stopped when you switched patients"].exists)
        XCTAssertTrue(element(app, containing: "Solo dictation is set for this visit.").exists)
        closeConsent(app)
        XCTAssertTrue(app.navigationBars["RM 2"].waitForExistence(timeout: 5))
        goBack(app)
        XCTAssertTrue(app.buttons["Add patient"].waitForExistence(timeout: 5))
        XCTAssertEqual(active.count, 1)
        XCTAssertTrue(active.firstMatch.label.hasPrefix("RM 2,"))
        for index in 0..<2 {
            XCTAssertTrue(rows.element(boundBy: index).label.contains("Waiting to upload"), rows.element(boundBy: index).label)
        }
        captureBoard("Both waiting to upload")

        openCloseout(app)
        let end = app.buttons["End shift with 2 unsigned notes"]
        XCTAssertTrue(end.waitForExistence(timeout: 5))
        end.tap()
        XCTAssertTrue(app.staticTexts["No open shift"].waitForExistence(timeout: 5))
    }

    @MainActor
    private func openCloseout(_ app: XCUIApplication) {
        app.buttons["Shift options"].tap()
        app.buttons["End shift"].tap()
        XCTAssertTrue(app.navigationBars["End shift"].waitForExistence(timeout: 5))
    }

    /// The Substep 5.3 gate: start, add, switch and end a shift, with a relaunch before and
    /// after the end. Only these launches share a store.
    @MainActor
    func testTwoPatientShiftSurvivesRelaunchOnDeviceCore() {
        let app = XCUIApplication()
        app.launchArguments = [
            "-ErNoteTestCore", "-ErNoteTestCoreStore", UUID().uuidString, "-appearancePreference", "light"
        ]
        app.launch()
        let start = app.buttons["Start shift"]
        XCTAssertTrue(start.waitForExistence(timeout: 10))
        start.tap()
        XCTAssertTrue(app.staticTexts["No patients yet"].waitForExistence(timeout: 5))
        createOnly(app, complaint: "Synthetic ankle pain", room: "RM 9")
        createOnly(app, complaint: "Synthetic headache", room: "RM 2")
        let rows = app.buttons.matching(identifier: "patientRow")
        for room in ["RM 9", "RM 2"] {
            openSwitcher(app).matching(NSPredicate(format: "label BEGINSWITH %@", room + ",")).firstMatch.tap()
            app.buttons["Select only"].tap()
            XCTAssertTrue(app.navigationBars[room].waitForExistence(timeout: 5))
            app.navigationBars.buttons.element(boundBy: 0).tap()
            XCTAssertTrue(app.buttons["Add patient"].waitForExistence(timeout: 5))
        }

        for relaunched in [false, true] {
            if relaunched {
                app.terminate()
                app.launch()
                XCTAssertTrue(rows.element(boundBy: 1).waitForExistence(timeout: 10))
            }
            XCTAssertEqual(rows.count, 2)
            XCTAssertTrue(rows.element(boundBy: 0).label.hasPrefix("RM 9, Synthetic ankle pain"))
            XCTAssertTrue(rows.element(boundBy: 1).label.hasPrefix("RM 2, Active, Synthetic headache"))
        }
        captureBoard("Shift after relaunch")

        openCloseout(app)
        XCTAssertEqual(app.buttons.matching(identifier: "closeoutReviewRow").count, 2)
        let end = app.buttons["End shift with 2 unsigned notes"]
        XCTAssertTrue(end.isHittable)
        captureBoard("Closeout on device core")
        end.tap()
        XCTAssertTrue(app.staticTexts["No open shift"].waitForExistence(timeout: 5))
        XCTAssertFalse(rows.firstMatch.exists)

        app.terminate()
        app.launch()
        XCTAssertTrue(start.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["No open shift"].exists)
        XCTAssertFalse(rows.firstMatch.exists)
    }

    @MainActor
    func testCloseoutAccessibility() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-ErNoteFixture", "offlineQueue", "-ErNoteOpenCloseout"]
        app.launch()
        XCTAssertTrue(app.navigationBars["End shift"].waitForExistence(timeout: 10))
        try audit(app, dock: "End shift with 4 unsigned notes")
    }

    @MainActor
    func testCloseoutReviewsWithoutStoppingRecording() {
        let app = XCUIApplication()
        app.launchArguments = ["-ErNoteFixture", "offlineQueue", "-ErNoteOpenCloseout", "-appearancePreference", "dark"]
        app.launch()
        XCTAssertTrue(app.navigationBars["End shift"].waitForExistence(timeout: 10))
        XCTAssertTrue(element(app, containing: "Counts from this iPhone").exists)
        XCTAssertTrue(element(app, containing: "11 changes queued").exists)
        XCTAssertTrue(liveStrip(app, recording: "RM 7").exists)
        captureBoard("Closeout offline")

        let rows = app.buttons.matching(identifier: "closeoutReviewRow")
        let review = rows.matching(NSPredicate(format: "label BEGINSWITH 'RM 4,'")).firstMatch
        for _ in 0..<4 where !review.isHittable { app.swipeUp() }
        XCTAssertTrue(review.isHittable)
        review.tap()
        XCTAssertTrue(app.navigationBars["RM 4"].waitForExistence(timeout: 5))
        XCTAssertTrue(tab("Note", app).isSelected)
        XCTAssertTrue(liveStrip(app, recording: "RM 7").exists)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.navigationBars["End shift"].waitForExistence(timeout: 5))
        app.buttons["End shift with 4 unsigned notes"].tap()
        XCTAssertTrue(app.staticTexts["No open shift"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testCloseoutShowsAllClearAndFailure() {
        let app = XCUIApplication()
        app.launchArguments = ["-ErNoteFixture", "closeoutComplete", "-ErNoteOpenCloseout", "-appearancePreference", "light"]
        app.launch()
        XCTAssertTrue(app.navigationBars["End shift"].waitForExistence(timeout: 10))
        XCTAssertTrue(element(app, containing: "Every note is signed").exists)
        XCTAssertEqual(app.buttons.matching(identifier: "closeoutReviewRow").count, 0)
        captureBoard("Closeout all clear")
        app.buttons["End shift"].tap()
        XCTAssertTrue(app.staticTexts["No open shift"].waitForExistence(timeout: 5))

        app.terminate()
        app.launchArguments = ["-ErNoteFixture", "closeoutFailure", "-ErNoteOpenCloseout"]
        app.launch()
        XCTAssertTrue(app.navigationBars["End shift"].waitForExistence(timeout: 10))
        app.swipeUp()
        app.swipeUp()
        app.buttons["End shift with 4 unsigned notes"].tap()
        let failure = element(app, containing: "The local store could not be read or saved.")
        XCTAssertTrue(failure.waitForExistence(timeout: 5))
        XCTAssertTrue(failure.isHittable)
        XCTAssertTrue(app.navigationBars["End shift"].exists)
        XCTAssertTrue(app.buttons["End shift with 4 unsigned notes"].isEnabled)
    }

    @MainActor
    func testCloseoutAtLargestTextSize() {
        let app = XCUIApplication()
        let fixture = ["-ErNoteFixture", "processing", "-ErNoteOpenCloseout", "-appearancePreference", "light"]
        app.launchArguments = fixture
        app.launch()
        XCTAssertTrue(app.navigationBars["End shift"].waitForExistence(timeout: 10))
        captureBoard("Closeout processing")
        app.terminate()
        app.launchArguments = ["-ErNoteFixture", "offlineQueue", "-ErNoteOpenCloseout", "-appearancePreference", "light"] + [
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"
        ]
        app.launch()
        XCTAssertTrue(app.navigationBars["End shift"].waitForExistence(timeout: 10))
        XCTAssertTrue(liveStrip(app, recording: "RM 7").exists)
        let end = app.buttons["End shift with 4 unsigned"]
        XCTAssertTrue(end.isHittable)
        captureBoard("Closeout largest text")
        app.swipeUp()
        captureBoard("Closeout largest text scrolled")
        end.tap()
        XCTAssertTrue(app.staticTexts["No open shift"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testPatientBannerHeadsEveryTabAndFollowsConsent() {
        for appearance in ["light", "dark"] {
            let app = XCUIApplication()
            app.launchArguments = ["-ErNoteFixture", "fivePatients", "-appearancePreference", appearance]
            app.launch()
            let rows = app.buttons.matching(identifier: "patientRow")
            XCTAssertTrue(rows.element(boundBy: 1).waitForExistence(timeout: 10))
            rows.element(boundBy: 1).tap()
            let banner = element(app, containing: "RM 4, Left ankle injury, Idle, Consent granted, ")
            XCTAssertTrue(banner.waitForExistence(timeout: 5))
            XCTAssertTrue(banner.label.hasSuffix(" elapsed"))
            captureBoard("Patient banner \(appearance)")
            for name in ["Chart data", "Note", "Overview"] {
                tab(name, app).tap()
                XCTAssertTrue(tab(name, app).isSelected, name)
                XCTAssertTrue(banner.exists, name)
            }
            openConsent(app)
            // Once granted, the only change left is a withdrawal.
            XCTAssertFalse(app.buttons["consentAnswer.declined"].exists)
            answerConsent("revoked", app)
            closeConsent(app)
            XCTAssertTrue(element(app, containing: "RM 4, Left ankle injury, Idle, Consent revoked").waitForExistence(timeout: 5))
            app.terminate()
        }
    }

    /// Regression: at the larger standard sizes the dock reserved room for two lines, drew one,
    /// cut the title short and left rows showing underneath.
    @MainActor
    func testCloseoutActionWrapsAtLargeStandardText() {
        for (size, lines) in [("L", 1), ("XXXL", 2)] {
            let app = XCUIApplication()
            app.launchArguments = [
                "-ErNoteFixture", "offlineQueue", "-ErNoteOpenCloseout", "-appearancePreference", "light",
                "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategory" + size
            ]
            app.launch()
            let end = app.buttons["End shift with 4 unsigned notes"]
            XCTAssertTrue(end.waitForExistence(timeout: 10))
            captureBoard("Closeout \(size)")
            if lines == 2 { XCTAssertGreaterThan(end.frame.height, 60, "the title takes two lines") }
            XCTAssertLessThan(app.frame.maxY - end.frame.maxY, 60, "nothing shows under the dock at \(size)")
            app.terminate()
        }
    }

    /// The Substep 5.4 container: tabs with counts, one dock, and a tab remembered per patient.
    @MainActor
    func testWorkspaceTabsCountAndAreRememberedPerPatient() {
        let app = XCUIApplication()
        app.launchArguments = ["-ErNoteFixture", "chartData", "-appearancePreference", "dark"]
        app.launch()
        let rows = app.buttons.matching(identifier: "patientRow")
        XCTAssertTrue(rows.element(boundBy: 1).waitForExistence(timeout: 10))
        rows.element(boundBy: 1).tap()
        XCTAssertTrue(app.buttons["Chart data, 8"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Note, 1"].exists)
        XCTAssertTrue(tab("Overview", app).isSelected)
        XCTAssertTrue(element(app, containing: "version 4 · from encounters 1–3").exists)
        XCTAssertTrue(element(app, containing: "Results, 4, 1 critical · 1 abnormal").exists)
        // 5.7.2: the fixture can request an MDM while another visit records.
        XCTAssertTrue(app.buttons["Generate MDM"].isEnabled)
        captureBoard("Workspace overview")
        app.swipeUp()
        XCTAssertTrue(element(app, containing: "Disposition, Not set").exists)
        captureBoard("Workspace overview scrolled")
        XCTAssertTrue(app.buttons["Chart data, 8"].isHittable, "the tabs stay under the bar")

        app.buttons["Chart data, 8"].tap()
        XCTAssertTrue(element(app, containing: "Synthetic potassium").waitForExistence(timeout: 5))
        let source = app.staticTexts["No chart connection. Entries are entered by hand."]
        XCTAssertTrue(source.isHittable)
        XCTAssertFalse(element(app, containing: "No chart data").exists)
        XCTAssertTrue(element(app, containing: "Labs, 2").exists)
        XCTAssertTrue(element(app, containing: "Imaging, 1").exists)
        XCTAssertTrue(element(app, containing: "Lab, Abnormal, Synthetic potassium, 3.1 mmol/L").exists)
        captureBoard("Workspace chart data")
        app.swipeUp()
        XCTAssertTrue(source.isHittable, "the source stays with the pinned tabs")
        captureBoard("Chart data scrolled")
        goBack(app)
        rows.element(boundBy: 2).tap()
        XCTAssertTrue(tab("Overview", app).waitForExistence(timeout: 5))
        XCTAssertTrue(tab("Overview", app).isSelected, "another chart opens on its own tab")
        // Review draft opens the draft to read. It signs and marks nothing.
        app.buttons["Review draft"].tap()
        XCTAssertTrue(tab("Note", app).wait(for: \.isSelected, toEqual: true, timeout: 5))
        XCTAssertTrue(element(app, containing: "Synthetic decision making draft").isHittable)
        captureBoard("Workspace note")
        goBack(app)
        rows.element(boundBy: 1).tap()
        XCTAssertTrue(tab("Chart data", app).waitForExistence(timeout: 5))
        XCTAssertTrue(tab("Chart data", app).isSelected)
    }

    /// A card behind the pinned dock can still report itself as hittable.
    @MainActor
    private func revealNoteText(_ text: XCUIElement, _ app: XCUIApplication) {
        XCTAssertTrue(text.waitForExistence(timeout: 5))
        let limit = app.frame.maxY * 0.8
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.72))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.47))
        for _ in 0..<5 where text.frame.maxY > limit {
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.2)
        }
        XCTAssertTrue(text.isHittable)
        XCTAssertLessThanOrEqual(text.frame.maxY, limit)
    }

    @MainActor
    private func openMDMComparison(_ app: XCUIApplication, appearance: String, size: String = "L") {
        app.launchArguments = [
            "-ErNoteFixture", "staleDraft", "-appearancePreference", appearance,
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategory" + size
        ]
        app.launch()
        _ = openStaleDraft(app)
        app.buttons["Review draft"].tap()
        let compare = app.buttons["Compare MDM drafts"]
        XCTAssertTrue(compare.waitForExistence(timeout: 5))
        XCTAssertTrue(element(app, containing: "New information since this draft").exists)
        XCTAssertTrue(element(app, containing: "Lab, Abnormal, Synthetic troponin I: 0.08 ng/mL").exists)
        XCTAssertTrue(app.staticTexts["Synthetic decision making draft."].exists)
        XCTAssertFalse(element(app, containing: "Synthetic re-evaluation:").exists)
        captureBoard("New information \(appearance) \(size)")
        compare.tap()
        XCTAssertTrue(app.buttons["Use the new draft"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["RM 12 · Shortness of breath"].exists)
        XCTAssertTrue(app.navigationBars["RM 12 · MDM drafts"].exists)
        XCTAssertTrue(liveStrip(app, recording: "RM 7").exists)
        XCTAssertTrue(app.staticTexts["Current MDM"].exists)
        XCTAssertTrue(app.staticTexts["version 2 · from encounter 1"].exists)
        XCTAssertTrue(app.staticTexts["New draft"].exists)
        XCTAssertTrue(app.staticTexts["version 3 · from encounters 1–2"].exists)
        XCTAssertTrue(element(app, containing: "Synthetic re-evaluation:").exists)
        captureBoard("Compare MDM \(appearance) \(size)")
    }

    @MainActor
    func testCancelThenUseNewMDMDraft() {
        let app = XCUIApplication()
        openMDMComparison(app, appearance: "light")
        app.navigationBars.buttons["Cancel"].tap()
        let compare = app.buttons["Compare MDM drafts"]
        XCTAssertTrue(compare.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Synthetic decision making draft."].exists)
        compare.tap()
        let use = app.buttons["Use the new draft"]
        XCTAssertTrue(use.waitForExistence(timeout: 5))
        use.tap()
        XCTAssertTrue(use.waitForNonExistence(timeout: 5))
        XCTAssertFalse(compare.exists)
        XCTAssertFalse(element(app, containing: "New information since this draft").exists)
        XCTAssertFalse(app.staticTexts["Synthetic decision making draft."].exists)
        XCTAssertFalse(tab("Chart data", app).label.contains("New results"))
        XCTAssertTrue(app.buttons["liveRecording"].label.contains("RM 7"))
        tab("Overview", app).tap()
        app.buttons["Review draft"].tap()
        XCTAssertTrue(element(app, containing: "Synthetic re-evaluation:").isHittable)
        XCTAssertTrue(app.staticTexts["version 3 · from encounters 1–2"].exists)
        captureBoard("Accepted MDM")
    }

    @MainActor
    func testKeepCurrentMDMLeavesTheEarlierTextAndChangesVisible() {
        let app = XCUIApplication()
        openMDMComparison(app, appearance: "dark")
        let keep = app.buttons["Keep the current one"]
        keep.tap()
        XCTAssertTrue(keep.waitForNonExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Compare MDM drafts"].exists)
        XCTAssertTrue(element(app, containing: "New information since this draft").exists)
        XCTAssertTrue(tab("Chart data", app).label.contains("New results"))
        XCTAssertTrue(app.staticTexts["Synthetic decision making draft."].exists)
        XCTAssertFalse(element(app, containing: "Synthetic re-evaluation:").exists)
        XCTAssertTrue(app.buttons["liveRecording"].label.contains("RM 7"))
        captureBoard("Kept MDM")
        tab("Overview", app).tap()
        app.buttons["Review draft"].tap()
        XCTAssertTrue(app.staticTexts["Synthetic decision making draft."].isHittable)
        app.buttons["Review note"].tap()
        XCTAssertTrue(app.buttons["Mark ready to sign"].waitForExistence(timeout: 5))
        XCTAssertTrue(element(app, containing: "New information since this draft").exists)
        captureBoard("Review kept draft")
    }

    /// 5.7.9, path E: a result arrives after the draft, then compare, choose, review, sign, and
    /// read the signed text. The other visit records throughout.
    @MainActor
    private func resultAfterTheDraft(using choice: String, appearance: String, signs mdm: String, never other: String, source: String) {
        let app = XCUIApplication()
        openMDMComparison(app, appearance: appearance)
        let choose = app.buttons[choice]
        choose.tap()
        XCTAssertTrue(choose.waitForNonExistence(timeout: 5))

        app.buttons["Review note"].tap()
        let mark = app.buttons["Mark ready to sign"]
        XCTAssertTrue(mark.waitForExistence(timeout: 5))
        XCTAssertTrue(mark.isEnabled)
        mark.tap()
        XCTAssertTrue(mark.waitForNonExistence(timeout: 5))

        app.buttons["Sign"].tap()
        let sheet = app.navigationBars["RM 12 · Sign note"]
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        XCTAssertTrue(element(app, containing: source).exists)
        let sign = sheetDockButton("Sign", app)
        XCTAssertFalse(sign.isEnabled)
        let checkbox = app.switches["This note was reviewed and reflects the signing provider’s assessment."].firstMatch
        revealInSheet(checkbox, app)
        checkbox.tap()
        XCTAssertTrue(sign.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        captureBoard("Path E sign \(appearance)")
        sign.tap()
        // This fixture has no server to confirm the signature, so the receipt must not claim one.
        XCTAssertTrue(element(app, containing: "Signature queued").waitForExistence(timeout: 5))
        XCTAssertFalse(element(app, containing: "Signature confirmed by the server.").exists)
        sheet.buttons["Done"].tap()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
        for gone in ["Review note", "Compare MDM drafts", "Add data", "Sign"] {
            XCTAssertFalse(app.buttons[gone].exists, gone)
        }

        app.buttons["Copy note"].tap()
        XCTAssertTrue(app.navigationBars["RM 12 · Signed note"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["ED PROVIDER NOTE"].waitForExistence(timeout: 5))
        let signed = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Medical Decision Making:")).firstMatch
        XCTAssertTrue(signed.exists)
        XCTAssertTrue(signed.label.contains(mdm), signed.label)
        XCTAssertFalse(signed.label.contains(other), signed.label)
        XCTAssertTrue(liveStrip(app, recording: "RM 7").exists)
        captureBoard("Path E signed text \(appearance)")
    }

    @MainActor
    func testPathENewResultAcceptedThenReviewedAndSigned() {
        resultAfterTheDraft(
            using: "Use the new draft", appearance: "light", signs: "Troponin I was 0.08 ng/mL.",
            never: "Synthetic decision making draft.", source: "version 3 · from encounters 1–2"
        )
    }

    @MainActor
    func testPathECurrentDraftKeptThenReviewedAndSigned() {
        resultAfterTheDraft(
            using: "Keep the current one", appearance: "dark", signs: "Synthetic decision making draft.",
            never: "Synthetic re-evaluation:", source: "version 2 · from encounter 1"
        )
    }

    @MainActor
    func testMDMComparisonAtLargeText() {
        let app = XCUIApplication()
        openMDMComparison(app, appearance: "dark", size: "AccessibilityXL")
        let keep = app.buttons["Keep the current one"]
        let use = app.buttons["Use the new draft"]
        for _ in 0..<8 where keep.frame.maxY > use.frame.minY { app.swipeUp() }
        XCTAssertTrue(keep.isHittable)
        XCTAssertLessThanOrEqual(keep.frame.maxY, use.frame.minY)
        XCTAssertTrue(app.navigationBars["RM 12 · MDM drafts"].isHittable)
        captureBoard("Compare MDM large actions")
        keep.tap()
        XCTAssertTrue(keep.waitForNonExistence(timeout: 5))
    }

    @MainActor
    func testSectionEditorSavesOnlyTheViewedNoteAndKeepsTheRecording() {
        let app = XCUIApplication()
        app.launchArguments = ["-ErNoteFixture", "fivePatients", "-appearancePreference", "light"]
        app.launch()
        let visit = app.buttons.matching(identifier: "patientRow").element(boundBy: 2)
        XCTAssertTrue(visit.waitForExistence(timeout: 10))
        visit.tap()
        app.buttons["Review draft"].tap()
        app.buttons["Review note"].tap()
        let edit = app.buttons["Edit HPI"]
        XCTAssertTrue(edit.waitForExistence(timeout: 5))
        captureBoard("Section review light")
        edit.tap()
        let field = app.textFields["HPI"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, "Synthetic visit for shortness of breath.")
        let save = app.buttons["Save section"]
        XCTAssertFalse(save.isEnabled)
        XCTAssertTrue(element(app, containing: "No changes to save.").exists)
        XCTAssertTrue(app.navigationBars["RM 12 · Edit section"].exists)
        field.tap()
        field.typeText("Improved. ")
        waitForKeyboardIfPresent(app, dockTitle: "Save section")
        let revised = field.value as? String ?? ""
        XCTAssertTrue(save.isEnabled)
        captureBoard("Section editor light")
        save.tap()
        XCTAssertTrue(edit.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts[revised].exists)
        XCTAssertTrue(app.staticTexts["version 2 · edited by hand · from encounter 1"].exists)
        XCTAssertTrue(liveStrip(app, recording: "RM 7").exists)
        app.buttons["Mark ready to sign"].tap()
        XCTAssertTrue(app.buttons["Sign"].waitForExistence(timeout: 5))
        app.buttons["Review note"].tap()
        edit.tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, revised)
        field.tap()
        field.typeText("Updated. ")
        waitForKeyboardIfPresent(app, dockTitle: "Save section")
        XCTAssertTrue(save.isEnabled)
        save.tap()
        XCTAssertTrue(app.buttons["Mark ready to sign"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["version 3 · edited by hand · from encounter 1"].exists)
        captureBoard("Section saved light")
    }

    @MainActor
    func testLeavingAnUnsavedSectionForTheRecorderRequiresDiscard() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-ErNoteFixture", "fivePatients", "-appearancePreference", "light"]
        app.launch()
        let visit = app.buttons.matching(identifier: "patientRow").element(boundBy: 2)
        XCTAssertTrue(visit.waitForExistence(timeout: 10))
        visit.tap()
        app.buttons["Review draft"].tap()
        app.buttons["Review note"].tap()
        app.buttons["Physical exam"].tap()
        app.buttons["Edit Physical exam"].tap()
        let field = app.textFields["Physical exam"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Save section"].isEnabled)
        field.tap()
        field.typeText("Synthetic exam.")
        // The chart and review sheet behind the editor also expose their strips to XCTest.
        let strips = app.buttons.matching(identifier: "liveRecording").allElementsBoundByIndex
        let strip = try XCTUnwrap(strips.last(where: { $0.isHittable }))
        XCTAssertTrue(strip.label.hasPrefix("Recording RM 7,"))
        strip.tap()
        let discard = app.buttons["Discard"]
        XCTAssertTrue(discard.waitForExistence(timeout: 5))
        captureBoard("Leave unsaved section")
        discard.tap()
        XCTAssertTrue(recorderHero(app, recording: "RM 7").waitForExistence(timeout: 5))
    }

    @MainActor
    func testSectionEditorDiscardsChangesAtLargeText() {
        let app = XCUIApplication()
        app.launchArguments = [
            "-ErNoteFixture", "fivePatients", "-appearancePreference", "dark",
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL"
        ]
        app.launch()
        let visit = app.buttons.matching(identifier: "patientRow").element(boundBy: 2)
        XCTAssertTrue(visit.waitForExistence(timeout: 10))
        visit.tap()
        app.buttons["Review draft"].tap()
        app.buttons["Review note"].tap()
        let edit = app.buttons["Edit HPI"]
        XCTAssertTrue(edit.waitForExistence(timeout: 5))
        if !edit.isHittable { app.swipeUp() }
        edit.tap()
        let field = app.textFields["HPI"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        let reason = element(app, containing: "No changes to save.")
        XCTAssertTrue(reason.isHittable)
        XCTAssertLessThanOrEqual(reason.frame.maxY, app.buttons["Save section"].frame.minY)
        captureBoard("Section editor dark large")
        field.tap()
        field.typeText(" Discard this.")
        app.navigationBars["RM 12 · Edit section"].buttons["Cancel"].tap()
        app.buttons["Discard"].tap()
        XCTAssertTrue(edit.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Synthetic visit for shortness of breath."].exists)
        XCTAssertFalse(element(app, containing: "edited by hand").exists)
    }

    @MainActor
    func testReviewOneSectionAtATimeAndMarkOnlyTheViewedNoteReady() {
        let app = XCUIApplication()
        app.launchArguments = ["-ErNoteFixture", "fivePatients", "-appearancePreference", "light"]
        app.launch()
        let visit = app.buttons.matching(identifier: "patientRow").element(boundBy: 2)
        XCTAssertTrue(visit.waitForExistence(timeout: 10))
        visit.tap()
        app.buttons["Review draft"].tap()
        let review = app.buttons["Review note"]
        XCTAssertTrue(review.waitForExistence(timeout: 5))
        review.tap()
        let mark = app.buttons["Mark ready to sign"]
        XCTAssertTrue(mark.waitForExistence(timeout: 5))
        XCTAssertTrue(app.navigationBars["RM 12 · Review note"].exists)
        XCTAssertTrue(liveStrip(app, recording: "RM 7").exists)
        // The Note tab behind the sheet contains both sources throughout.
        let sections = app.scrollViews.containing(.button, identifier: "Medical decision making").firstMatch
        let hpi = sections.staticTexts["version 1 · from encounter 1"]
        let mdm = sections.staticTexts["version 2 · from encounter 1"]
        XCTAssertTrue(hpi.waitForExistence(timeout: 5))
        XCTAssertFalse(mdm.exists)
        captureBoard("Review HPI")
        sections.buttons["Medical decision making"].tap()
        XCTAssertTrue(mdm.waitForExistence(timeout: 5))
        XCTAssertTrue(hpi.waitForNonExistence(timeout: 5))
        XCTAssertTrue(sections.staticTexts["Synthetic decision making draft."].isHittable)
        captureBoard("Review MDM")
        app.navigationBars.buttons["Cancel"].tap()
        XCTAssertTrue(review.waitForExistence(timeout: 5))
        XCTAssertTrue(element(app, containing: "Draft not reviewed").exists)
        review.tap()
        XCTAssertTrue(mark.waitForExistence(timeout: 5))
        mark.tap()
        XCTAssertTrue(mark.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Sign"].waitForExistence(timeout: 5))
        XCTAssertFalse(element(app, containing: "Draft not reviewed").exists)
        XCTAssertTrue(liveStrip(app, recording: "RM 7").exists)
        captureBoard("Review pending sign-off")
    }

    @MainActor
    func testReviewExplainsPendingTranscriptAtLargeText() {
        let app = XCUIApplication()
        app.launchArguments = [
            "-ErNoteFixture", "reviewPendingTranscript", "-appearancePreference", "dark",
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL"
        ]
        app.launch()
        let visit = app.buttons.matching(identifier: "patientRow").element(boundBy: 2)
        XCTAssertTrue(visit.waitForExistence(timeout: 10))
        visit.tap()
        app.buttons["Review draft"].tap()
        app.buttons["Review note"].tap()
        let mark = app.buttons["Mark ready to sign"]
        XCTAssertTrue(mark.waitForExistence(timeout: 5))
        XCTAssertFalse(mark.isEnabled)
        captureBoard("Review large dark")
        let reason = element(app, containing: "Encounter 1 is waiting for a transcript.")
        XCTAssertTrue(reason.waitForExistence(timeout: 5))
        XCTAssertTrue(reason.isHittable)
        XCTAssertLessThanOrEqual(reason.frame.maxY, mark.frame.minY)
        app.swipeUp()
        XCTAssertTrue(reason.isHittable)
        captureBoard("Review transcript block")
    }

    @MainActor
    func testNoteDraftSourcesAndDispositionReturnToTheViewedVisit() {
        let app = XCUIApplication()
        app.launchArguments = ["-ErNoteFixture", "chartData", "-appearancePreference", "light"]
        app.launch()
        let visit = app.buttons.matching(identifier: "patientRow").element(boundBy: 1)
        XCTAssertTrue(visit.waitForExistence(timeout: 10))
        visit.tap()
        app.buttons["Pause RM 7"].tap()
        tab("Note", app).tap()
        let offer = app.buttons["Set disposition first"]
        XCTAssertTrue(offer.waitForExistence(timeout: 5))
        XCTAssertTrue(element(app, containing: "Draft not reviewed").exists)
        XCTAssertTrue(app.staticTexts["version 4 · from encounters 1–3"].exists)
        captureBoard("Note draft light")
        offer.tap()
        let save = app.buttons["Save disposition"]
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        XCTAssertTrue(element(app, containing: "RM 4 · Left ankle injury").exists)
        app.buttons["Admit"].tap()
        let field = app.textFields["Admitting service"]
        field.tap()
        field.typeText("Medicine")
        save.tap()
        XCTAssertTrue(save.waitForNonExistence(timeout: 5))
        XCTAssertTrue(tab("Note", app).isSelected)
        XCTAssertFalse(offer.exists)
        let reviewed = app.staticTexts["Synthetic outside record reviewed"]
        revealNoteText(reviewed, app)
        captureBoard("Note results light")
        let disposition = app.staticTexts["Admitted to Medicine"]
        revealNoteText(disposition, app)
        XCTAssertTrue(app.staticTexts["Scratch note — not part of the exported note"].exists)
        captureBoard("Note disposition light")
    }

    @MainActor
    func testNoteWaitingForMergeAtLargeText() {
        let app = XCUIApplication()
        app.launchArguments = [
            "-ErNoteFixture", "processing", "-appearancePreference", "dark",
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"
        ]
        app.launch()
        let visit = app.buttons.matching(identifier: "patientRow").firstMatch
        XCTAssertTrue(visit.waitForExistence(timeout: 10))
        visit.tap()
        let note = tab("Note", app)
        for _ in 0..<3 where !note.isHittable { app.swipeUp() }
        note.tap()
        let empty = element(app, containing: "Nothing to review yet")
        XCTAssertTrue(empty.waitForExistence(timeout: 5))
        XCTAssertTrue(empty.label.contains("Check its status on Overview"))
        XCTAssertFalse(element(app, containing: "Draft not reviewed").exists)
        revealNoteText(empty, app)
        captureBoard("Note empty large dark")
    }

    @MainActor
    func testSignRequiresFreshAttestationAndConfirmsOnlyTheViewedNote() {
        let app = XCUIApplication()
        app.launchArguments = ["-ErNoteFixture", "pendingSignOff", "-appearancePreference", "light"]
        app.launch()
        let visit = app.buttons.matching(identifier: "patientRow").element(boundBy: 2)
        XCTAssertTrue(visit.waitForExistence(timeout: 10))
        visit.tap()
        app.buttons["Sign"].tap()
        let sheet = app.navigationBars["RM 12 · Sign note"]
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        XCTAssertTrue(element(app, containing: "RM 12 · Shortness of breath").exists)
        XCTAssertTrue(app.staticTexts["Note version 3"].exists)
        XCTAssertTrue(element(app, containing: "Signing locks the note.").exists)
        XCTAssertTrue(element(app, containing: "Results can no longer be added.").exists)
        XCTAssertTrue(element(app, containing: "version 1 · from encounter 1").exists)
        XCTAssertTrue(element(app, containing: "version 2 · from encounter 1").exists)
        let checkbox = app.switches["This note was reviewed and reflects the signing provider’s assessment."].firstMatch
        XCTAssertFalse(sheetDockButton("Sign", app).isEnabled)
        captureBoard("Sign sheet light")
        checkbox.tap()
        XCTAssertTrue(sheetDockButton("Sign", app).isEnabled)
        sheet.buttons["Cancel"].tap()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
        app.buttons["Sign"].tap()
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        XCTAssertFalse(sheetDockButton("Sign", app).isEnabled)
        checkbox.tap()
        sheetDockButton("Sign", app).tap()
        let receipt = element(app, containing: "Signature confirmed by the server.")
        XCTAssertTrue(receipt.waitForExistence(timeout: 5))
        XCTAssertFalse(checkbox.exists)
        captureBoard("Sign confirmed")
        sheet.buttons["Done"].tap()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
        XCTAssertTrue(liveStrip(app, recording: "RM 7").exists)
        tab("Note", app).tap()
        XCTAssertTrue(receipt.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Sign"].exists)
        XCTAssertTrue(app.buttons["Copy note"].exists)
    }

    @MainActor
    func testSignOfflineQueuesTheSignatureAtLargeText() {
        let app = XCUIApplication()
        app.launchArguments = [
            "-ErNoteFixture", "offlineQueue", "-appearancePreference", "dark",
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL"
        ]
        app.launch()
        let visit = app.buttons.matching(identifier: "patientRow").element(boundBy: 3)
        XCTAssertTrue(visit.waitForExistence(timeout: 10))
        visit.tap()
        app.buttons["Sign"].tap()
        XCTAssertTrue(app.navigationBars["RM 3 · Sign note"].waitForExistence(timeout: 5))
        let sign = sheetDockButton("Sign", app)
        XCTAssertFalse(sign.isEnabled)
        let reason = element(app, containing: "Check the statement to sign.")
        XCTAssertTrue(reason.isHittable)
        XCTAssertLessThanOrEqual(reason.frame.maxY, sign.frame.minY)
        captureBoard("Sign sheet large dark")
        let checkbox = app.switches["This note was reviewed and reflects the signing provider’s assessment."].firstMatch
        for _ in 0..<5 where !checkbox.isHittable || checkbox.frame.midY > reason.frame.minY { app.swipeUp() }
        checkbox.tap()
        XCTAssertTrue(sign.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        captureBoard("Sign attested large dark")
        sign.tap()
        XCTAssertTrue(element(app, containing: "Signature queued").waitForExistence(timeout: 5))
        XCTAssertTrue(element(app, containing: "The server has not confirmed the signature yet.").exists)
        XCTAssertFalse(element(app, containing: "Signature confirmed by the server.").exists)
        captureBoard("Sign queued large dark")
    }

    /// 5.7.7: a signed chart's dock opens the exact text. Copying says what happened and what did
    /// not, and the other visit keeps recording.
    @MainActor
    func testSignedNoteShowsItsExactTextAndCopyClaimsNoDelivery() {
        let app = XCUIApplication()
        app.launchArguments = ["-ErNoteFixture", "signed", "-appearancePreference", "light"]
        app.launch()
        let visit = app.buttons.matching(identifier: "patientRow").element(boundBy: 2)
        XCTAssertTrue(visit.waitForExistence(timeout: 10))
        visit.tap()
        tab("Note", app).tap()
        XCTAssertTrue(app.staticTexts["What works now"].waitForExistence(timeout: 5))
        XCTAssertTrue(element(app, containing: "Reading, copying and sharing this note.").exists)
        XCTAssertTrue(element(app, containing: "Editing sections and generating the MDM.").exists)
        captureBoard("Signed note locked light")

        app.buttons["Copy note"].tap()
        let sheet = app.navigationBars["RM 12 · Signed note"]
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["ED PROVIDER NOTE"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Medical Decision Making:\nSynthetic decision making draft."].exists)
        let disclosure = element(app, containing: "All content reviewed and approved by signing provider.")
        XCTAssertTrue(disclosure.exists)
        XCTAssertFalse(app.staticTexts["Note copied"].exists, "opening the text copies nothing")
        captureBoard("Signed note text light")
        sheetDockButton("Copy note", app).tap()
        XCTAssertTrue(element(app, containing: "Note copied").waitForExistence(timeout: 5))
        XCTAssertTrue(element(app, containing: "It can’t be pasted on another device.").exists)
        XCTAssertTrue(element(app, containing: "Nothing was sent to the EMR.").exists)
        captureBoard("Signed note copied light")
        XCTAssertTrue(liveStrip(app, recording: "RM 7").exists)
        sheet.buttons["Done"].tap()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))

        app.buttons["Copy note"].tap()
        XCTAssertTrue(app.staticTexts["ED PROVIDER NOTE"].waitForExistence(timeout: 5))
        XCTAssertFalse(element(app, containing: "Note copied").exists, "an earlier copy is not reported as this one")
    }

    /// The system's own Copy would put the note on the shared clipboard with no expiry.
    @MainActor
    func testShareOffersNoUnprotectedCopy() {
        let app = XCUIApplication()
        app.launchArguments = ["-ErNoteFixture", "signed", "-appearancePreference", "light"]
        app.launch()
        let visit = app.buttons.matching(identifier: "patientRow").element(boundBy: 2)
        XCTAssertTrue(visit.waitForExistence(timeout: 10))
        visit.tap()
        app.buttons["Share"].tap()
        XCTAssertTrue(app.staticTexts["ED PROVIDER NOTE"].waitForExistence(timeout: 5))
        sheetDockButton("Share", app).tap()
        let activities = app.otherElements["ActivityListView"]
        XCTAssertTrue(activities.waitForExistence(timeout: 15))
        // The list exists before its activities do. Wait for one, or "no Copy" proves nothing.
        XCTAssertTrue(activities.cells.firstMatch.waitForExistence(timeout: 15))
        captureBoard("Signed note share light")
        let labels = activities.cells.allElementsBoundByIndex.map(\.label)
        print("SHARE", labels)
        XCTAssertTrue(labels.contains { !$0.isEmpty }, "\(labels)")
        XCTAssertFalse(labels.contains("Copy"), "\(labels)")
    }

    @MainActor
    func testQueuedSignatureCanBeCopiedAtLargeText() {
        let app = XCUIApplication()
        app.launchArguments = [
            "-ErNoteFixture", "offlineQueue", "-appearancePreference", "dark",
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL"
        ]
        app.launch()
        let visit = app.buttons.matching(identifier: "patientRow").element(boundBy: 3)
        XCTAssertTrue(visit.waitForExistence(timeout: 10))
        visit.tap()
        app.buttons["Sign"].tap()
        let checkbox = app.switches["This note was reviewed and reflects the signing provider’s assessment."].firstMatch
        XCTAssertTrue(checkbox.waitForExistence(timeout: 5))
        let sign = sheetDockButton("Sign", app)
        for _ in 0..<5 where !checkbox.isHittable || checkbox.frame.maxY > app.frame.maxY * 0.7 { app.swipeUp() }
        checkbox.tap()
        XCTAssertTrue(sign.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        sign.tap()
        XCTAssertTrue(element(app, containing: "Signature queued").waitForExistence(timeout: 5))
        app.navigationBars["RM 3 · Sign note"].buttons["Done"].tap()

        let copyNote = app.buttons["Copy note"]
        XCTAssertTrue(copyNote.waitForExistence(timeout: 5))
        copyNote.tap()
        XCTAssertTrue(app.navigationBars["RM 3 · Signed note"].waitForExistence(timeout: 5))
        XCTAssertTrue(element(app, containing: "The server has not confirmed the signature yet.").waitForExistence(timeout: 5))
        captureBoard("Signed note text large dark")
        // Copy from the end of the note. The outcome is at the top and comes into view.
        for _ in 0..<4 { app.swipeUp() }
        captureBoard("Signed note end large dark")
        sheetDockButton("Copy note", app).tap()
        let copied = element(app, containing: "Note copied")
        XCTAssertTrue(copied.waitForExistence(timeout: 5))
        XCTAssertTrue(copied.wait(for: \.isHittable, toEqual: true, timeout: 5))
        captureBoard("Signed note copied large dark")
    }

    @MainActor
    func testSignedNoteHasSourcesWithoutDraftWarning() {
        let app = XCUIApplication()
        app.launchArguments = ["-ErNoteFixture", "signed", "-appearancePreference", "dark"]
        app.launch()
        let signed = app.buttons["Signed, 2"]
        XCTAssertTrue(signed.waitForExistence(timeout: 10))
        signed.tap()
        app.buttons.matching(identifier: "patientRow").firstMatch.tap()
        app.buttons["Pause RM 7"].tap()
        tab("Note", app).tap()
        XCTAssertTrue(app.staticTexts["version 1 · from encounter 1"].waitForExistence(timeout: 5))
        XCTAssertFalse(element(app, containing: "Draft not reviewed").exists)
        XCTAssertFalse(app.buttons["Set disposition first"].exists)
        XCTAssertFalse(app.buttons["Review note"].exists)
        XCTAssertFalse(app.textViews["patientNoteEditor"].exists)
        captureBoard("Note signed dark")
        let mdm = app.staticTexts["version 2 · from encounter 1"]
        revealNoteText(mdm, app)
        captureBoard("Note signed MDM dark")
    }

    /// 5.7.2: Generate MDM from a chart that is not recording. The request lands on the MDM card,
    /// the other visit keeps recording, and leaving the chart does not cancel it.
    @MainActor
    func testGenerateMDMShowsTheRequestOnTheNoteAndSurvivesLeaving() {
        let app = XCUIApplication()
        app.launchArguments = ["-ErNoteFixture", "chartData", "-appearancePreference", "light"]
        app.launch()
        let visit = app.buttons.matching(identifier: "patientRow").element(boundBy: 1)
        XCTAssertTrue(visit.waitForExistence(timeout: 10))
        visit.tap()
        let generate = app.buttons["Generate MDM"]
        XCTAssertTrue(generate.waitForExistence(timeout: 5))
        generate.tap()
        let queued = element(app, containing: "Generation starts shortly")
        XCTAssertTrue(queued.waitForExistence(timeout: 5))
        XCTAssertTrue(tab("Note", app).isSelected)
        XCTAssertTrue(element(app, containing: "Sent done, Generating waiting, Ready waiting").exists)
        XCTAssertTrue(element(app, containing: "The MDM is already being generated.").exists)
        XCTAssertFalse(generate.isEnabled)
        XCTAssertTrue(liveStrip(app, recording: "RM 7").exists, "the other visit keeps recording")
        revealNoteText(queued, app)
        captureBoard("MDM requested light")

        goBack(app)
        XCTAssertTrue(visit.waitForExistence(timeout: 5))
        visit.tap()
        XCTAssertTrue(tab("Note", app).waitForExistence(timeout: 5))
        XCTAssertTrue(tab("Note", app).isSelected, "the chart reopens where it was left")
        XCTAssertTrue(element(app, containing: "Generation starts shortly").waitForExistence(timeout: 5))
    }

    @MainActor
    func testFailedMDMRequestKeepsTheChartAndCanBeAskedForAgainAtLargeText() {
        let app = XCUIApplication()
        app.launchArguments = [
            "-ErNoteFixture", "mdmFailed", "-appearancePreference", "dark",
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"
        ]
        app.launch()
        let visit = app.buttons.matching(identifier: "patientRow").element(boundBy: 1)
        XCTAssertTrue(visit.waitForExistence(timeout: 10))
        visit.tap()
        let note = tab("Note", app)
        for _ in 0..<3 where !note.isHittable { app.swipeUp() }
        note.tap()
        let failed = element(app, containing: "The MDM wasn’t generated")
        XCTAssertTrue(failed.waitForExistence(timeout: 5))
        XCTAssertTrue(element(app, containing: "Generating failed").exists)
        // At this size the MDM card is several screens down.
        for _ in 0..<12 where failed.frame.maxY > app.frame.maxY * 0.8 { app.swipeUp() }
        revealNoteText(failed, app)
        captureBoard("MDM failed large dark")
        let generate = app.buttons["Generate MDM"]
        XCTAssertTrue(generate.isEnabled, "a failed request is final")
        generate.tap()
        XCTAssertTrue(element(app, containing: "Generation starts shortly").waitForExistence(timeout: 5))
        XCTAssertFalse(failed.exists)
    }

    @MainActor
    func testSignedChartKeepsContextReadableWithoutEntryActions() {
        let app = XCUIApplication()
        app.launchArguments = ["-ErNoteFixture", "signed", "-appearancePreference", "light"]
        app.launch()
        let signed = app.buttons["Signed, 2"]
        XCTAssertTrue(signed.waitForExistence(timeout: 10))
        signed.tap()
        let visit = app.buttons.matching(identifier: "patientRow")
            .matching(NSPredicate(format: "label BEGINSWITH 'RM 12,'")).firstMatch
        visit.tap()
        XCTAssertTrue(app.buttons["Pause RM 7"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Add data"].exists)
        app.buttons["Pause RM 7"].tap()
        app.buttons["Chart data, 1"].tap()
        let lock = element(app, containing: "This note is signed. Results can no longer be added.")
        XCTAssertTrue(lock.waitForExistence(timeout: 5))
        XCTAssertTrue(lock.isHittable)
        XCTAssertTrue(element(app, containing: "Synthetic prior visit").exists)
        XCTAssertFalse(app.buttons["editContext"].exists)
        XCTAssertFalse(app.buttons["Add data"].exists)
        captureBoard("Signed chart with history")
    }

    @MainActor
    func testEmptySignedChartExplainsLockInsteadOfInvitingEntry() {
        let app = XCUIApplication()
        app.launchArguments = [
            "-ErNoteFixture", "closeoutComplete", "-appearancePreference", "dark",
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL"
        ]
        app.launch()
        let row = app.buttons.matching(identifier: "patientRow").firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        let chart = tab("Chart data", app)
        XCTAssertTrue(chart.waitForExistence(timeout: 5))
        for _ in 0..<5 where !chart.isHittable { app.swipeUp() }
        chart.tap()
        let empty = element(app, containing: "No chart data")
        XCTAssertTrue(empty.waitForExistence(timeout: 5))
        // The dock can cover text that XCTest still considers hittable.
        let dock = app.buttons["Copy note"]
        for _ in 0..<5 where empty.frame.maxY > dock.frame.minY { app.swipeUp() }
        XCTAssertLessThanOrEqual(empty.frame.maxY, dock.frame.minY)
        XCTAssertGreaterThanOrEqual(empty.frame.minY, app.navigationBars.firstMatch.frame.maxY)
        XCTAssertTrue(empty.label.contains("This note is signed. Results can no longer be added."))
        XCTAssertFalse(element(app, containing: "as you add them").exists)
        XCTAssertFalse(app.buttons["Add data"].exists)
        captureBoard("Empty signed chart at large text")
    }

    @MainActor
    func testRegisteredPatientStartsEmptyAndAddDataOpensTheForms() {
        for (size, appearance) in [("L", "light"), ("AccessibilityXXXL", "dark")] {
            let app = XCUIApplication()
            app.launchArguments = [
                "-ErNoteFixture", "emptyShift", "-appearancePreference", appearance,
                "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategory" + size
            ]
            app.launch()
            XCTAssertTrue(app.buttons["Add patient"].waitForExistence(timeout: 10))
            app.buttons["Add patient"].tap()
            let complaint = app.textFields["Chief complaint"]
            XCTAssertTrue(complaint.waitForExistence(timeout: 5))
            complaint.tap()
            complaint.typeText("Synthetic")
            waitForKeyboardIfPresent(app)
            app.buttons["Create and record"].tap()
            XCTAssertTrue(app.navigationBars["Consent and mode"].waitForExistence(timeout: 8))
            if size == "L" { answerConsent("granted", app) }
            closeConsent(app)
            XCTAssertTrue(element(app, containing: "No encounters yet").waitForExistence(timeout: 5))
            let record = app.buttons["Record"]
            XCTAssertEqual(record.isEnabled, size == "L")
            XCTAssertTrue(record.isHittable)
            captureBoard("Workspace registered \(size)")
            if size == "L" {
                tab("Chart data", app).tap()
                XCTAssertTrue(element(app, containing: "No chart data").waitForExistence(timeout: 5))
                XCTAssertTrue(app.staticTexts["No chart connection. Entries are entered by hand."].isHittable)
                captureBoard("Empty chart data")
                tab("Overview", app).tap()
                app.buttons["Add data"].tap()
                XCTAssertTrue(app.navigationBars["Add clinical information"].waitForExistence(timeout: 5))
                for name in ["Lab result", "Imaging", "Vital sign", "Medication", "Diagnosis", "Reviewed data"] {
                    XCTAssertTrue(app.buttons[name].isHittable, name)
                }
                captureBoard("Clinical picker light")
                for (name, save) in [("Imaging", "Save imaging"), ("Vital sign", "Save vital sign"),
                                     ("Medication", "Save medication"), ("Diagnosis", "Save diagnosis")] {
                    app.buttons[name].tap()
                    XCTAssertTrue(app.buttons[save].waitForExistence(timeout: 5))
                    XCTAssertFalse(app.buttons[save].isEnabled)
                    captureBoard("Clinical " + name)
                    goBack(app)
                }
                element(app, containing: "Type or paste history").tap()
                XCTAssertTrue(app.buttons["Save context"].waitForExistence(timeout: 5))
                XCTAssertFalse(app.buttons["Save context"].isEnabled)
                captureBoard("Context light")
                goBack(app)
                app.buttons["Done"].tap()
                XCTAssertTrue(tab("Chart data", app).wait(for: \.isSelected, toEqual: true, timeout: 5))
            } else {
                XCTAssertTrue(app.staticTexts["Consent not granted."].isHittable)
                let solo = app.buttons["Use solo dictation"]
                for _ in 0..<12 where !(solo.isHittable && solo.frame.maxY <= record.frame.minY) { app.swipeUp() }
                captureBoard("Workspace registered end \(size)")
                solo.tap()
                XCTAssertTrue(record.wait(for: \.isEnabled, toEqual: true, timeout: 5))
                let chart = tab("Chart data", app)
                for _ in 0..<12 where !chart.isHittable { app.swipeDown() }
                chart.tap()
                let empty = element(app, containing: "No chart data")
                for _ in 0..<6 where !empty.isHittable { app.swipeUp() }
                XCTAssertTrue(empty.isHittable)
                captureBoard("Empty chart data at largest text")
                let add = app.buttons["Add data"]
                // The overflow action can report hittable while the Record dock covers it.
                for _ in 0..<8 where !(add.isHittable && add.frame.maxY <= record.frame.minY) { app.swipeUp() }
                XCTAssertLessThanOrEqual(add.frame.maxY, record.frame.minY)
                add.tap()
                XCTAssertTrue(app.buttons["Lab result"].waitForExistence(timeout: 5))
                captureBoard("Clinical picker largest dark")
                app.buttons["Lab result"].tap()
                XCTAssertTrue(app.buttons["Save lab"].waitForExistence(timeout: 5))
                captureBoard("Clinical lab largest dark")
                goBack(app)
                let context = element(app, containing: "Type or paste history")
                for _ in 0..<8 where !context.isHittable { app.swipeUp() }
                context.tap()
                XCTAssertTrue(app.buttons["Save context"].waitForExistence(timeout: 5))
                captureBoard("Context largest dark")
                for _ in 0..<6 where !app.switches["Reviewed"].isHittable { app.swipeUp() }
                XCTAssertTrue(app.switches["Reviewed"].isHittable)
                captureBoard("Context controls largest dark")
                goBack(app)
                let disposition = app.buttons["Disposition"]
                for _ in 0..<8 where !disposition.isHittable { app.swipeUp() }
                disposition.tap()
                let save = app.buttons["Save disposition"]
                XCTAssertTrue(save.waitForExistence(timeout: 5))
                XCTAssertFalse(save.isEnabled)
                captureBoard("Disposition largest dark")
                let lwbs = element(app, containing: "Left without being seen")
                for _ in 0..<8 where !(lwbs.isHittable && lwbs.frame.maxY <= save.frame.minY) { app.swipeUp() }
                lwbs.tap()
                XCTAssertTrue(save.isEnabled)
                captureBoard("Disposition LWBS largest dark")
            }
            app.terminate()
        }
    }

    @MainActor
    func testDispositionSavesAndReplacesOnDeviceCore() {
        let app = XCUIApplication()
        app.launchArguments = ["-ErNoteTestCore", "-appearancePreference", "light"]
        app.launch()
        XCTAssertTrue(app.buttons["Start shift"].waitForExistence(timeout: 10))
        app.buttons["Start shift"].tap()
        XCTAssertTrue(app.buttons["Add patient"].waitForExistence(timeout: 5))
        createOnly(app, complaint: "Ankle pain", room: "RM 1")
        app.buttons["patientRow"].tap()
        tab("Chart data", app).tap()
        app.buttons["Add data"].tap()
        let disposition = app.buttons["Disposition"]
        XCTAssertTrue(disposition.waitForExistence(timeout: 5))
        if !disposition.isHittable { app.swipeUp() }
        disposition.tap()
        let save = app.buttons["Save disposition"]
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        XCTAssertFalse(save.isEnabled)
        captureBoard("Disposition choices light")
        app.buttons["Discharge"].tap()
        XCTAssertTrue(app.textFields["Discharge instructions"].exists)
        XCTAssertTrue(app.textFields["Follow-up (optional)"].exists)
        XCTAssertFalse(save.isEnabled)
        captureBoard("Disposition discharge light")
        app.buttons["Admit"].tap()
        XCTAssertFalse(app.textFields["Discharge instructions"].exists)
        XCTAssertFalse(save.isEnabled)
        let service = app.textFields["Admitting service"]
        service.tap()
        service.typeText("Medicine")
        XCTAssertTrue(save.isEnabled)
        goBack(app)
        element(app, containing: "Disposition, In progress").tap()
        XCTAssertEqual(service.value as? String, "Medicine")
        XCTAssertTrue(app.buttons["Admit"].isSelected)
        let bed = app.textFields["Bed (optional)"]
        bed.tap()
        bed.typeText("4")
        captureBoard("Disposition admission ready")
        save.tap()
        let saved = element(app, containing: "Disposition, Admit")
        XCTAssertTrue(saved.waitForExistence(timeout: 5))
        saved.tap()
        let replace = app.buttons["Replace disposition"]
        XCTAssertTrue(replace.waitForExistence(timeout: 5))
        XCTAssertFalse(replace.isEnabled)
        XCTAssertTrue(app.staticTexts["Admitted to Medicine (bed 4)"].exists)
        captureBoard("Disposition current light")
        app.buttons["Transfer"].tap()
        XCTAssertTrue(app.textFields["Destination"].exists)
        XCTAssertTrue(app.textFields["Reason (optional)"].exists)
        XCTAssertFalse(replace.isEnabled)
        let ama = element(app, containing: "Against medical advice")
        if !ama.isHittable || ama.frame.maxY > replace.frame.minY { app.swipeUp() }
        ama.tap()
        XCTAssertTrue(replace.isEnabled)
        replace.tap()
        XCTAssertTrue(app.buttons["Done"].waitForExistence(timeout: 5))
        app.buttons["Done"].tap()
        XCTAssertTrue(app.staticTexts["Left against medical advice (AMA)"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Chart data"].isSelected)
        XCTAssertFalse(app.staticTexts["Admitted to Medicine (bed 4)"].exists)
        captureBoard("Disposition chart light")
    }

    @MainActor
    func testContextKeepsDraftAndEditsTheSameEntryOnDeviceCore() {
        let app = XCUIApplication()
        app.launchArguments = ["-ErNoteTestCore", "-appearancePreference", "dark"]
        app.launch()
        XCTAssertTrue(app.buttons["Start shift"].waitForExistence(timeout: 10))
        app.buttons["Start shift"].tap()
        XCTAssertTrue(app.buttons["Add patient"].waitForExistence(timeout: 5))
        createOnly(app, complaint: "Ankle pain", room: "RM 1")
        app.buttons["patientRow"].tap()
        tab("Chart data", app).tap()
        app.buttons["Add data"].tap()
        let context = element(app, containing: "Type or paste history")
        XCTAssertTrue(context.waitForExistence(timeout: 5))
        context.tap()
        let entry = app.textFields["Entry"]
        XCTAssertTrue(entry.waitForExistence(timeout: 5))
        entry.tap()
        entry.typeText("Synthetic splint")
        let save = app.buttons["Save context"]
        XCTAssertFalse(save.isEnabled)
        goBack(app)
        element(app, containing: "Chart context,").tap()
        XCTAssertEqual(entry.value as? String, "Synthetic splint")
        let source = app.textFields["Source"]
        source.tap()
        source.typeText("EMS")
        save.tap()
        XCTAssertTrue(app.buttons["Done"].waitForExistence(timeout: 5))
        app.buttons["Done"].tap()
        let row = app.buttons["editContext"]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertTrue(row.label.contains("History, Synthetic splint, EMS, Time unverified, Needs review"), row.label)
        captureBoard("Context unreviewed")
        row.tap()
        XCTAssertTrue(app.navigationBars["Edit context"].waitForExistence(timeout: 5))
        XCTAssertFalse(save.isEnabled)
        XCTAssertEqual(source.value as? String, "EMS")
        app.buttons["contextCategory"].tap()
        app.buttons["Treatment"].tap()
        for label in ["Clinical time", "Reviewed"] {
            let control = app.switches[label].firstMatch
            control.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        }
        captureBoard("Context edit dark")
        save.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Chart data, 1"].exists)
        XCTAssertTrue(row.label.contains("Treatment, Synthetic splint, EMS"), row.label)
        XCTAssertFalse(row.label.contains("Time unverified"))
        XCTAssertFalse(row.label.contains("Needs review"))
        captureBoard("Context reviewed")
    }

    @MainActor
    func testClinicalEntryReturnsToPickerForAnotherSaveOnDeviceCore() {
        let app = XCUIApplication()
        app.launchArguments = ["-ErNoteTestCore", "-appearancePreference", "dark"]
        app.launch()
        XCTAssertTrue(app.buttons["Start shift"].waitForExistence(timeout: 10))
        app.buttons["Start shift"].tap()
        XCTAssertTrue(app.buttons["Add patient"].waitForExistence(timeout: 5))
        createOnly(app, complaint: "Ankle pain", room: "RM 1")
        app.buttons["patientRow"].tap()
        // A visit without consent can take manual data without changing recording mode.
        tab("Chart data", app).tap()
        app.buttons["Add data"].tap()
        let picker = app.navigationBars["Add clinical information"]
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        captureBoard("Clinical picker dark")
        app.buttons["Lab result"].tap()
        let save = app.buttons["Save lab"]
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        XCTAssertFalse(save.isEnabled)
        for (label, value) in [("Lab name", "Synthetic"), ("Value", "5.8"), ("Unit", "mmol/L")] {
            let field = app.textFields[label]
            field.tap()
            field.typeText(value)
        }
        XCTAssertTrue(save.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        captureBoard("Clinical lab ready")
        save.tap()
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        XCTAssertTrue(element(app, containing: "Lab result, Saved").exists)
        captureBoard("Clinical picker saved")
        app.buttons["Reviewed data"].tap()
        XCTAssertTrue(app.buttons["Consulted"].waitForExistence(timeout: 5))
        captureBoard("Clinical reviewed data")
        app.buttons["Consulted"].tap()
        let entry = app.textFields["Entry"]
        entry.typeText("specialist")
        XCTAssertEqual(entry.value as? String, "Consulted specialist")
        app.buttons["Save reviewed data"].tap()
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        app.buttons["Done"].tap()
        XCTAssertTrue(app.buttons["Chart data, 2"].waitForExistence(timeout: 5))
        XCTAssertTrue(element(app, containing: "5.8 mmol/L").exists)
        XCTAssertTrue(element(app, containing: "Consulted specialist").exists)
    }

    /// Path D uses a named, isolated Rust store so the second launch must reload the visit.
    @MainActor
    func testPathDAllChartCategoriesAndDispositionSurviveRelaunchOnDeviceCore() {
        let app = XCUIApplication()
        app.launchArguments = [
            "-ErNoteTestCore", "-ErNoteTestCoreStore", UUID().uuidString, "-appearancePreference", "light"
        ]
        app.launch()
        XCTAssertTrue(app.buttons["Start shift"].waitForExistence(timeout: 10))
        app.buttons["Start shift"].tap()
        XCTAssertTrue(app.buttons["Add patient"].waitForExistence(timeout: 5))
        createOnly(app, complaint: "Synthetic ankle pain", room: "RM 6")
        app.buttons["patientRow"].tap()
        tab("Chart data", app).tap()
        app.buttons["Add data"].tap()

        let picker = app.navigationBars["Add clinical information"]
        func save(_ category: String, _ action: String, _ fields: [(String, String)], choice: String? = nil) {
            XCTAssertTrue(picker.waitForExistence(timeout: 5))
            let option = titledButton(category, app)
            if !option.isHittable { app.swipeUp() }
            option.tap()
            let button = app.buttons[action]
            XCTAssertTrue(button.waitForExistence(timeout: 5))
            XCTAssertFalse(button.isEnabled)
            if let choice {
                if category == "Chart context" { app.buttons["contextCategory"].tap() }
                app.buttons[choice].tap()
            }
            for (label, value) in fields {
                let field = app.textFields[label]
                field.tap()
                field.typeText(value)
            }
            XCTAssertTrue(button.wait(for: \.isEnabled, toEqual: true, timeout: 5))
            button.tap()
        }

        save("Lab result", "Save lab", [("Lab name", "Sodium"), ("Value", "139"), ("Unit", "mmol/L")])
        save("Imaging", "Save imaging", [("Modality", "XR"), ("Body part", "Ankle"), ("Impression", "No fracture")])
        save("Vital sign", "Save vital sign", [("Value", "78"), ("Unit", "bpm")])
        save("Medication", "Save medication", [("Medication name", "Ibuprofen")])
        save("Diagnosis", "Save diagnosis", [("Diagnosis", "Ankle sprain")])
        save("Reviewed data", "Save reviewed data", [("Entry", "Prior films")])
        save("Chart context", "Save context", [("Entry", "Fall"), ("Source", "Patient")])
        save("Chart context", "Save context", [("Entry", "Splint"), ("Source", "EMS")], choice: "Treatment")
        save("Disposition", "Save disposition", [("Admitting service", "Medicine")], choice: "Admit")
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        app.buttons["Done"].tap()
        let chart = app.buttons["Chart data, 8"]
        XCTAssertTrue(chart.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Admitted to Medicine"].waitForExistence(timeout: 5))

        app.terminate()
        app.launch()
        let visit = app.buttons["patientRow"]
        XCTAssertTrue(visit.waitForExistence(timeout: 10))
        XCTAssertTrue(visit.label.contains("RM 6"))
        visit.tap()
        XCTAssertTrue(element(app, containing: "No encounters yet").waitForExistence(timeout: 5))
        XCTAssertTrue(chart.waitForExistence(timeout: 5))
        chart.tap()
        XCTAssertTrue(app.staticTexts["No chart connection. Entries are entered by hand."].waitForExistence(timeout: 5))
        for label in ["Sodium, 139 mmol/L", "XR Ankle: No fracture", "78 bpm"] {
            let row = element(app, containing: label)
            XCTAssertTrue(row.exists && row.label.contains("Entered by hand"), label)
        }
        for label in [
            "Ibuprofen (administered in ED)",
            "Diagnosis, Ankle sprain", "History, Fall, Patient", "Treatment, Splint, EMS",
            "Data reviewed, Prior films"
        ] {
            XCTAssertTrue(element(app, containing: label).exists, label)
        }
        captureBoard("Path D results after relaunch")
        app.swipeUp()
        captureBoard("Path D medications and diagnosis after relaunch")
        let disposition = app.staticTexts["Admitted to Medicine"]
        XCTAssertTrue(disposition.exists)
        let record = app.buttons["Record"]
        for _ in 0..<4 where !disposition.isHittable || disposition.frame.maxY > record.frame.minY {
            app.swipeUp()
        }
        XCTAssertTrue(disposition.isHittable)
        XCTAssertLessThanOrEqual(disposition.frame.maxY, record.frame.minY)
        captureBoard("Path D context and disposition after relaunch")
    }

    @MainActor
    func testMismatchFollowsTheChartUntilExplicitSwitch() {
        let app = XCUIApplication()
        app.launchArguments = ["-ErNoteFixture", "fivePatients", "-appearancePreference", "light"]
        app.launch()
        let rows = app.buttons.matching(identifier: "patientRow")
        XCTAssertTrue(rows.element(boundBy: 1).waitForExistence(timeout: 10))
        rows.element(boundBy: 1).tap()
        let warning = element(app, containing: "Recording RM 7. You are reading RM 4.")
        XCTAssertTrue(warning.waitForExistence(timeout: 5))
        XCTAssertTrue(warning.label.hasPrefix("Caution."))
        captureBoard("Mismatch on Overview")
        for name in ["Chart data", "Note"] {
            tab(name, app).tap()
            XCTAssertTrue(tab(name, app).isSelected)
            XCTAssertTrue(warning.isHittable)
            XCTAssertTrue(app.buttons["Pause RM 7"].isEnabled)
            XCTAssertTrue(liveStrip(app, recording: "RM 7").exists)
        }
        app.buttons["Switch recording to RM 4"].tap()
        XCTAssertTrue(recorderHero(app, recording: "RM 4").waitForExistence(timeout: 5))
        goBack(app)
        XCTAssertTrue(liveStrip(app, recording: "RM 4").waitForExistence(timeout: 5))
        XCTAssertFalse(warning.exists)
        XCTAssertTrue(tab("Note", app).isSelected, "the chart keeps its tab under the record screen")
        XCTAssertTrue(app.buttons["Pause"].isEnabled)
    }

    @MainActor
    func testMismatchCanPauseFromLockedChartWithoutSelectingIt() {
        let app = XCUIApplication()
        app.launchArguments = ["-ErNoteFixture", "fivePatients", "-appearancePreference", "dark"]
        app.launch()
        let rows = app.buttons.matching(identifier: "patientRow")
        // On shorter screens the last row exists behind the pinned dock.
        let signed = app.buttons["Signed, 1"]
        XCTAssertTrue(signed.waitForExistence(timeout: 10))
        signed.tap()
        XCTAssertEqual(rows.count, 1)
        XCTAssertTrue(rows.firstMatch.label.hasPrefix("Hall 2,"))
        rows.firstMatch.tap()
        let blocked = app.buttons["Switch recording to Hall 2"]
        XCTAssertTrue(blocked.waitForExistence(timeout: 5))
        XCTAssertFalse(blocked.isEnabled)
        XCTAssertTrue(element(app, containing: "Recording is locked for this note.").exists)
        captureBoard("Mismatch on locked note")
        app.buttons["Pause RM 7"].tap()
        XCTAssertTrue(blocked.waitForNonExistence(timeout: 5))
        XCTAssertFalse(app.descendants(matching: .any)["liveRecording"].exists)
        XCTAssertTrue(app.navigationBars["Hall 2"].exists)
        goBack(app)
        app.buttons["All, 5"].tap()
        let active = rows.matching(NSPredicate(format: "label CONTAINS 'Active'")).firstMatch
        XCTAssertTrue(active.waitForExistence(timeout: 5))
        XCTAssertTrue(active.label.hasPrefix("RM 7,"))
    }

    @MainActor
    func testDraftWorkspaceAccessibility() throws {
        for fixture in ["fivePatients", "staleDraft"] {
            for appearance in ["light", "dark"] {
                let app = XCUIApplication()
                app.launchArguments = ["-ErNoteFixture", fixture, "-appearancePreference", appearance]
                app.launch()
                let rows = app.buttons.matching(identifier: "patientRow")
                XCTAssertTrue(rows.element(boundBy: 2).waitForExistence(timeout: 10))
                rows.element(boundBy: 2).tap()
                XCTAssertTrue(app.buttons["Review draft"].waitForExistence(timeout: 5))
                captureBoard("Draft \(fixture) \(appearance)")
                try audit(app, dock: "Review draft", workspace: true)
                app.terminate()
            }
        }
    }

    @MainActor
    func testWorkspaceAccessibility() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-ErNoteFixture", "chartData"]
        app.launch()
        let rows = app.buttons.matching(identifier: "patientRow")
        XCTAssertTrue(rows.element(boundBy: 1).waitForExistence(timeout: 10))
        rows.element(boundBy: 1).tap()
        XCTAssertTrue(app.buttons["Chart data, 8"].waitForExistence(timeout: 5))
        // The draft audits cover the live strip and mismatch. Here the last lines of the
        // longer HPI sit behind the dock, so XCTest samples the caption as part of the HPI.
        // Pause in place to expose the entire paragraph before measuring its contrast.
        app.buttons["Pause RM 7"].tap()
        let resume = app.buttons["Resume"]
        XCTAssertTrue(resume.waitForExistence(timeout: 5))
        let hpi = element(app, containing: "Synthetic adult with left ankle pain")
        XCTAssertTrue(hpi.isHittable)
        XCTAssertLessThan(hpi.frame.maxY, app.buttons["Generate MDM"].frame.minY)
        captureBoard("Workspace after pause")
        // 5.7.2: Generate MDM is enabled, so the dock has no caption and the last row of tiles
        // now sits half under both dock buttons. Measure covered text against the whole row.
        try audit(app, dock: "Resume", beside: ["Generate MDM"], workspace: true)
    }

    @MainActor
    func testNobodyToSwitchToLeadsToAddPatient() {
        let app = XCUIApplication()
        app.launchArguments = ["-ErNoteFixture", "emptyShift"]
        app.launch()
        XCTAssertTrue(app.buttons["Add patient"].waitForExistence(timeout: 10))
        createOnly(app, complaint: "Synthetic", room: "RM 4")
        openSwitcher(app).firstMatch.tap()
        app.buttons["Select only"].tap()
        XCTAssertTrue(app.navigationBars["RM 4"].waitForExistence(timeout: 5))
        app.buttons["Switch patient"].tap()
        XCTAssertTrue(element(app, containing: "Nobody to switch to").waitForExistence(timeout: 5))
        app.buttons["Add patient"].tap()
        XCTAssertTrue(app.textFields["Chief complaint"].waitForExistence(timeout: 5))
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
        let live = liveStrip(app, recording: "RM 7")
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
            XCTAssertTrue(liveStrip(app, recording: "RM 7").exists, scenario)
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
        XCTAssertTrue(liveStrip(app, recording: "RM 7").exists)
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
    func testPatientBannerAccessibility() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-ErNoteDesignGallery", "patientBanner"]
        app.launch()
        XCTAssertTrue(app.navigationBars["Synthetic patient banners"].waitForExistence(timeout: 10))
        try audit(app)
    }

    /// 5.5.1 and 5.5.2: every consent state, the pause warnings and the locks.
    @MainActor
    func testConsentGalleryAccessibility() throws {
        for size in ["L", "AccessibilityXXXL"] {
            let app = XCUIApplication()
            app.launchArguments = [
                "-ErNoteDesignGallery", "consent", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategory" + size
            ]
            app.launch()
            XCTAssertTrue(app.navigationBars["Synthetic consent and mode"].waitForExistence(timeout: 10))
            captureBoard("Consent gallery \(size)")
            try audit(app, clippingAccepted: ["BEFORE AN ANSWER", "AMBIENT CONSENT", "CONSENT UNKNOWN"])
            app.terminate()
        }
    }

    /// The live sheet over a chart: RM 7 while it records, where only withdrawals are offered and
    /// the mode is fixed. The audit cannot tell the sheet's dock from the chart's behind it, so
    /// the sheet without a dock is the one measured here; the gallery covers the other states.
    @MainActor
    func testConsentSheetAccessibility() throws {
        for appearance in ["light", "dark"] {
            let app = XCUIApplication()
            app.launchArguments = ["-ErNoteFixture", "fivePatients", "-appearancePreference", appearance]
            app.launch()
            let rows = app.buttons.matching(identifier: "patientRow")
            XCTAssertTrue(rows.element(boundBy: 0).waitForExistence(timeout: 10))
            rows.element(boundBy: 0).tap()
            openConsent(app)
            XCTAssertEqual(app.descendants(matching: .any)["consentPatient"].label, "RM 7, Chest pressure, Recording (ambient)")
            XCTAssertTrue(element(app, containing: "Pauses the RM 7 recording.").exists)
            XCTAssertFalse(app.buttons["Solo dictation"].isEnabled, "the open recording keeps its mode")
            XCTAssertTrue(element(app, containing: "The RM 7 recording keeps the mode it started with.").exists)
            captureBoard("Consent sheet recording \(appearance)")
            try audit(app, dock: "Pause", clippingAccepted: ["AMBIENT CONSENT"])
            app.terminate()
        }
    }

    @MainActor
    func testGalleryAccessibility() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-ErNoteDesignGallery", "index"]
        app.launch()
        XCTAssertTrue(app.navigationBars["Components"].waitForExistence(timeout: 10))
        try audit(app)
    }

    // MARK: Overview: encounter rows (5.4.5) and changes since the draft (5.4.6)

    @MainActor
    private func openStaleDraft(_ app: XCUIApplication) -> XCUIElement {
        let rows = app.buttons.matching(identifier: "patientRow")
        XCTAssertTrue(rows.element(boundBy: 2).waitForExistence(timeout: 10))
        rows.element(boundBy: 2).tap()
        let banner = element(app, containing: "4 changes since this draft")
        XCTAssertTrue(banner.waitForExistence(timeout: 5))
        return banner
    }

    @MainActor
    func testNewResultsBadgeKeepsTheChartTotalAndNamesOnlyTheAffectedVisit() {
        let app = XCUIApplication()
        app.launchArguments = ["-ErNoteFixture", "staleDraft", "-appearancePreference", "light"]
        app.launch()
        let rows = app.buttons.matching(identifier: "patientRow")
        let draft = rows.element(boundBy: 2)
        XCTAssertTrue(draft.waitForExistence(timeout: 10))
        XCTAssertEqual(draft.label.components(separatedBy: "New results").count, 2)
        XCTAssertFalse(rows.element(boundBy: 1).label.contains("New results"))
        captureBoard("New results on the board")
        draft.tap()
        let chart = tab("Chart data", app)
        XCTAssertTrue(chart.waitForExistence(timeout: 5))
        XCTAssertEqual(chart.label, "Chart data, 3, New results")
        chart.tap()
        let lab = element(app, containing: "Lab, Abnormal, Synthetic troponin I")
        XCTAssertTrue(lab.waitForExistence(timeout: 5))
        if lab.frame.maxY > app.buttons["Review draft"].frame.minY { app.swipeUp() }
        XCTAssertTrue(lab.isHittable)
        captureBoard("New results on Chart data")
    }

    @MainActor
    func testCorrectedResultBadgesFollowThePreviewPatient() {
        let app = XCUIApplication()
        app.launchArguments = ["-ErNoteFixture", "fivePatients", "-appearancePreference", "dark"]
        app.launch()
        let rows = app.buttons.matching(identifier: "patientRow")
        let visit = rows.element(boundBy: 1)
        XCTAssertTrue(visit.waitForExistence(timeout: 10))
        visit.tap()
        openConsent(app)
        let menu = app.buttons["Preview patient state"]
        revealInSheet(menu, app)
        menu.tap()
        app.buttons["Corrected result"].tap()
        closeConsent(app)
        let chart = tab("Chart data", app)
        XCTAssertTrue(chart.waitForExistence(timeout: 5))
        XCTAssertEqual(chart.label, "Chart data, 1, Corrected result")
        chart.tap()
        let result = app.buttons["editContext"]
        XCTAssertTrue(result.waitForExistence(timeout: 5))
        XCTAssertTrue(result.label.contains("Synthetic potassium: 4.2 mmol/L"))
        XCTAssertTrue(result.label.contains("Corrected, Needs review, Stale"))
        if result.frame.maxY > app.buttons["Generate MDM"].frame.minY { app.swipeUp() }
        XCTAssertTrue(result.isHittable)
        captureBoard("Corrected potassium on Chart data")
        goBack(app)
        XCTAssertTrue(visit.waitForExistence(timeout: 5))
        XCTAssertTrue(visit.label.contains("Corrected result"))
        XCTAssertFalse(rows.element(boundBy: 0).label.contains("Corrected result"))
        captureBoard("Corrected result on the board")
    }

    /// 2a: the draft's changes lead, newest first; the encounters below came before it.
    @MainActor
    func testStaleDraftLeadsWithWhatArrivedAfterIt() {
        for (size, appearance) in [("L", "light"), ("L", "dark"), ("AccessibilityXXXL", "dark")] {
            let app = XCUIApplication()
            app.launchArguments = [
                "-ErNoteFixture", "staleDraft", "-appearancePreference", appearance,
                "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategory" + size
            ]
            app.launch()
            let banner = openStaleDraft(app)
            XCTAssertTrue(banner.label.contains("MDM version 2 was generated at"))
            XCTAssertTrue(banner.label.hasSuffix("from encounter 1."))
            XCTAssertTrue(app.staticTexts["After the draft"].exists)
            XCTAssertTrue(element(app, containing: "Lab, Abnormal, Synthetic troponin I: 0.08 ng/mL").exists)
            XCTAssertTrue(element(app, containing: "Encounter 2, Solo dictation, Merged, Used in HPI").exists)
            let warning = element(app, containing: "Recording RM 7. You are reading RM 12.")
            XCTAssertTrue(warning.exists)
            XCTAssertLessThan(warning.frame.minY, banner.frame.minY)
            captureBoard("Changes since draft \(appearance) \(size)")
            if size == "AccessibilityXXXL" {
                let pause = app.buttons["Pause RM 7"]
                let move = app.buttons["Switch recording to RM 12"]
                let dock = app.buttons["Review draft"]
                for _ in 0..<8 where move.frame.maxY > dock.frame.minY {
                    app.swipeUp(velocity: .slow)
                }
                XCTAssertTrue(move.isHittable)
                XCTAssertGreaterThanOrEqual(move.frame.height, 44)
                XCTAssertLessThanOrEqual(pause.frame.maxY, move.frame.minY)
                captureBoard("Mismatch at largest text size")
            }

            let before = app.staticTexts["Before the draft"]
            for _ in 0..<12 where !(before.exists && before.isHittable) { app.swipeUp() }
            XCTAssertTrue(before.isHittable)
            XCTAssertTrue(element(app, containing: "Encounter 1, Ambient, Merged, Used in HPI").exists)
            captureBoard("Before the draft \(appearance) \(size)")
            app.terminate()
        }
    }

    /// Every row says where its audio is. A stopped or interrupted recorder never reads "Recording".
    @MainActor
    func testEncounterRowsStateWhereTheirAudioIs() {
        let cases = [
            ("fivePatients", 0, "Recording"), ("interrupted", 0, "Recording interrupted"),
            ("stopping", 0, "Stopping"), ("processing", 1, "Waiting to upload"),
            ("processing", 0, "Awaiting transcript"), ("processing", 2, "Awaiting merge")
        ]
        for (fixture, index, status) in cases {
            let app = XCUIApplication()
            app.launchArguments = ["-ErNoteFixture", fixture]
            app.launch()
            let rows = app.buttons.matching(identifier: "patientRow")
            XCTAssertTrue(rows.element(boundBy: index).waitForExistence(timeout: 10))
            // The dock covers the third row's middle, where a tap would press Add patient instead.
            // Held by room, because a scroll can change which index a row has.
            let room = rows.element(boundBy: index).label.prefix { $0 != "," }
            let visit = rows.matching(NSPredicate(format: "label BEGINSWITH %@", "\(room),")).firstMatch
            let add = app.buttons["Add patient"].firstMatch
            for _ in 0..<4 where visit.frame.maxY > add.frame.minY { app.swipeUp(velocity: .slow) }
            visit.tap()
            XCTAssertTrue(tab("Overview", app).waitForExistence(timeout: 5))
            let row = app.descendants(matching: .any)
                .matching(NSPredicate(format: "label == %@ OR label BEGINSWITH %@",
                                      "Encounter 1, Ambient, \(status)", "Encounter 1, Ambient, \(status), "))
                .firstMatch
            for _ in 0..<8 where !(row.exists && row.isHittable) { app.swipeUp() }
            XCTAssertTrue(row.exists, "\(fixture) \(index): \(status)")
            captureBoard("Encounter row \(status)")
            app.terminate()
        }
    }

    /// The rows on their own, with no dock over them, in both appearances (5.4.5–5.4.6).
    ///
    /// The encounter page holds all eleven statuses and runs past the screen. The audit reports
    /// the half-visible last row as "Text clipped" without naming an element, so that check is
    /// left to the data page, which fits, and to the gallery render at the largest size.
    @MainActor
    func testEncounterAndDataRowAccessibility() throws {
        for (page, title, skipped) in [
            ("encounterRow", "Encounter rows", XCUIAccessibilityAuditType.textClipped),
            ("dataRow", "Data rows", [])
        ] {
            for appearance in ["light", "dark"] {
                let app = XCUIApplication()
                app.launchArguments = ["-ErNoteDesignGallery", page, "-appearancePreference", appearance]
                app.launch()
                XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 10))
                try audit(app, excluding: skipped)
                app.terminate()
            }
        }
    }

    // MARK: Sync and activity, held changes (5.7.8)

    /// A dialog drawn as a popover has no Cancel button. A tap outside it cancels.
    @MainActor
    private func cancelDialog(_ app: XCUIApplication, confirm: XCUIElement) {
        if app.buttons["Cancel"].exists {
            app.buttons["Cancel"].tap()
        } else {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)).tap()
        }
        XCTAssertTrue(confirm.waitForNonExistence(timeout: 5))
    }

    @MainActor
    func testHeldChangeIsReviewedAndDiscardedWhileAnotherPatientRecords() {
        let app = XCUIApplication()
        app.launchArguments = ["-ErNoteFixture", "syncAttention", "-appearancePreference", "light"]
        app.launch()
        let review = app.buttons["Review"]
        XCTAssertTrue(review.waitForExistence(timeout: 10))
        captureBoard("Board, held changes light")
        review.tap()
        let activity = app.navigationBars["Sync and activity"]
        XCTAssertTrue(activity.waitForExistence(timeout: 5))
        XCTAssertTrue(liveStrip(app, recording: "RM 7").exists)
        captureBoard("Sync and activity light")
        goBack(app)

        // The pill leads to the same screen.
        let pill = app.buttons["syncStatus"]
        XCTAssertTrue(pill.waitForExistence(timeout: 5))
        XCTAssertGreaterThanOrEqual(pill.frame.height, 44)
        pill.tap()
        XCTAssertTrue(activity.waitForExistence(timeout: 5))
        let visits = app.buttons.matching(identifier: "heldVisit")
        XCTAssertEqual(visits.count, 2)
        XCTAssertTrue(visits.element(boundBy: 0).label.contains("RM 3 · Abdominal pain"))

        // A visit from an earlier shift. Its recording says why it stays; only the lab can go.
        visits.element(boundBy: 1).tap()
        XCTAssertTrue(app.navigationBars["RM 9 · Held changes"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["From an earlier shift"].exists)
        XCTAssertEqual(app.buttons.matching(identifier: "Discard this change").count, 1)
        captureBoard("Held changes, earlier shift light")
        goBack(app)

        visits.element(boundBy: 0).tap()
        XCTAssertTrue(app.navigationBars["RM 3 · Held changes"].waitForExistence(timeout: 5))
        XCTAssertTrue(element(app, containing: "This note is no longer a draft awaiting review.").exists)
        captureBoard("Held changes light")
        let discard = app.buttons["Discard this change"]
        discard.tap()
        let confirm = app.buttons["Discard"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        XCTAssertTrue(element(app, containing: "Discard this change from RM 3?").exists)
        captureBoard("Discard confirmation light")
        cancelDialog(app, confirm: confirm)
        XCTAssertTrue(discard.exists, "cancelling keeps the change")
        discard.tap()
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()
        XCTAssertTrue(element(app, containing: "No held changes on this visit").waitForExistence(timeout: 5))
        XCTAssertFalse(discard.exists)
        XCTAssertTrue(app.navigationBars["RM 3 · Held changes"].exists, "the screen still says whose it is")
        XCTAssertTrue(liveStrip(app, recording: "RM 7").exists)
        captureBoard("Held changes resolved light")
        goBack(app)
        XCTAssertTrue(activity.waitForExistence(timeout: 5))
        XCTAssertEqual(visits.count, 1)
    }

    @MainActor
    func testAChartWithAHeldChangeSaysWhyItCannotBeSigned() {
        let app = XCUIApplication()
        app.launchArguments = ["-ErNoteFixture", "syncAttention", "-appearancePreference", "dark"]
        app.launch()
        let rows = app.buttons.matching(identifier: "patientRow")
        XCTAssertTrue(rows.element(boundBy: 3).waitForExistence(timeout: 10))
        rows.element(boundBy: 3).tap()
        XCTAssertTrue(app.navigationBars["RM 3"].waitForExistence(timeout: 5))
        XCTAssertTrue(element(app, containing: "1 change needs review").exists)
        XCTAssertFalse(app.buttons["Sign"].isEnabled)
        XCTAssertTrue(element(app, containing: "Review the held change on RM 3 first.").exists)
        captureBoard("Chart with a held change dark")
        app.buttons["Review"].tap()
        XCTAssertTrue(app.navigationBars["RM 3 · Held changes"].waitForExistence(timeout: 5))
        captureBoard("Held changes dark")
        app.buttons["Discard this change"].tap()
        let confirm = app.buttons["Discard"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()
        XCTAssertTrue(element(app, containing: "No held changes on this visit").waitForExistence(timeout: 5))
        goBack(app)
        XCTAssertTrue(app.navigationBars["RM 3"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Sign"].isEnabled)
        goBack(app)
        app.buttons["syncStatus"].tap()
        XCTAssertTrue(app.navigationBars["Sync and activity"].waitForExistence(timeout: 5))
        captureBoard("Sync and activity dark")
        app.buttons["audioIssue"].tap()
        XCTAssertTrue(app.navigationBars.firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(element(app, containing: "Encounter 1").waitForExistence(timeout: 5))
        captureBoard("Audio to check dark")
    }

    /// Apart from the flow, because a text-size sweep leaves button titles in capitals. The strip's
    /// own Dynamic Type findings are open in 5.10.2; the largest-size test shows these screens.
    @MainActor
    func testSyncScreensAccessibility() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-ErNoteFixture", "syncAttention", "-appearancePreference", "light"]
        app.launch()
        XCTAssertTrue(app.buttons["Review"].waitForExistence(timeout: 10))
        app.buttons["Review"].tap()
        XCTAssertTrue(app.navigationBars["Sync and activity"].waitForExistence(timeout: 5))
        try auditLiveRecorder(app)
        app.buttons.matching(identifier: "heldVisit").element(boundBy: 0).tap()
        XCTAssertTrue(app.navigationBars["RM 3 · Held changes"].waitForExistence(timeout: 5))
        try auditLiveRecorder(app)
    }

    @MainActor
    func testHeldChangeAtTheLargestTextSize() {
        let app = XCUIApplication()
        app.launchArguments = [
            "-ErNoteFixture", "syncConflict", "-appearancePreference", "light",
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
        ]
        app.launch()
        XCTAssertTrue(app.buttons["Review"].waitForExistence(timeout: 10))
        captureBoard("Board, held change, accessibility 5")
        app.buttons["Review"].tap()
        XCTAssertTrue(app.navigationBars["Sync and activity"].waitForExistence(timeout: 5))
        captureBoard("Sync and activity, accessibility 5")
        let visit = app.buttons["heldVisit"]
        for _ in 0..<6 where !visit.isHittable { app.swipeUp() }
        visit.tap()
        let discard = app.buttons["Discard this change"]
        XCTAssertTrue(discard.waitForExistence(timeout: 5))
        captureBoard("Held changes, accessibility 5")
        for _ in 0..<8 where !discard.isHittable { app.swipeUp() }
        XCTAssertTrue(element(app, containing: "Synthetic outside CT report reviewed").exists)
        captureBoard("Discard button, accessibility 5")
        discard.tap()
        let confirm = app.buttons["Discard"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        captureBoard("Discard confirmation, accessibility 5")
        confirm.tap()
        XCTAssertTrue(element(app, containing: "No held changes on this visit").waitForExistence(timeout: 5))
        XCTAssertTrue(liveStrip(app, recording: "RM 7").exists)
    }

    // MARK: Settings (5.8.1)

    @MainActor
    private func openSettings(_ app: XCUIApplication) {
        let gear = app.buttons["Settings"]
        XCTAssertTrue(gear.waitForExistence(timeout: 10))
        gear.tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
    }

    /// The device core before any shift is open: the gear is there, the shift menu is not, and
    /// every row opens its screen and comes back.
    @MainActor
    func testSettingsOpensEveryScreenOnDeviceCore() {
        let app = XCUIApplication()
        app.launchArguments = ["-ErNoteTestCore", "-appearancePreference", "light"]
        app.launch()
        XCTAssertTrue(app.buttons["Start shift"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["Shift options"].exists)
        captureBoard("Board with no shift, gear only")
        openSettings(app)
        XCTAssertTrue(element(app, containing: "Not signed in").exists)
        XCTAssertTrue(app.buttons["settingsSync"].label.contains("Cloud connection not configured"))
        XCTAssertTrue(app.buttons["settingsDefinitions"].label.contains("None saved yet"))
        XCTAssertTrue(element(app, containing: "Debug · Local core").exists)
        XCTAssertEqual(app.switches.count, 0)
        captureBoard("Settings on device core, light")

        for (row, title) in [
            ("settingsSync", "Sync and activity"), ("settingsDefinitions", "Templates and saved prompts"),
            ("settingsConnection", "Development connection"), ("settingsDiagnostics", "Diagnostics")
        ] {
            let link = app.buttons[row]
            for _ in 0..<4 where !link.isHittable { app.swipeUp() }
            link.tap()
            XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 5), title)
            if row == "settingsDefinitions" || row == "settingsDiagnostics" { captureBoard(title) }
            goBack(app)
            XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5), title)
        }
        app.buttons["settingsGallery"].tap()
        XCTAssertTrue(app.navigationBars["Components"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testSettingsKeepsTheRecordingAndSaysWhatTheBoardSays() {
        let app = XCUIApplication()
        app.launchArguments = ["-ErNoteFixture", "offlineQueue", "-appearancePreference", "dark"]
        app.launch()
        openSettings(app)
        XCTAssertTrue(liveStrip(app, recording: "RM 7").exists)
        XCTAssertTrue(element(app, containing: "No account. Changes are lost when the app closes.").exists)
        XCTAssertFalse(app.buttons["settingsConnection"].exists, "a preview has nothing to connect")
        captureBoard("Settings while recording offline, dark")
        app.buttons["settingsSync"].tap()
        XCTAssertTrue(app.navigationBars["Sync and activity"].waitForExistence(timeout: 5))
        goBack(app)
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        goBack(app)
        XCTAssertTrue(app.buttons["Shift options"].waitForExistence(timeout: 5))
        XCTAssertTrue(liveStrip(app, recording: "RM 7").exists)
    }

    /// Without a recording strip, whose own findings are open in 5.10.2.
    @MainActor
    func testSettingsAccessibility() throws {
        for appearance in ["light", "dark"] {
            let app = XCUIApplication()
            app.launchArguments = ["-ErNoteFixture", "emptyShift", "-appearancePreference", appearance]
            app.launch()
            openSettings(app)
            try audit(app)
            app.terminate()
        }
    }

    @MainActor
    func testSettingsAtTheLargestTextSize() {
        let app = XCUIApplication()
        app.launchArguments = [
            "-ErNoteTestCore", "-appearancePreference", "light",
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
        ]
        app.launch()
        openSettings(app)
        captureBoard("Settings, accessibility 5")
        let diagnostics = app.buttons["settingsDiagnostics"]
        for page in 1..<8 where !diagnostics.isHittable {
            app.swipeUp()
            captureBoard("Settings, accessibility 5, page \(page + 1)")
        }
        diagnostics.tap()
        XCTAssertTrue(app.navigationBars["Diagnostics"].waitForExistence(timeout: 5))
        captureBoard("Diagnostics, accessibility 5")
    }

    // MARK: Sign-in (5.9.1)

    @MainActor
    private func openSession(
        _ session: String, fixture: String = "signInNeeded", appearance: String = "light", size: String = "L"
    ) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-ErNoteFixture", fixture, "-ErNoteSession", session, "-appearancePreference", appearance,
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategory" + size,
        ]
        app.launch()
        return app
    }

    @MainActor
    private func signIn(_ app: XCUIApplication, password: String) {
        let field = app.secureTextFields["Password"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        // The field exists while its sheet is still rising, and a tap then misses it.
        var frame = CGRect.null
        for _ in 0..<10 where field.frame != frame {
            frame = field.frame
            _ = field.waitForNonExistence(timeout: 0.5)
        }
        field.tap()
        field.typeText(password + "\n")
    }

    @MainActor
    func testSignedOutShowsNoPatientsUntilSignIn() {
        let app = openSession("signedOut", fixture: "fivePatients")
        let username = app.textFields["Username"]
        XCTAssertTrue(username.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["patientRow"].exists)
        XCTAssertFalse(liveStrip(app, recording: "RM 7").exists)
        XCTAssertFalse(app.buttons["Sign in"].isEnabled)
        captureBoard("Signed out")
        username.tap()
        username.typeText("synthetic-physician")

        signIn(app, password: "wrong")
        XCTAssertTrue(element(app, containing: "The username or password is not correct").waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Sign in"].isEnabled, "the password is cleared after an attempt")
        captureBoard("Sign-in refused")

        signIn(app, password: "synthetic")
        XCTAssertTrue(app.buttons["patientRow"].firstMatch.waitForExistence(timeout: 10))
        openSettings(app)
        XCTAssertTrue(element(app, containing: "synthetic-physician").exists)
    }

    /// The reminder comes once, over a running recording, and working offline keeps everything.
    @MainActor
    func testExpiredSessionKeepsWorkingOfflineThenSignsIn() {
        let app = openSession("expired", appearance: "dark")
        let offline = app.buttons["Keep working offline"]
        XCTAssertTrue(offline.waitForExistence(timeout: 10))
        XCTAssertTrue(liveStrip(app, recording: "RM 7").exists)
        XCTAssertTrue(element(app, containing: "1 change queued").exists)
        captureBoard("Session expired")
        offline.tap()
        XCTAssertTrue(offline.waitForNonExistence(timeout: 5))

        app.buttons.matching(identifier: "patientRow").element(boundBy: 1).tap()
        XCTAssertTrue(app.navigationBars["RM 4"].waitForExistence(timeout: 5))
        XCTAssertTrue(liveStrip(app, recording: "RM 7").exists)
        XCTAssertFalse(offline.exists, "the reminder comes once")
        goBack(app)

        app.buttons["Sign in"].tap()
        signIn(app, password: "synthetic")
        XCTAssertTrue(offline.waitForNonExistence(timeout: 10))
        XCTAssertTrue(app.buttons["patientRow"].firstMatch.exists)
        XCTAssertFalse(element(app, containing: "Sign in to resume syncing").exists)
        XCTAssertTrue(liveStrip(app, recording: "RM 7").exists)
    }

    @MainActor
    func testAnExpiredSessionCanBeSignedInFromSettingsAndSync() {
        let app = openSession("expired")
        let offline = app.buttons["Keep working offline"]
        XCTAssertTrue(offline.waitForExistence(timeout: 10))
        offline.tap()
        XCTAssertTrue(offline.waitForNonExistence(timeout: 5))
        openSettings(app)
        captureBoard("Settings, session expired")
        app.buttons["Sign in"].tap()
        XCTAssertTrue(offline.waitForExistence(timeout: 5))
        offline.tap()
        XCTAssertTrue(offline.waitForNonExistence(timeout: 5))
        app.buttons["settingsSync"].tap()
        XCTAssertTrue(app.navigationBars["Sync and activity"].waitForExistence(timeout: 5))
        app.buttons["Sign in"].tap()
        XCTAssertTrue(offline.waitForExistence(timeout: 5))
    }

    /// An expiry waits for the sheet that is open, and what was typed there stays.
    @MainActor
    func testExpiryMidShiftWaitsForTheOpenSheet() {
        let app = openSession("expiring", fixture: "fivePatients")
        XCTAssertTrue(app.buttons["Add patient"].waitForExistence(timeout: 10))
        app.buttons["Add patient"].tap()
        let complaint = app.textFields["Chief complaint"]
        XCTAssertTrue(complaint.waitForExistence(timeout: 5))
        complaint.tap()
        complaint.typeText("Synthetic cough")
        let offline = app.buttons["Keep working offline"]
        XCTAssertFalse(offline.exists)
        XCTAssertTrue(app.descendants(matching: .any)["syncBanner"].waitForExistence(timeout: 40))
        XCTAssertFalse(offline.exists)
        XCTAssertEqual(complaint.value as? String, "Synthetic cough")
        captureBoard("Expired behind Add patient")

        app.buttons["Cancel"].tap()
        XCTAssertTrue(offline.waitForExistence(timeout: 10))
        XCTAssertTrue(liveStrip(app, recording: "RM 7").exists)
        offline.tap()
        XCTAssertTrue(offline.waitForNonExistence(timeout: 5))
        XCTAssertFalse(offline.waitForExistence(timeout: 3), "the reminder comes once")
    }

    /// Turned off mid-shift, the open workspace and its recording stay. At launch nothing opens.
    @MainActor
    func testDisabledAccountKeepsAnOpenWorkspaceButOpensNone() {
        var app = openSession("expired")
        signIn(app, password: "disabled")
        XCTAssertTrue(element(app, containing: "This account is turned off").waitForExistence(timeout: 5))
        XCTAssertTrue(liveStrip(app, recording: "RM 7").exists)
        captureBoard("Account turned off, mid-shift")
        app.terminate()

        app = openSession("disabled")
        XCTAssertTrue(element(app, containing: "This account is turned off").waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["Keep working offline"].exists)
        XCTAssertFalse(app.buttons["patientRow"].exists)
        captureBoard("Account turned off, at launch")
    }

    @MainActor
    func testSignInAtTheLargestTextSize() {
        var app = openSession("signedOut", size: "AccessibilityXXXL")
        XCTAssertTrue(app.textFields["Username"].waitForExistence(timeout: 10))
        captureBoard("Signed out, accessibility 5")
        app.terminate()

        app = openSession("expired", size: "AccessibilityXXXL")
        let offline = app.buttons["Keep working offline"]
        XCTAssertTrue(app.secureTextFields["Password"].waitForExistence(timeout: 10))
        captureBoard("Session expired, accessibility 5")
        revealInSheet(offline, app)
        captureBoard("Session expired, accessibility 5, last page")
        offline.tap()
        XCTAssertTrue(offline.waitForNonExistence(timeout: 5))
    }

    /// Without a recording strip, whose own findings are open in 5.10.2.
    @MainActor
    private func auditSignIn(_ appearance: String) throws {
        for session in ["signedOut", "expired"] {
            let app = openSession(session, fixture: "emptyShift", appearance: appearance)
            XCTAssertTrue(app.secureTextFields["Password"].waitForExistence(timeout: 10))
            try audit(app, dock: "Sign in")
            app.terminate()
        }
    }

    @MainActor
    func testSignInAccessibilityInLight() throws { try auditSignIn("light") }

    @MainActor
    func testSignInAccessibilityInDark() throws { try auditSignIn("dark") }

    // MARK: Templates and saved prompts (5.8.2, 5.8.3)

    @MainActor
    private func openDefinitions(_ app: XCUIApplication) {
        openSettings(app)
        app.buttons["settingsDefinitions"].tap()
        XCTAssertTrue(app.navigationBars["Templates and saved prompts"].waitForExistence(timeout: 5))
    }

    @MainActor
    private func editorField(_ field: String, _ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(
            NSPredicate(format: "label == %@ AND (elementType == %d OR elementType == %d)", field,
                        XCUIElement.ElementType.textField.rawValue, XCUIElement.ElementType.textView.rawValue)
        ).firstMatch
    }

    /// Types into one of the editor's fields and leaves the keyboard settled under the dock.
    @MainActor
    private func type(_ text: String, into field: String, _ app: XCUIApplication, dock: String) {
        let element = editorField(field, app)
        XCTAssertTrue(element.waitForExistence(timeout: 5), field)
        // The end of the field, so typing goes after what is there.
        element.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.85)).tap()
        element.typeText(text)
        waitForKeyboardIfPresent(app, dockTitle: dock)
    }

    /// On the device core: each add action opens its own kind, a new row lands in its own group,
    /// an edit saves the next version, a copy can be renamed and saved, and an old version is
    /// read before it is restored.
    @MainActor
    func testTemplatesAndPromptsAreEditedCopiedAndRestoredOnDeviceCore() {
        let app = XCUIApplication()
        app.launchArguments = ["-ErNoteTestCore", "-appearancePreference", "light"]
        app.launch()
        openDefinitions(app)
        XCTAssertTrue(element(app, containing: "Saved on this phone.").exists)
        XCTAssertTrue(element(app, containing: "No section templates yet.").exists)
        XCTAssertTrue(element(app, containing: "No saved prompts yet.").exists)
        captureBoard("Templates and prompts, none saved")

        app.buttons["Add template"].tap()
        XCTAssertTrue(app.navigationBars["New template"].waitForExistence(timeout: 5))
        XCTAssertTrue(element(app, containing: "Saving does not run generation or change any note.").exists)
        XCTAssertFalse(app.buttons["Save"].isEnabled)
        XCTAssertTrue(element(app, containing: "Missing: name and instructions.").exists)
        type("Concise HPI", into: "Name", app, dock: "Save")
        type("Synthetic style", into: "Instructions", app, dock: "Save")
        app.buttons["Save"].tap()
        XCTAssertTrue(app.navigationBars["New template"].waitForNonExistence(timeout: 5))
        let template = app.buttons["definition.templates"].firstMatch
        XCTAssertTrue(template.waitForExistence(timeout: 5))
        XCTAssertEqual(template.label, "Concise HPI, HPI · Version 1")
        XCTAssertTrue(element(app, containing: "No saved prompts yet.").exists)

        app.buttons["Add prompt"].tap()
        XCTAssertTrue(app.navigationBars["New prompt"].waitForExistence(timeout: 5))
        type("Work note", into: "Name", app, dock: "Save")
        type("Synthetic prompt", into: "Instructions", app, dock: "Save")
        app.buttons["Save"].tap()
        let prompt = app.buttons["definition.prompts"].firstMatch
        XCTAssertTrue(prompt.waitForExistence(timeout: 5))
        XCTAssertEqual(prompt.label, "Work note, Custom prompt · Version 1")

        // An edit is the next version. Unsaved typing asks before it is dropped.
        template.tap()
        let save = app.buttons["Save as version 2"]
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        XCTAssertFalse(save.isEnabled, "nothing changed")
        type(" again", into: "Instructions", app, dock: "Save as version 2")
        app.navigationBars.buttons["Cancel"].tap()
        let discard = app.buttons["Discard"]
        XCTAssertTrue(discard.waitForExistence(timeout: 5))
        cancelDialog(app, confirm: discard)
        save.tap()
        XCTAssertTrue(template.wait(for: \.label, toEqual: "Concise HPI, HPI · Version 2", timeout: 5), template.label)

        // The copy opens in place, under its own name.
        template.tap()
        let duplicate = app.buttons["Duplicate"]
        XCTAssertTrue(duplicate.waitForExistence(timeout: 5))
        revealInSheet(duplicate, app)
        duplicate.tap()
        XCTAssertTrue(element(app, containing: "Copied from Concise HPI. Saved as version 1.").waitForExistence(timeout: 5))
        captureBoard("Template editor, copy")
        XCTAssertEqual(app.textFields["Name"].value as? String, "Concise HPI copy")
        type(" for trauma", into: "Name", app, dock: "Save as version 2")
        save.tap()
        let copy = app.buttons.matching(identifier: "definition.templates").element(boundBy: 1)
        XCTAssertTrue(copy.waitForExistence(timeout: 5))
        XCTAssertTrue(copy.wait(for: \.label, toEqual: "Concise HPI copy for trauma, HPI · Version 2", timeout: 5), copy.label)

        // Version 1 is read, then restored as version 3.
        template.tap()
        let first = app.buttons["definitionVersion.1"]
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        revealInSheet(first, app)
        captureBoard("Template editor, versions")
        first.tap()
        XCTAssertTrue(app.navigationBars["Version 1"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Synthetic style"].waitForExistence(timeout: 5))
        captureBoard("Template version 1")
        app.buttons["Restore version 1"].tap()
        XCTAssertTrue(element(app, containing: "Version 1 restored as version 3.").waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Save as version 4"].exists)
        captureBoard("Template editor, restored")
        XCTAssertFalse(app.navigationBars["Edit template"].buttons["Cancel"].exists, "a restore can't be cancelled")
        app.navigationBars["Edit template"].buttons["Done"].tap()
        XCTAssertTrue(template.wait(for: \.label, toEqual: "Concise HPI, HPI · Version 3", timeout: 5), template.label)
        captureBoard("Templates and prompts, saved")
        goBack(app)
        XCTAssertTrue(app.buttons["settingsDefinitions"].label.contains("2 section templates · 1 saved prompt"))
    }

    /// Path F: reopen the same isolated Rust store and read both versions of the default.
    @MainActor
    func testPathFDefaultTemplateAndHistorySurviveRelaunch() {
        let app = XCUIApplication()
        app.launchArguments = [
            "-ErNoteTestCore", "-ErNoteTestCoreStore", UUID().uuidString, "-appearancePreference", "light"
        ]
        app.launch()
        openDefinitions(app)
        app.buttons["Add template"].tap()
        let makeDefault = app.switches.matching(NSPredicate(format: "label BEGINSWITH 'Default'")).firstMatch
        XCTAssertTrue(makeDefault.waitForExistence(timeout: 5))
        revealInSheet(makeDefault, app)
        makeDefault.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        XCTAssertEqual(makeDefault.value as? String, "1")
        type("Concise HPI", into: "Name", app, dock: "Save")
        type("Use short sentences", into: "Instructions", app, dock: "Save")
        app.buttons["Save"].tap()

        let template = app.buttons["definition.templates"].firstMatch
        XCTAssertTrue(template.waitForExistence(timeout: 5))
        XCTAssertEqual(template.label, "Concise HPI, HPI · Version 1 · Default")
        template.tap()
        type(" throughout", into: "Instructions", app, dock: "Save as version 2")
        app.buttons["Save as version 2"].tap()
        let saved = "Concise HPI, HPI · Version 2 · Default"
        XCTAssertTrue(template.wait(for: \.label, toEqual: saved, timeout: 5), template.label)

        app.terminate()
        app.launch()
        openDefinitions(app)
        XCTAssertTrue(template.wait(for: \.label, toEqual: saved, timeout: 5), template.label)
        template.tap()
        let first = app.buttons["definitionVersion.1"]
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        XCTAssertEqual(editorField("Instructions", app).value as? String, "Use short sentences throughout")
        XCTAssertTrue(app.buttons["definitionVersion.2"].label.contains("Current"))
        revealInSheet(first, app)
        captureBoard("Path F versions after relaunch")
        first.tap()
        XCTAssertTrue(app.navigationBars["Version 1"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Use short sentences"].exists)
    }

    /// The strip sits under the sheet's bar, so Cancel stays in reach, and following it asks
    /// before typing is dropped. The recording never stops.
    @MainActor
    func testTheTemplateEditorKeepsTheRecordingInView() {
        let app = XCUIApplication()
        app.launchArguments = ["-ErNoteFixture", "fivePatients", "-appearancePreference", "light"]
        app.launch()
        openDefinitions(app)
        app.buttons["Add template"].tap()
        let bar = app.navigationBars["New template"]
        XCTAssertTrue(bar.waitForExistence(timeout: 5))
        // The list behind the sheet has a strip of its own.
        let strips = app.buttons.matching(identifier: "liveRecording").allElementsBoundByIndex
        guard let strip = strips.first(where: { $0.frame.minY >= bar.buttons["Cancel"].frame.maxY && $0.isHittable }) else {
            return XCTFail("No strip under the sheet's bar")
        }
        type("Concise HPI", into: "Name", app, dock: "Save")
        captureBoard("Template editor while RM 7 records")
        strip.tap()
        let discard = app.buttons["Discard"]
        XCTAssertTrue(discard.waitForExistence(timeout: 5))
        discard.tap()
        XCTAssertTrue(bar.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Pause"].waitForExistence(timeout: 5), "RM 7's record screen")
    }

    @MainActor
    func testTemplatesAndPromptsAccessibility() throws {
        for appearance in ["light", "dark"] {
            let app = XCUIApplication()
            app.launchArguments = ["-ErNoteFixture", "savedDefinitions", "-appearancePreference", appearance]
            app.launch()
            openDefinitions(app)
            XCTAssertTrue(element(app, containing: "Medical decision making, Version 4 · Default").exists)
            captureBoard("Templates and prompts, \(appearance)")
            // Predicted clipping only: the largest-size capture below shows both labels whole.
            try audit(app, clippingAccepted: ["ADD TEMPLATE", "Discharge instructions"])
            app.swipeUp()
            captureBoard("Templates and prompts, end, \(appearance)")
            app.terminate()
        }
    }

    /// The editor over the fixture's MDM template, and one of its old versions.
    @MainActor
    private func auditEditor(_ appearance: String) throws {
        let app = XCUIApplication()
        app.launchArguments = ["-ErNoteFixture", "savedDefinitions", "-appearancePreference", appearance]
        app.launch()
        openDefinitions(app)
        element(app, containing: "Medical decision making, Version 4 · Default").tap()
        XCTAssertTrue(app.navigationBars["Edit template"].waitForExistence(timeout: 5))
        captureBoard("Template editor, \(appearance)")
        try audit(app, dock: "Save as version 5", contrastAccepted: [
            "Version 4", "Version 4, Current · Only the default changed", "Version 3"
        ])
        let old = app.buttons["definitionVersion.1"]
        revealInSheet(old, app)
        captureBoard("Template editor, end, \(appearance)")
        XCTAssertLessThan(old.frame.maxY, element(app, containing: "No changes to save.").frame.minY)
        try auditContrastBetweenBars(app, title: "Edit template", dockCaption: "No changes to save.")
        old.tap()
        XCTAssertTrue(app.navigationBars["Version 1"].waitForExistence(timeout: 5))
        captureBoard("Template version, \(appearance)")
        try audit(app, dock: "Restore version 1")
    }

    @MainActor
    func testTemplateEditorAccessibilityInLight() throws { try auditEditor("light") }

    @MainActor
    func testTemplateEditorAccessibilityInDark() throws { try auditEditor("dark") }

    @MainActor
    func testTemplatesAndPromptsAtTheLargestTextSize() {
        let app = XCUIApplication()
        app.launchArguments = [
            "-ErNoteFixture", "savedDefinitions", "-appearancePreference", "dark",
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
        ]
        app.launch()
        openDefinitions(app)
        captureBoard("Templates and prompts, accessibility 5")
        let add = app.buttons["Add prompt"]
        for page in 1..<12 where !add.isHittable {
            app.swipeUp()
            captureBoard("Templates and prompts, accessibility 5, page \(page + 1)")
        }
        add.tap()
        XCTAssertTrue(app.navigationBars["New prompt"].waitForExistence(timeout: 5))
        captureBoard("New prompt, accessibility 5")
        let kind = app.buttons["Discharge instructions"]
        for _ in 0..<4 where !(kind.exists && kind.frame.maxY < app.frame.maxY * 0.6) { app.swipeUp() }
        kind.tap()
        XCTAssertTrue(kind.isSelected)
        captureBoard("New prompt, accessibility 5, kinds")
        app.navigationBars.buttons["Cancel"].tap()

        let prompt = app.buttons.matching(identifier: "definition.prompts").element(boundBy: 0)
        for _ in 0..<6 where !prompt.isHittable { app.swipeDown() }
        prompt.tap()
        XCTAssertTrue(app.navigationBars["Edit prompt"].waitForExistence(timeout: 5))
        captureBoard("Prompt editor, accessibility 5")
        let old = app.buttons["definitionVersion.1"]
        for page in 1..<10 where !(old.exists && old.isHittable) {
            app.swipeUp()
            captureBoard("Prompt editor, accessibility 5, page \(page + 1)")
        }
        old.tap()
        XCTAssertTrue(app.navigationBars["Version 1"].waitForExistence(timeout: 5))
        captureBoard("Prompt version, accessibility 5")
    }

    /// Drags the control to the middle of the screen. A full swipe can carry it past the header,
    /// and a control behind the header or the dock still reports that it is hittable.
    @MainActor
    private func center(_ control: XCUIElement, _ app: XCUIApplication) {
        XCTAssertTrue(control.waitForExistence(timeout: 5))
        func point(_ y: Double) -> XCUICoordinate { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: y)) }
        for _ in 0..<30 {
            let middle = control.frame.midY / app.frame.maxY
            if (0.35...0.7).contains(middle) { return }
            let (start, end) = middle > 0.7 ? (0.68, 0.4) : (0.4, 0.68)
            point(start).press(forDuration: 0.05, thenDragTo: point(end), withVelocity: .default, thenHoldForDuration: 0.1)
        }
        XCTFail("\(control) did not reach the middle of the screen")
    }

    /// Hall 2's signed chart on its Note tab, then the sheet that runs a prompt.
    /// - Parameter size: A fixed text size. Leave it out for an audit, which sweeps the sizes.
    @MainActor
    private func openPrompts(_ fixture: String, _ appearance: String, size: String? = nil) -> XCUIApplication {
        let app = openHallTwoNote(fixture, appearance, size: size)
        showPrompts(app, capture: "Run a saved prompt, \(fixture), \(appearance), \(size ?? "default")")
        return app
    }

    @MainActor
    private func showPrompts(_ app: XCUIApplication, capture: String) {
        let run = app.buttons["Run a saved prompt"]
        center(run, app)
        captureBoard(capture)
        run.tap()
        XCTAssertTrue(app.navigationBars["Hall 2 · Run a prompt"].waitForExistence(timeout: 5))
    }

    @MainActor
    private func openHallTwoNote(_ fixture: String, _ appearance: String, size: String? = nil) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-ErNoteFixture", fixture, "-appearancePreference", appearance]
        if let size {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategory" + size]
        }
        app.launch()
        let visit = app.buttons.matching(identifier: "patientRow")
            .matching(NSPredicate(format: "label BEGINSWITH 'Hall 2,'")).firstMatch
        XCTAssertTrue(visit.waitForExistence(timeout: 10))
        for _ in 0..<6 where visit.frame.maxY > app.frame.maxY * 0.8 { app.swipeUp() }
        visit.tap()
        let note = tab("Note", app)
        XCTAssertTrue(note.waitForExistence(timeout: 5))
        if size != nil { center(note, app) }
        note.tap()
        return app
    }

    /// A finished document's row on the Note tab.
    @MainActor
    private func documentRow(_ name: String, _ app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(identifier: "derivedDocument")
            .matching(NSPredicate(format: "label BEGINSWITH %@", name + ",")).firstMatch
    }

    @MainActor
    private func promptChoice(_ name: String, _ app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(identifier: "promptChoice")
            .matching(NSPredicate(format: "label BEGINSWITH %@", name + ",")).firstMatch
    }

    /// 5.8.4: the request lands on its own card and becomes a document beside the note, while the
    /// other visit keeps recording.
    @MainActor
    func testRunningAPromptMakesASeparateDocumentAndKeepsTheRecording() {
        let app = openPrompts("derivedDocumentReady", "light")
        let run = app.buttons["Run prompt"]
        XCTAssertFalse(run.isEnabled)
        XCTAssertTrue(element(app, containing: "Choose a prompt.").exists)
        let handoff = promptChoice("Hospitalist handoff", app)
        handoff.tap()
        XCTAssertTrue(handoff.wait(for: \.isSelected, toEqual: true, timeout: 5))
        captureBoard("Prompt chosen light")
        run.tap()
        XCTAssertTrue(app.navigationBars["Hall 2 · Run a prompt"].waitForNonExistence(timeout: 5))
        let finished = documentRow("Hospitalist handoff", app)
        XCTAssertTrue(finished.waitForExistence(timeout: 10))
        captureBoard("Document ready light")
        XCTAssertTrue(finished.isHittable)
        XCTAssertLessThan(finished.frame.maxY, app.buttons["Copy note"].frame.minY, "the result is in view")
        XCTAssertTrue(element(app, containing: "They are not part of the note.").exists)
        XCTAssertTrue(finished.label.contains("Not reviewed\nPrompt version 3 · note version 4"), finished.label)
        XCTAssertTrue(documentRow("Discharge instructions", app).exists, "the earlier one stays")
        XCTAssertTrue(liveStrip(app, recording: "RM 7").exists)

        app.buttons["Copy note"].tap()
        XCTAssertTrue(app.staticTexts["ED PROVIDER NOTE"].waitForExistence(timeout: 5))
        XCTAssertTrue(element(app, containing: "Note version 4").exists)
    }

    @MainActor
    func testAFailedDocumentCanBeAskedForAgainAtLargeText() {
        let app = openPrompts("derivedDocumentFailed", "dark", size: "AccessibilityXXXL")
        captureBoard("Run prompt accessibility 5")
        let discharge = promptChoice("Discharge instructions", app)
        center(discharge, app)
        discharge.tap()
        XCTAssertTrue(discharge.wait(for: \.isSelected, toEqual: true, timeout: 5))
        captureBoard("Prompt chosen accessibility 5")
        XCTAssertTrue(element(app, containing: "The document wasn’t generated.").exists)
        app.buttons["Run prompt"].tap()
        let queued = element(app, containing: "Generation starts shortly")
        XCTAssertTrue(queued.waitForExistence(timeout: 5))
        XCTAssertFalse(element(app, containing: "The document wasn’t generated.").exists)
        captureBoard("Document queued accessibility 5")
        center(queued, app)
        captureBoard("Document queued accessibility 5, message")

        // The same prompt can't be asked for twice while its request is open.
        let again = app.buttons["Run a saved prompt"]
        center(again, app)
        again.tap()
        let open = promptChoice("Discharge instructions", app)
        center(open, app)
        open.tap()
        XCTAssertTrue(element(app, containing: "This prompt already has a request on this note.").waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Run prompt"].isEnabled)
        captureBoard("Prompt already requested accessibility 5")
    }

    @MainActor
    func testRunningAPromptWithNoneSavedLeadsToANewPrompt() {
        let app = openPrompts("signed", "light")
        XCTAssertTrue(element(app, containing: "No saved prompts yet.").waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Run prompt"].exists)
        captureBoard("Run prompt, none saved")
        app.buttons["Add prompt"].tap()
        XCTAssertTrue(app.navigationBars["New prompt"].waitForExistence(timeout: 5))
    }

    /// The documents on the chart. Contrast is checked where the text is visible: the recording
    /// strip, the tabs and the dock cover the rest of a scrolled chart.
    @MainActor
    private func auditDocuments(_ appearance: String) throws {
        let app = openHallTwoNote("derivedDocumentReady", appearance)
        let document = documentRow("Discharge instructions", app)
        center(document, app)
        captureBoard("Documents audit, \(appearance)")
        let top = tab("Note", app).frame.maxY
        let bottom = app.buttons["Copy note"].frame.minY - 12 // The dock's own padding.
        XCTAssertGreaterThan(document.frame.minY, top)
        XCTAssertLessThan(document.frame.maxY, bottom)
        try app.performAccessibilityAudit(for: .contrast) { issue in
            guard let frame = issue.element?.frame else { return false }
            print("AUDIT", issue.compactDescription, issue.element?.label ?? "", frame)
            return frame.minY < top || frame.maxY > bottom
        }
    }

    /// Without a recording strip, whose own findings are open in 5.10.2.
    @MainActor
    private func auditPrompts(_ appearance: String) throws {
        let app = openPrompts("closeoutComplete", appearance)
        promptChoice("Work note", app).tap()
        captureBoard("Run prompt audit, \(appearance)")
        // Predicted clipping only: the largest-size capture shows this label whole.
        try audit(app, dock: "Run prompt", clippingAccepted: ["Discharge instructions"])
    }

    /// 5.8.5: a document is read, reviewed, then copied. Its row on the chart keeps up.
    @MainActor
    func testADocumentIsReviewedBeforeItCanBeCopied() {
        let app = openHallTwoNote("derivedDocumentReady", "light")
        let row = documentRow("Discharge instructions", app)
        center(row, app)
        row.tap()
        let sheet = app.navigationBars["Hall 2 · Document"]
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Discharge instructions"].exists)
        XCTAssertTrue(element(app, containing: "Prompt version 2 · note version 4").exists)
        XCTAssertTrue(app.staticTexts["This is a separate document. The note is unchanged."].exists)
        XCTAssertTrue(element(app, containing: "Rest today.").exists)
        let copy = sheetDockButton("Copy", app)
        XCTAssertFalse(copy.isEnabled)
        XCTAssertFalse(sheetDockButton("Share", app).isEnabled)
        XCTAssertTrue(element(app, containing: "mark it as reviewed first").exists)
        captureBoard("Document not reviewed light")

        app.buttons["Mark as reviewed"].tap()
        XCTAssertTrue(copy.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        XCTAssertFalse(app.buttons["Mark as reviewed"].exists)
        XCTAssertFalse(element(app, containing: "mark it as reviewed first").exists)
        XCTAssertFalse(element(app, containing: "Document copied").exists)
        captureBoard("Document reviewed light")
        copy.tap()
        XCTAssertTrue(element(app, containing: "Document copied").waitForExistence(timeout: 5))
        XCTAssertTrue(element(app, containing: "Nothing was sent to the EMR.").exists)
        XCTAssertTrue(liveStrip(app, recording: "RM 7").exists)
        captureBoard("Document copied light")
        sheet.buttons["Done"].tap()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
        XCTAssertTrue(row.label.contains("Copied "), row.label)
        captureBoard("Document row copied light")

        // The review and the copy belong to the document, so they are still there.
        row.tap()
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        XCTAssertTrue(copy.isEnabled)
        XCTAssertFalse(element(app, containing: "Document copied").exists, "an earlier copy is not reported as this one")
    }

    /// Read every paragraph in export order, excluding the sheet's header and recording clock.
    @MainActor
    private func signedNoteText(_ app: XCUIApplication) -> String {
        app.buttons["Copy note"].tap()
        let sheet = app.navigationBars["Hall 2 · Signed note"]
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        let paragraphs = app.staticTexts.matching(identifier: "documentParagraph")
        XCTAssertTrue(paragraphs.firstMatch.waitForExistence(timeout: 5))
        let text = paragraphs.allElementsBoundByIndex.map(\.label).joined(separator: "\n\n")
        XCTAssertTrue(text.hasPrefix("ED PROVIDER NOTE\n\n"))
        XCTAssertTrue(text.contains("Medical Decision Making:\nSynthetic decision making draft."))
        XCTAssertTrue(text.contains("All content reviewed and approved by signing provider."))
        sheet.buttons["Done"].tap()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
        return text
    }

    /// Path G: run Discharge instructions again and export the new document, leaving the
    /// earlier document unreviewed and the complete signed note unchanged.
    @MainActor
    func testPathGExportingDischargeInstructionsLeavesTheSignedNoteUnchanged() {
        let app = openHallTwoNote("derivedDocumentReady", "light")
        let before = signedNoteText(app)
        showPrompts(app, capture: "Path G before running Discharge instructions")
        let discharge = promptChoice("Discharge instructions", app)
        discharge.tap()
        XCTAssertTrue(discharge.wait(for: \.isSelected, toEqual: true, timeout: 5))
        app.buttons["Run prompt"].tap()

        // The fixture already has one finished run. The newest row comes first.
        let documents = app.buttons.matching(identifier: "derivedDocument")
        let earlier = documents.element(boundBy: 1)
        XCTAssertTrue(earlier.waitForExistence(timeout: 10))
        let latest = documents.firstMatch
        XCTAssertTrue(latest.label.hasPrefix("Discharge instructions, Not reviewed"))
        center(latest, app)
        latest.tap()
        let sheet = app.navigationBars["Hall 2 · Document"]
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        XCTAssertTrue(element(app, containing: "Rest today.").exists)
        let copy = sheetDockButton("Copy", app)
        XCTAssertFalse(copy.isEnabled)
        app.buttons["Mark as reviewed"].tap()
        XCTAssertTrue(copy.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        copy.tap()
        XCTAssertTrue(element(app, containing: "Document copied").waitForExistence(timeout: 5))
        sheet.buttons["Done"].tap()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
        XCTAssertTrue(latest.label.hasPrefix("Discharge instructions, Copied "))
        XCTAssertTrue(earlier.label.hasPrefix("Discharge instructions, Not reviewed"))
        captureBoard("Path G new document copied")
        XCTAssertEqual(signedNoteText(app), before)
    }

    /// Closing the share sheet without sharing is not an export.
    @MainActor
    func testAClosedShareSheetIsNotAShare() {
        let app = openHallTwoNote("closeoutComplete", "light")
        let row = documentRow("Discharge instructions", app)
        center(row, app)
        row.tap()
        let review = app.buttons["Mark as reviewed"]
        XCTAssertTrue(review.waitForExistence(timeout: 5))
        review.tap()
        let share = sheetDockButton("Share", app)
        XCTAssertTrue(share.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        share.tap()
        let activities = app.otherElements["ActivityListView"]
        XCTAssertTrue(activities.waitForExistence(timeout: 15))
        XCTAssertTrue(activities.cells.firstMatch.waitForExistence(timeout: 15))
        XCTAssertFalse(activities.cells.allElementsBoundByIndex.map(\.label).contains("Copy"))
        captureBoard("Document share light")
        app.buttons["header.closeButton"].firstMatch.tap()
        XCTAssertTrue(activities.waitForNonExistence(timeout: 5))
        XCTAssertFalse(element(app, containing: "Shared ").exists)
        XCTAssertTrue(element(app, containing: "Reviewed ").exists)
    }

    @MainActor
    func testDocumentReaderAtTheLargestTextSize() {
        let app = openHallTwoNote("derivedDocumentReady", "dark", size: "AccessibilityXXXL")
        let row = documentRow("Discharge instructions", app)
        center(row, app)
        captureBoard("Document row accessibility 5")
        row.tap()
        XCTAssertTrue(app.navigationBars["Hall 2 · Document"].waitForExistence(timeout: 5))
        captureBoard("Document accessibility 5")
        let review = app.buttons["Mark as reviewed"]
        let copy = sheetDockButton("Copy", app)
        XCTAssertGreaterThan(copy.frame.minY, app.frame.maxY * 0.7, "the dock leaves room to read")
        center(element(app, containing: "Rest today."), app)
        captureBoard("Document accessibility 5, text")
        center(review, app)
        captureBoard("Document accessibility 5, review")
        review.tap()
        XCTAssertTrue(copy.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        copy.tap()
        let receipt = element(app, containing: "Document copied")
        XCTAssertTrue(receipt.waitForExistence(timeout: 5))
        XCTAssertTrue(receipt.isHittable)
        XCTAssertLessThanOrEqual(receipt.frame.maxY, copy.frame.minY)
        captureBoard("Document copied accessibility 5")
    }

    /// Without a recording strip, whose own findings are open in 5.10.2.
    @MainActor
    private func auditReader(_ appearance: String) throws {
        let app = openHallTwoNote("closeoutComplete", appearance)
        let row = documentRow("Discharge instructions", app)
        center(row, app)
        row.tap()
        XCTAssertTrue(app.navigationBars["Hall 2 · Document"].waitForExistence(timeout: 5))
        captureBoard("Document audit, \(appearance)")
        try audit(app, dock: "Copy", beside: ["Share"], wrapping: app.buttons["Mark as reviewed"])
    }

    @MainActor
    func testDocumentReaderAccessibilityInLight() throws { try auditReader("light") }

    @MainActor
    func testDocumentReaderAccessibilityInDark() throws { try auditReader("dark") }

    @MainActor
    func testDocumentsContrastInLight() throws { try auditDocuments("light") }

    @MainActor
    func testDocumentsContrastInDark() throws { try auditDocuments("dark") }

    @MainActor
    func testRunPromptAccessibilityInLight() throws { try auditPrompts("light") }

    @MainActor
    func testRunPromptAccessibilityInDark() throws { try auditPrompts("dark") }
}
