import XCTest

/// Records a note with the simulator's microphone, then writes the summary and the
/// technical prompt of a made-up meeting with Ollama on this Mac (Apple's model often
/// doesn't answer in a simulator). Put the meeting in the app's Documents/Voice Notes
/// first and pass its id as `TEST_RUNNER_MEETING_NOTE` and a model as `TEST_RUNNER_OLLAMA_MODEL`.
@MainActor
final class MeetingNotesUITests: XCTestCase {
    private func launch(_ extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-debugTab", "notes", "-SnazzyPro.acceptedTermsVersion", "1"] + extra
        app.launch()
        return app
    }

    func testRecordAndStop() throws {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let app = launch()
        let record = app.buttons["Record"]
        XCTAssertTrue(record.waitForExistence(timeout: 20))
        let before = app.cells.count
        record.tap()
        for _ in 0..<2 {
            let allow = springboard.buttons["Allow"]
            if allow.waitForExistence(timeout: 3) { allow.tap() }
        }
        let stop = app.buttons["Stop"]
        try XCTSkipUnless(stop.waitForExistence(timeout: 10), "This simulator can't turn speech into text on the device")
        Thread.sleep(forTimeInterval: 4)
        app.buttons["Mark an idea"].tap()
        snap(app, "Recording")
        stop.tap()
        XCTAssertTrue(record.waitForExistence(timeout: 10))
        XCTAssertEqual(app.cells.count, before + 1)
    }

    func testSummaryThenPrompt() throws {
        let id = try XCTUnwrap(ProcessInfo.processInfo.environment["MEETING_NOTE"], "Set TEST_RUNNER_MEETING_NOTE")
        let model = try XCTUnwrap(ProcessInfo.processInfo.environment["OLLAMA_MODEL"], "Set TEST_RUNNER_OLLAMA_MODEL")
        let app = launch(["-debugNote", id, "-studio.provider", "ollama", "-studio.ollamaURL", "http://127.0.0.1:11434",
                          "-studio.models", "{ollama = \"\(model)\";}"])
        for title in ["Meeting Summary", "Technical Prompt"] {
            let write = app.buttons["Write \(title)"]
            XCTAssertTrue(write.waitForExistence(timeout: 20))
            snap(app, "Before \(title)")
            XCTAssertTrue(write.isEnabled, "The model isn't available")
            write.tap()
            // Nothing is sent before the user agrees.
            let send = app.alerts.buttons["Send"]
            XCTAssertTrue(send.waitForExistence(timeout: 5), "Didn't ask before sending")
            snap(app, "Asking \(title)")
            send.tap()
            let open = app.buttons[title]
            XCTAssertTrue(open.waitForExistence(timeout: 90), "\(title) wasn't written")
            open.tap()
            XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 5))
            snap(app, title)
            app.navigationBars.buttons.element(boundBy: 0).tap()
        }
    }

    private func snap(_ app: XCUIApplication, _ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }
}
