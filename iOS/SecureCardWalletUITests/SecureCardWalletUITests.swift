import XCTest

// Every wait is up to a minute, because GitHub's free Macs can be ten times slower than a real phone. A wait ends as soon
// as the thing shows up, so this costs no time when all is well.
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
    /// Fills a text field and reads it back, clearing and retyping if the simulator dropped a keystroke.
    private func fillChecked(_ e: XCUIElement, _ text: String, file: StaticString = #filePath, line: UInt = #line) {
        func current() -> String { let v = (e.value as? String) ?? ""; return v == e.placeholderValue ? "" : v }
        for _ in 0..<3 {
            let old = current()
            if old == text { return }
            if !old.isEmpty {
                if (e.value(forKey: "hasKeyboardFocus") as? Bool) != true { e.tap(); usleep(500_000) }
                e.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: old.count))
            }
            fill(e, text)
        }
        XCTAssertEqual(current(), text, "field never held the typed text", file: file, line: line)
    }
    private func enter(_ pin: String, _ app: XCUIApplication) { for d in pin { app.buttons["key.\(d)"].tap() } }

    func testCreatePINThenAddBankCard() {
        let app = launch(["-resetPIN", "-empty"])
        XCTAssertTrue(app.staticTexts["Create a PIN"].waitForExistence(timeout: 60))
        enter("1234", app)
        XCTAssertTrue(app.staticTexts["Confirm PIN"].waitForExistence(timeout: 60))
        enter("1234", app)
        XCTAssertTrue(app.navigationBars["My Cards"].waitForExistence(timeout: 60))
        XCTAssertTrue(app.staticTexts["No cards yet"].exists)
        app.buttons["addButton"].tap()
        let title = app.textFields["field.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 60))
        fill(title, "Test Visa")
        let number = app.textFields["field.number"]
        fill(number, "4111111111111111")
        XCTAssertEqual(number.value as? String, "4111111111111111", "every digit must be captured")
        let expiry = app.textFields["field.expiry"]
        fill(expiry, "1230")
        app.buttons["saveButton"].tap()
        let saved = app.staticTexts["Test Visa"]
        XCTAssertTrue(saved.waitForExistence(timeout: 60))
        XCTAssertTrue(app.staticTexts["VISA"].exists)
        saved.tap()
        XCTAssertTrue(app.buttons["turnButton"].waitForExistence(timeout: 60))
        XCTAssertTrue(app.staticTexts["4111 1111 1111 1111"].firstMatch.waitForExistence(timeout: 60), "number normalized on save")
        XCTAssertTrue(app.staticTexts["12/30"].firstMatch.exists, "expiry normalized on save")
    }

    func testWrongPINThenUnlock() {
        let app = launch(["-resetPIN"])
        XCTAssertTrue(app.staticTexts["Create a PIN"].waitForExistence(timeout: 60))
        enter("2580", app); enter("2580", app)
        XCTAssertTrue(app.navigationBars["My Cards"].waitForExistence(timeout: 60))
        app.tabBars.buttons["Settings"].tap()
        let lockNow = app.buttons["lockNow"]
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 60))
        reveal(lockNow, in: app)
        lockNow.tap()
        XCTAssertTrue(app.staticTexts["Enter PIN"].waitForExistence(timeout: 60))
        enter("1111", app)
        XCTAssertTrue(app.staticTexts["Incorrect PIN"].waitForExistence(timeout: 60))
        enter("2580", app)
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 60))
    }

    func testSixDigitPIN() {
        var app = launch(["-resetPIN"])
        XCTAssertTrue(app.staticTexts["Create a PIN"].waitForExistence(timeout: 60))
        app.buttons["pinLength"].tap(); enter("258025", app)
        XCTAssertTrue(app.staticTexts["Confirm PIN"].waitForExistence(timeout: 60)); enter("258025", app)
        XCTAssertTrue(app.navigationBars["My Cards"].waitForExistence(timeout: 60))
        app.terminate(); app = launch([])   // locked
        XCTAssertTrue(app.staticTexts["Enter PIN"].waitForExistence(timeout: 60))
        enter("2580", app); XCTAssertFalse(app.staticTexts["Incorrect PIN"].exists, "waits for six digits"); enter("25", app)
        XCTAssertTrue(app.navigationBars["My Cards"].waitForExistence(timeout: 60))
    }

    func testOneSearchAndExpiringCards() {
        var app = launch(["-skipLock"])
        XCTAssertTrue(app.navigationBars["My Cards"].waitForExistence(timeout: 60))
        app.swipeDown(); let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 60)); search.tap(); search.typeText("git")
        XCTAssertTrue(app.staticTexts["GitHub"].waitForExistence(timeout: 60), "a password found from the Cards tab"); XCTAssertFalse(app.staticTexts["Everyday Visa"].exists)
        app.staticTexts["GitHub"].tap(); XCTAssertTrue(app.buttons["openWebsite"].waitForExistence(timeout: 60))
        app.terminate(); app = launch(["-skipLock", "-tab", "3"])
        let link = app.buttons["expiringLink"]; XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 60)); reveal(link, in: app); link.tap()
        XCTAssertTrue(app.navigationBars["Expiring cards"].waitForExistence(timeout: 60)); XCTAssertTrue(app.staticTexts["Travel Card"].firstMatch.exists)
    }

    func testForgotPINAsksTwiceThenSignsOut() {
        var app = launch(["-resetPIN"])
        XCTAssertTrue(app.staticTexts["Create a PIN"].waitForExistence(timeout: 60))
        XCTAssertFalse(app.buttons["forgotPIN"].exists, "there is no PIN to forget yet")
        enter("2580", app); enter("2580", app)
        XCTAssertTrue(app.navigationBars["My Cards"].waitForExistence(timeout: 60))
        app.terminate(); app = launch([])   // locked
        let forgot = app.buttons["forgotPIN"], ask = app.alerts["Forgot your PIN?"], again = app.alerts["Your items aren't backed up"]
        XCTAssertTrue(forgot.waitForExistence(timeout: 60)); forgot.tap()
        XCTAssertTrue(ask.waitForExistence(timeout: 60))
        XCTAssertTrue(ask.staticTexts.containing(NSPredicate(format: "label CONTAINS 'You need your recovery code'")).firstMatch.exists)
        ask.buttons["Cancel"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Enter PIN"].waitForExistence(timeout: 60))
        // UI tests have no sync and no backup, so it must ask again before it wipes anything.
        forgot.tap(); XCTAssertTrue(ask.waitForExistence(timeout: 60)); ask.buttons["Sign out"].firstMatch.tap()
        XCTAssertTrue(again.waitForExistence(timeout: 60)); again.buttons["Stay signed in"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Enter PIN"].waitForExistence(timeout: 60)); XCTAssertFalse(app.navigationBars["My Cards"].exists)
        forgot.tap(); XCTAssertTrue(ask.waitForExistence(timeout: 60)); ask.buttons["Sign out"].firstMatch.tap()
        XCTAssertTrue(again.waitForExistence(timeout: 60)); again.buttons["Sign out anyway"].firstMatch.tap()
        XCTAssertTrue(app.buttons["emailButton"].waitForExistence(timeout: 60))
    }

    func testCardDetailRevealAndPasswordGenerator() {
        let app = launch(["-skipLock"])
        XCTAssertTrue(app.navigationBars["My Cards"].waitForExistence(timeout: 60))
        app.staticTexts["Everyday Visa"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["View"].waitForExistence(timeout: 60))
        XCTAssertTrue(app.staticTexts["4111 1111 1111 1111"].firstMatch.waitForExistence(timeout: 60))
        XCTAssertFalse(app.staticTexts["123"].exists, "the CVV starts hidden")
        let eye = app.buttons["Show CVV/CVC"]; reveal(eye, in: app); eye.tap()
        XCTAssertTrue(app.staticTexts["123"].firstMatch.waitForExistence(timeout: 60))

        app.tabBars.buttons["Passwords"].tap()
        XCTAssertTrue(app.staticTexts["GitHub"].waitForExistence(timeout: 60))
        app.buttons["addButton"].tap()
        let title = app.textFields["field.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 60))
        fill(title, "Bank login")
        app.buttons["generateButton"].tap()
        let use = app.buttons["usePassword"]
        XCTAssertTrue(use.waitForExistence(timeout: 60))
        use.tap()
        XCTAssertEqual((app.textFields["field.secret"].value as? String)?.count, 16)
        app.buttons["saveButton"].tap()
        XCTAssertTrue(app.staticTexts["Bank login"].waitForExistence(timeout: 60))
    }

    private func reveal(_ e: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<8 where !(e.exists && e.isHittable) { app.swipeUp() }
    }

    func testOnboardingEmailRecoveryAndPIN() {
        let app = launch(["-signedOut", "-resetPIN", "-empty"])
        XCTAssertTrue(app.buttons["emailButton"].waitForExistence(timeout: 60))
        XCTAssertTrue(app.buttons["googleButton"].exists)
        app.buttons["emailButton"].tap()
        let email = app.textFields["field.email"]; XCTAssertTrue(email.waitForExistence(timeout: 60))
        fillChecked(email, "new.user@example.com")
        // In UI-test mode the password fields are plain text fields so their contents can be checked.
        fillChecked(app.textFields["field.password"], "goodpass123")
        fillChecked(app.textFields["field.password2"], "goodpass123")
        let submit = app.buttons["emailSubmit"]
        XCTAssertFalse(app.staticTexts["Passwords don't match."].exists)
        XCTAssertTrue(submit.isEnabled, "both passwords must be filled and match")
        submit.tap()
        let codeEl = app.descendants(matching: .any)["recoveryCode"].firstMatch
        XCTAssertTrue(codeEl.waitForExistence(timeout: 60))
        let v = (codeEl.value as? String) ?? ""; let code = v.count == 29 ? v : codeEl.label
        XCTAssertEqual(code.count, 29)
        XCTAssertFalse(app.buttons["continueRecovery"].isEnabled)
        let toggle = app.switches["savedToggle"]
        reveal(toggle, in: app)
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        let verify = app.textFields["verifyField"]
        XCTAssertTrue(verify.waitForExistence(timeout: 60))
        fill(verify, String(code.suffix(4)) + "\n")
        let cont = app.buttons["continueRecovery"]
        reveal(cont, in: app)
        XCTAssertTrue(cont.isEnabled)
        cont.tap()
        XCTAssertTrue(app.staticTexts["Create a PIN"].waitForExistence(timeout: 60))
        enter("1357", app)
        XCTAssertTrue(app.staticTexts["Confirm PIN"].waitForExistence(timeout: 60))
        enter("1357", app)
        XCTAssertTrue(app.navigationBars["My Cards"].waitForExistence(timeout: 60))
    }

    func testBackupEraseAndRestore() {
        let app = launch(["-skipLock", "-localBackup", "-cleanBackup", "-tab", "3"])
        let backupNow = app.buttons["backupNow"]
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 60))
        reveal(backupNow, in: app)
        backupNow.tap()
        XCTAssertTrue(app.staticTexts["Backed up to Test storage"].waitForExistence(timeout: 60))
        let restore = app.buttons["restoreBackup"]
        reveal(restore, in: app); sleep(1); restore.tap()
        if !app.buttons["restore.Test storage"].waitForExistence(timeout: 20) { reveal(restore, in: app); sleep(1); restore.tap() }
        let src = app.buttons["restore.Test storage"]
        XCTAssertTrue(src.waitForExistence(timeout: 60), "no restore sheet. " + String("The button \(!restore.exists ? "is gone" : restore.isHittable ? "can be tapped" : "can't be tapped"). On screen: \(app.staticTexts.allElementsBoundByIndex.map(\.label).joined(separator: " | "))".prefix(380)))
        src.tap()
        let result = app.staticTexts["restoreMessage"]
        XCTAssertTrue(result.waitForExistence(timeout: 60), "no restore message shown")
        XCTAssertEqual(result.label, "Restored 0 items (0 new).", "restoring the backup just made must change nothing")
        app.buttons["restoreDone"].tap()
    }
}
