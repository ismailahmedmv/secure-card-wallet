import XCTest

/// iPad layout: list and details side by side. Skipped on iPhone, where the stack layout is covered elsewhere.
final class AdaptiveLayoutTests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "iPad-only layout test")
        XCUIDevice.shared.orientation = .landscapeLeft
    }
    override func tearDown() { XCUIDevice.shared.orientation = .portrait }

    /// The first test starts on a cold simulator, and GitHub's Macs are several times slower than a real one, so 5 seconds is too short there.
    /// A wait ends as soon as the element shows up.
    private let patience: TimeInterval = 30

    private func launch(_ args: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uitest", "-skipLock"] + args
        app.launch()
        return app
    }

    func testCardsShowDetailBesideTheList() {
        let app = launch([])
        XCTAssertTrue(app.otherElements["splitPlaceholder"].waitForExistence(timeout: 60) || app.staticTexts["Nothing selected"].waitForExistence(timeout: patience))
        let card = app.buttons["cardRow"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: patience))
        card.tap()
        XCTAssertTrue(app.buttons["revealButton"].waitForExistence(timeout: patience), "detail column should show the card (card selected: \(card.isSelected))")
        XCTAssertTrue(card.exists, "list stays visible next to the detail")
    }

    func testOpenFirstSelectsInSplitView() {
        let app = launch(["-openFirst"])
        XCTAssertTrue(app.buttons["revealButton"].waitForExistence(timeout: patience))
        XCTAssertTrue(app.buttons["cardRow"].firstMatch.exists)
    }

    func testPasswordsSplitView() {
        let app = launch(["-tab", "1"])
        XCTAssertTrue(app.staticTexts["Nothing selected"].waitForExistence(timeout: patience))
        // Tap a seeded password by name: cells.firstMatch can be a sidebar tab, not a list row.
        let row = app.staticTexts["GitHub"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: patience))
        row.tap()
        XCTAssertTrue(app.buttons["revealButton"].waitForExistence(timeout: patience), "detail column should show the password")
        XCTAssertTrue(app.staticTexts["alex@example.com"].exists)
    }
}
