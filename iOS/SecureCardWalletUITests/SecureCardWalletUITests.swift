import XCTest

final class SecureCardWalletUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private func launch(_ args: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uitest"] + args
        app.launch()
        return app
    }
    /// Types reliably: re-focuses the field whenever the keyboard focus is lost (iOS 27 simulator flakiness).
    private func fill(_ e: XCUIElement, _ text: String) {
        func focused() -> Bool { (e.value(forKey: "hasKeyboardFocus") as? Bool) == true }
        for ch in text {
            for _ in 0..<5 {
                if !focused() { e.tap(); usleep(500_000) }
                if focused() { e.typeText(String(ch)); break }
            }
        }
    }
    /// Secure fields can't be read back, but their value is one bullet per character.
    /// The per-character `fill` re-taps when focus is lost, and a secure field wipes its text when typing
    /// resumes after a re-focus, so here the whole text is typed in one go and retried until the length matches.
    private func fillSecure(_ e: XCUIElement, _ text: String, file: StaticString = #filePath, line: UInt = #line) {
        func focused() -> Bool { (e.value(forKey: "hasKeyboardFocus") as? Bool) == true }
        func length() -> Int { let v = (e.value as? String) ?? ""; return v == e.placeholderValue ? 0 : v.count }
        for _ in 0..<4 {
            for _ in 0..<5 where !focused() { e.tap(); usleep(500_000) }
            let old = length()
            if old > 0 { e.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: old)) }
            e.typeText(text)
            usleep(300_000)
            if length() == text.count { return }
        }
        XCTFail("secure field never held \(text.count) characters (has \(length()))", file: file, line: line)
    }
    private func enter(_ pin: String, _ app: XCUIApplication) { for d in pin { app.buttons["key.\(d)"].tap() } }

    func testCreatePINThenAddBankCard() {
        let app = launch(["-resetPIN", "-empty"])
        XCTAssertTrue(app.staticTexts["Create a PIN"].waitForExistence(timeout: 8))
        enter("1234", app)
        XCTAssertTrue(app.staticTexts["Confirm PIN"].waitForExistence(timeout: 3))
        enter("1234", app)
        XCTAssertTrue(app.navigationBars["My Cards"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["No cards yet"].exists)
        app.buttons["addButton"].tap()
        let title = app.textFields["field.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 4))
        fill(title, "Test Visa")
        let number = app.textFields["field.number"]
        fill(number, "4111111111111111")
        XCTAssertEqual(number.value as? String, "4111111111111111", "every digit must be captured")
        let expiry = app.textFields["field.expiry"]
        fill(expiry, "1230")
        app.buttons["saveButton"].tap()
        let saved = app.staticTexts["Test Visa"]
        XCTAssertTrue(saved.waitForExistence(timeout: 4))
        XCTAssertTrue(app.staticTexts["VISA"].exists)
        saved.tap()
        let reveal = app.buttons["revealButton"]
        XCTAssertTrue(reveal.waitForExistence(timeout: 4)); reveal.tap()
        XCTAssertTrue(app.staticTexts["4111 1111 1111 1111"].firstMatch.waitForExistence(timeout: 3), "number normalized on save")
        XCTAssertTrue(app.staticTexts["12/30"].firstMatch.exists, "expiry normalized on save")
    }

    func testWrongPINThenUnlock() {
        let app = launch(["-resetPIN"])
        XCTAssertTrue(app.staticTexts["Create a PIN"].waitForExistence(timeout: 8))
        enter("2580", app); enter("2580", app)
        XCTAssertTrue(app.navigationBars["My Cards"].waitForExistence(timeout: 5))
        app.tabBars.buttons["Settings"].tap()
        let lockNow = app.buttons["lockNow"]
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 4))
        reveal(lockNow, in: app)
        lockNow.tap()
        XCTAssertTrue(app.staticTexts["Enter PIN"].waitForExistence(timeout: 4))
        enter("1111", app)
        XCTAssertTrue(app.staticTexts["Incorrect PIN"].waitForExistence(timeout: 3))
        enter("2580", app)
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 5))
    }

    func testCardDetailRevealAndPasswordGenerator() {
        let app = launch(["-skipLock"])
        XCTAssertTrue(app.navigationBars["My Cards"].waitForExistence(timeout: 8))
        app.staticTexts["Everyday Visa"].firstMatch.tap()
        let reveal = app.buttons["revealButton"]
        XCTAssertTrue(reveal.waitForExistence(timeout: 4))
        reveal.tap()
        XCTAssertTrue(app.staticTexts["4111 1111 1111 1111"].firstMatch.waitForExistence(timeout: 3))

        app.tabBars.buttons["Passwords"].tap()
        XCTAssertTrue(app.staticTexts["GitHub"].waitForExistence(timeout: 4))
        app.buttons["addButton"].tap()
        let title = app.textFields["field.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 4))
        fill(title, "Bank login")
        app.buttons["generateButton"].tap()
        let use = app.buttons["usePassword"]
        XCTAssertTrue(use.waitForExistence(timeout: 4))
        use.tap()
        XCTAssertEqual((app.textFields["field.secret"].value as? String)?.count, 16)
        app.buttons["saveButton"].tap()
        XCTAssertTrue(app.staticTexts["Bank login"].waitForExistence(timeout: 4))
    }

    private func reveal(_ e: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<8 where !(e.exists && e.isHittable) { app.swipeUp() }
    }

    func testOnboardingEmailRecoveryAndPIN() {
        let app = launch(["-signedOut", "-resetPIN", "-empty"])
        XCTAssertTrue(app.buttons["emailButton"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["googleButton"].exists)
        app.buttons["emailButton"].tap()
        let email = app.textFields["field.email"]; XCTAssertTrue(email.waitForExistence(timeout: 4))
        fill(email, "new.user@example.com")
        for _ in 0..<2 where (email.value as? String) != "new.user@example.com" {
            let typed = (email.value as? String) ?? ""
            if (email.value(forKey: "hasKeyboardFocus") as? Bool) != true { email.tap(); usleep(500_000) }
            email.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: typed.count))
            fill(email, "new.user@example.com")
        }
        XCTAssertEqual(email.value as? String, "new.user@example.com", "every character of the email must be captured")
        let pw = app.secureTextFields["field.password"]; fillSecure(pw, "goodpass123")
        let pw2 = app.secureTextFields["field.password2"]; fillSecure(pw2, "goodpass123")
        let submit = app.buttons["emailSubmit"]
        XCTAssertFalse(app.staticTexts["Passwords don't match."].exists)
        XCTAssertTrue(submit.isEnabled, "both passwords must be filled and match")
        submit.tap()
        let codeEl = app.descendants(matching: .any)["recoveryCode"].firstMatch
        XCTAssertTrue(codeEl.waitForExistence(timeout: 10))
        let v = (codeEl.value as? String) ?? ""; let code = v.count == 29 ? v : codeEl.label
        XCTAssertEqual(code.count, 29)
        XCTAssertFalse(app.buttons["continueRecovery"].isEnabled)
        let toggle = app.switches["savedToggle"]
        reveal(toggle, in: app)
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        let verify = app.textFields["verifyField"]
        XCTAssertTrue(verify.waitForExistence(timeout: 3))
        fill(verify, String(code.suffix(4)) + "\n")
        let cont = app.buttons["continueRecovery"]
        reveal(cont, in: app)
        XCTAssertTrue(cont.isEnabled)
        cont.tap()
        XCTAssertTrue(app.staticTexts["Create a PIN"].waitForExistence(timeout: 5))
        enter("1357", app)
        XCTAssertTrue(app.staticTexts["Confirm PIN"].waitForExistence(timeout: 3))
        enter("1357", app)
        XCTAssertTrue(app.navigationBars["My Cards"].waitForExistence(timeout: 5))
    }

    func testBackupEraseAndRestore() {
        let app = launch(["-skipLock", "-localBackup", "-cleanBackup", "-tab", "3"])
        let backupNow = app.buttons["backupNow"]
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 8))
        reveal(backupNow, in: app)
        backupNow.tap()
        XCTAssertTrue(app.staticTexts["Backed up to Test storage"].waitForExistence(timeout: 8))
        let restore = app.buttons["restoreBackup"]
        reveal(restore, in: app); sleep(1); restore.tap()
        if !app.buttons["restore.Test storage"].waitForExistence(timeout: 3) { reveal(restore, in: app); sleep(1); restore.tap() }
        let src = app.buttons["restore.Test storage"]; XCTAssertTrue(src.waitForExistence(timeout: 6)); src.tap()
        XCTAssertTrue(app.staticTexts["Restored 0 items (0 new)."].waitForExistence(timeout: 8))
        app.buttons["restoreDone"].tap()
    }
}
