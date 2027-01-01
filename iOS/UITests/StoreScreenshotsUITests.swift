import XCTest

/// App Store screenshots from made-up content, plus the consent question. Put the sample
/// meeting (note.json, summary.md, prompt.md) in the app's Documents/Voice Notes first and
/// pass its id as `TEST_RUNNER_MEETING_NOTE`. See docs/launch/APP_STORE_IOS.md.
@MainActor
final class StoreScreenshotsUITests: XCTestCase {
    private func launch(_ extra: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-SnazzyPro.acceptedTermsVersion", "1"] + extra
        app.launch()
        return app
    }

    func testNotes() throws {
        let id = try XCTUnwrap(ProcessInfo.processInfo.environment["MEETING_NOTE"], "Set TEST_RUNNER_MEETING_NOTE")
        let app = launch(["-debugTab", "notes", "-debugNote", id, "-studio.provider", "appleOnDevice"])
        for (i, title) in ["Meeting Summary", "Technical Prompt"].enumerated() {
            let open = app.buttons[title]
            XCTAssertTrue(open.waitForExistence(timeout: 30))
            if i == 0 { snap(app, "1 Meeting") }
            open.tap()
            XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 10))
            snap(app, "\(i + 2) \(title)")
            app.navigationBars.buttons.element(boundBy: 0).tap()
        }
    }

    func testStudio() {
        let app = launch(["-debugTab", "studio", "-studio.provider", "appleOnDevice"])
        let projects = app.buttons["Projects"].firstMatch
        XCTAssertTrue(projects.waitForExistence(timeout: 30))
        projects.tap()
        app.buttons["Sample Decks…"].tap()
        let first = app.cells.firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        first.tap()
        if app.buttons["Preview"].waitForExistence(timeout: 3) { app.buttons["Preview"].tap() }
        XCTAssertTrue(app.buttons["Present"].waitForExistence(timeout: 15))
        Thread.sleep(forTimeInterval: 3)
        snap(app, "4 Deck")
    }

    /// Nothing goes to another computer before the user agrees.
    func testConsentIsAsked() {
        let app = launch(["-debugTab", "studio", "-studio.consents", "()",
                          "-studio.provider", "ollama", "-studio.ollamaURL", "http://127.0.0.1:9"])
        let field = app.textFields["Ask Snazzy…"].exists ? app.textFields["Ask Snazzy…"] : app.textViews.firstMatch
        XCTAssertTrue(app.buttons["Projects"].firstMatch.waitForExistence(timeout: 30))
        (app.textFields.firstMatch.exists ? app.textFields.firstMatch : field).tap()
        app.typeText("Hello")
        app.buttons["Send"].firstMatch.tap()
        XCTAssertTrue(app.alerts.buttons["Not Now"].waitForExistence(timeout: 5), "Didn't ask")
        snap(app, "Consent")
        app.alerts.buttons["Not Now"].tap()
        XCTAssertFalse(app.staticTexts["Hello"].exists)
    }

    private func snap(_ app: XCUIApplication, _ name: String) {
        Thread.sleep(forTimeInterval: 1)
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }
}
