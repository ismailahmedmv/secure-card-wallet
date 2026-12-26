import XCTest

/// iPad layout: list and details side by side. Skipped on iPhone, where the stack layout is covered elsewhere.
final class AdaptiveLayoutTests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "iPad-only layout test")
        XCUIDevice.shared.orientation = .landscapeLeft
    }
    override func tearDown() { XCUIDevice.shared.orientation = .portrait }

    private func launch(_ args: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uitest", "-skipLock"] + args
        app.launch()
        return app
    }

    func testCardsShowDetailBesideTheList() {
        let app = launch([])
        XCTAssertTrue(app.otherElements["splitPlaceholder"].waitForExistence(timeout: 8) || app.staticTexts["Nothing selected"].waitForExistence(timeout: 2))
        let card = app.buttons["cardRow"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        card.tap()
        XCTAssertTrue(app.buttons["revealButton"].waitForExistence(timeout: 5), "detail column should show the card")
        XCTAssertTrue(card.exists, "list stays visible next to the detail")
    }

    func testOpenFirstSelectsInSplitView() {
        let app = launch(["-openFirst"])
        XCTAssertTrue(app.buttons["revealButton"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["cardRow"].firstMatch.exists)
    }

    func testPasswordsSplitView() {
        let app = launch(["-tab", "1"])
        XCTAssertTrue(app.staticTexts["Nothing selected"].waitForExistence(timeout: 8))
        // Tap a seeded password by name: cells.firstMatch can be a sidebar tab, not a list row.
        let row = app.staticTexts["GitHub"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        XCTAssertTrue(app.buttons["revealButton"].waitForExistence(timeout: 5), "detail column should show the password")
        XCTAssertTrue(app.staticTexts["alex@example.com"].exists)
    }
}
