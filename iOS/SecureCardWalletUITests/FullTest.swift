import XCTest

/// The full test before a release (RELEASE-CHECKS.md), run by scripts/full-test.sh. The normal test run skips it.
/// It uses made-up cards kept in memory, a pretend account and no sync.
final class FullTest: XCTestCase {
    private var app: XCUIApplication!
    private let env = ProcessInfo.processInfo.environment

    override func setUpWithError() throws {
        try XCTSkipUnless(env["SCW_FULL_TEST"] == "1", "Release check only (scripts/full-test.sh)")
        continueAfterFailure = true
    }

    // MARK: Pictures of every screen, checked for cut-off text and for buttons VoiceOver can't name

    // Each size on its own: both together can take longer than the two hours that one test gets on a slow Mac.
    func testGlassLight() { everyScreen("light", "L") }
    func testGlassLightLarge() { everyScreen("light", "AccessibilityXL") }
    func testGlassDark() { everyScreen("dark", "L") }
    func testGlassDarkLarge() { everyScreen("dark", "AccessibilityXL") }

    private func everyScreen(_ mode: String, _ size: String) {
        let look = ["-themeMode", mode, "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategory\(size)"]
        let name = "\(mode)-\(size == "L" ? "normal" : "large")"
        var n = 0
        func start(_ args: String...) { open(look + args) }
        func picture(_ screen: String, check: Bool = true) {
            n += 1; usleep(700_000)
            save(String(format: "%@-%02d-%@", name, n, screen))
            if check, mode == "light" { audit("\(name) \(screen)") }   // the colours differ in dark mode, the layout doesn't
        }

        start("-signedOut"); picture("welcome")
        tap(app.buttons["emailButton"]); picture("email")
        start("-resetPIN"); picture("create-pin")
        for d in "25802580" { tap(app.buttons["key.\(d)"]) }; start(); picture("enter-pin"); tap(app.buttons["forgotPIN"]); picture("forgot-pin")
        start("-skipLock", "-empty"); picture("no-cards")
        start("-skipLock"); picture("cards")
        app.buttons["addButton"].tap(); picture("new-bank-card"); app.swipeUp(); picture("new-bank-card-end"); cancel()
        start("-skipLock", "-openFirst"); picture("bank-card")
        tap(app.buttons["turnButton"]); usleep(600_000); picture("bank-card-back")
        for name in ["CVV/CVC", "PIN"] { find(app.buttons["Show \(name)"]); tap(app.buttons["Show \(name)"]) }; picture("bank-card-shown"); app.swipeUp(); picture("bank-card-end")
        tap(app.buttons["shareButton"]); picture("share"); cancel()
        start("-skipLock", "-segment", "discount"); picture("discount-cards")
        start("-skipLock", "-segment", "discount", "-openFirst"); picture("discount-card")
        start("-skipLock", "-tab", "1"); picture("passwords")
        tap(app.staticTexts["GitHub"]); picture("password")
        tap(app.buttons["Edit"]); picture("edit-password"); find(app.buttons["generateButton"]); tap(app.buttons["generateButton"]); picture("generator")
        start("-skipLock", "-tab", "2"); picture("notes")
        tap(app.staticTexts["Home Wi-Fi"]); picture("note")
        start("-skipLock", "-tab", "3"); picture("settings")
        for page in 2...(size == "L" ? 4 : 8) { app.swipeUp(velocity: .slow); picture("settings-\(page)") }
        start("-skipLock", "-tab", "3"); find(app.buttons["expiringLink"]); tap(app.buttons["expiringLink"]); picture("expiring")
        start("-skipLock", "-tab", "3"); find(app.buttons["themeLink"]); tap(app.buttons["themeLink"]); picture("theme")
        start("-skipLock", "-tab", "3"); find(app.buttons["appIconLink"]); tap(app.buttons["appIconLink"]); picture("app-icon")
        start("-skipLock", "-tab", "3"); find(app.buttons["Change PIN"]); tap(app.buttons["Change PIN"]); picture("change-pin")
        start("-skipLock", "-tab", "3"); find(app.buttons["signOut"]); tap(app.buttons["signOut"])
        XCTAssertTrue(app.alerts["Sign out?"].waitForExistence(timeout: 60), "asks before signing out (\(name))"); picture("sign-out")
        start("-skipLock", "-tab", "3"); find(app.buttons["deleteAccount"]); tap(app.buttons["deleteAccount"])
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH 'Delete your account'")).firstMatch.waitForExistence(timeout: 60), "asks before deleting the account (\(name))"); picture("delete-account")
    }

    /// Apple's check guesses, and calls these cut off although the pictures show them whole. New ones fail until someone looked at the picture.
    private func isFine(clipped element: XCUIElement?) -> Bool {
        guard let element else { return true }
        if [.searchField, .textField, .secureTextField].contains(element.elementType) || element.label == "Cancel" { return true }
        return ["App Icon", "Options", "Enter your current PIN", "Forgot it? Sign out, then sign in again to set a new one.", "This device can't scan live. Choose a photo of the card instead.",
                // whole in the pictures of 2026-12-29: a row of Settings, the welcome screen, the generator's button and the PIN screens
                "Restore from backup", "Expiring / expired cards", "Secure Card Wallet", "Use",
                // the dots of a hidden value, and an address on two lines
                "Hidden", "alex@example.com",
                "Create a PIN", "Your PIN protects your encrypted vault", "Use 6 digits instead", "Enter PIN", "Forgot PIN?",
                // one line on purpose: the whole text is on the next screen
                "Network: Home-5G", "No. A1234567 · Expires 2031-04-30",
                // on a card, which keeps its shape
                "New card", "Everyday Visa", "Gold Amex", "City Gym", "Coffee Club", "ALEX MORGAN", "Alex Morgan", "VALID THRU", "SIGNATURE", "SECURITY CODE", "MEMBER"].contains(element.label)
    }
    private func audit(_ screen: String) {
        do {
            // Only what can fail below. Each kind takes minutes on GitHub's Macs, and can keep the app too busy to answer.
            try app.performAccessibilityAudit(for: screen.contains("-large ") ? [.textClipped, .sufficientElementDescription] : .sufficientElementDescription) { issue in
                let serious = switch issue.auditType {
                case .textClipped: !self.isFine(clipped: issue.element)
                case .sufficientElementDescription: issue.element?.label.range(of: "^[^ ]+[@.][^ ]+$", options: .regularExpression) == nil   // an email or web address is a fine name
                default: false
                }
                print("AUDIT \(serious ? "SERIOUS" : "note") | \(screen) | \(issue.compactDescription) | \(issue.element.map { "\($0.elementType.rawValue) \"\($0.label)\"" } ?? "-")")
                return true
            }
        } catch { print("AUDIT failed on \(screen): \(error)") }
    }

    // MARK: Every feature. Each stops at its first failure, because what follows would only fail with it.

    func testCards() {
        continueAfterFailure = false
        open(["-resetPIN", "-empty"])
        tap(app.buttons["pinLength"]); pin("258025"); pin("258026"); see("Create a PIN"); tap(app.buttons["pinLength"])   // six digits, mistyped, and back to four
        pin("2580"); pin("2580"); see("No cards yet")

        // add, change, look at, delete
        tap(app.buttons["addFirst"])
        for color in ["Purple card", "Green card"] { tap(app.buttons[color]) }   // first, because the keyboard scrolls them away
        tap(app.buttons["saveButton"]); XCTAssertTrue(app.descendants(matching: .any)["nameMissing"].firstMatch.waitForExistence(timeout: 60), "says what is missing")
        write("field.title", "Test Visa"); write("field.number", "4111111111111111"); write("field.expiry", "1230"); write("field.cvv", "123"); write("field.account", "7730 0001")
        app.buttons["saveButton"].tap(); see("VISA"); see("4111 1111 1111 1111")
        tap(app.staticTexts["Test Visa"]); see("4111 1111 1111 1111"); see("7730 0001"); see("Hidden"); XCTAssertFalse(app.staticTexts["123"].exists, "the CVV starts hidden")
        find(app.buttons["Show CVV/CVC"]); tap(app.buttons["Show CVV/CVC"]); see("123"); tap(app.buttons["Hide CVV/CVC"]); XCTAssertTrue(app.buttons["Show CVV/CVC"].waitForExistence(timeout: 10))
        for label in ["Copy Card number", "Copy Expiry date", "Copy Account number"] { find(app.buttons[label]); tap(app.buttons[label]) }
        tap(app.buttons["Edit"]); write("field.title", "Main Visa"); find(app.switches["Favorite"]); flip(app.switches["Favorite"]); app.buttons["saveButton"].tap(); see("Main Visa")
        tap(app.buttons["Edit"]); write("field.title", "Not kept"); cancel(); XCTAssertFalse(app.staticTexts["Not kept"].exists)
        tap(app.navigationBars.buttons["My Cards"]); see("Main Visa")

        tap(app.buttons["Discount cards"]); app.buttons["addButton"].tap(); write("field.title", "Coffee Club"); write("field.number", "GYM004512"); app.buttons["saveButton"].tap()
        tap(app.staticTexts["Coffee Club"]); see("GYM004512"); find(app.buttons["Delete"]); tap(app.buttons["Delete"])
        confirmDelete("Coffee Club"); see("No cards yet")
    }

    /// The card turns over with the button, a swipe either way and a tap. A short pull falls back.
    func testCardTurns() {
        open(["-skipLock"]); tap(app.staticTexts["Everyday Visa"])
        let turn = app.buttons["turnButton"], card = app.descendants(matching: .any)["turningCard"].firstMatch
        XCTAssertTrue(turn.waitForExistence(timeout: 60))
        var side = "Show back"
        /// Does it, and checks whether the card shows its other side. A busy Mac can draw it late.
        func check(_ what: String, turns: Bool = true, _ act: () -> Void) {
            if turns { side = side == "Show back" ? "Show front" : "Show back" }
            act(); if !turns { sleep(3) }
            for _ in 0..<40 where turn.label != side { usleep(500_000) }
            XCTAssertEqual(turn.label, side, "\(what), card at \(card.frame)"); side = turn.label
        }
        func drag(_ from: Double, _ to: Double, _ speed: XCUIGestureVelocity = .slow) {
            card.coordinate(withNormalizedOffset: CGVector(dx: from, dy: 0.5)).press(forDuration: 0.05, thenDragTo: card.coordinate(withNormalizedOffset: CGVector(dx: to, dy: 0.5)), withVelocity: speed, thenHoldForDuration: 0.2)
        }
        check("the button") { turn.tap() }
        check("a swipe to the left") { drag(0.7, 0.3) }
        check("a swipe to the right") { drag(0.3, 0.7) }
        check("a quick swipe to the left") { drag(0.7, 0.3, .fast) }
        check("a quick swipe to the right") { drag(0.3, 0.7, .fast) }
        check("a short pull", turns: false) { drag(0.45, 0.55) }
        check("a tap") { card.tap() }
    }

    func testNotesAndSearch() {
        continueAfterFailure = false
        open(["-skipLock", "-empty", "-tab", "2"])
        app.buttons["addButton"].tap(); write("field.title", "Wi-Fi"); app.buttons["saveButton"].tap(); see("Wi-Fi")
        app.staticTexts["Wi-Fi"].swipeLeft(); tap(app.buttons["Delete"])
        confirmDelete("Wi-Fi"); see("No notes")

        open(["-skipLock"]); app.swipeDown(); let search = app.searchFields.firstMatch; tap(search); search.typeText("zzz"); XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "zzz")).firstMatch.waitForExistence(timeout: 60), "says that nothing matches")
        // one search for everything
        open(["-skipLock", "-tab", "2"]); app.swipeDown(); tap(app.searchFields.firstMatch); app.searchFields.firstMatch.typeText("alex.morgan"); see("Gmail")
    }

    func testSettings() {
        continueAfterFailure = false
        open(["-skipLock", "-tab", "3"])
        for name in ["Hide in App Switcher", "toggle.icloud", "toggle.crashReports"] {   // from top to bottom, like "find" scrolls
            let s = app.switches[name]; find(s); let before = s.value as? String; flip(s); XCTAssertNotEqual(s.value as? String, before, name); flip(s); XCTAssertEqual(s.value as? String, before, name)
        }
        // Coming from below, the first rows of the section are out of sight. What a button opens must not depend on them.
        for (button, done) in [("viewRecoveryCode", "Done"), ("restoreBackup", "restoreDone")] {
            let b = app.buttons[button].firstMatch
            for _ in 0..<14 where !(b.exists && b.isHittable) { app.swipeDown(velocity: .slow) }
            tap(b); tap(app.buttons[done])
        }
        open(["-skipLock", "-tab", "3"]); find(app.buttons["themeLink"]); tap(app.buttons["themeLink"])
        for m in ["light", "dark", "system"] { tap(app.descendants(matching: .any)["theme.\(m)"].firstMatch) }
        open(["-skipLock", "-tab", "3"]); find(app.buttons["Erase all data"]); tap(app.buttons["Erase all data"]); tap(app.buttons["Erase everything"])
        for _ in 0..<8 where !app.staticTexts["0 items · encrypted on this device"].exists { app.swipeDown(velocity: .fast) }
        see("0 items · encrypted on this device")
        find(app.buttons["deleteAccount"]); tap(app.buttons["deleteAccount"]); XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH 'Delete your account'")).firstMatch.waitForExistence(timeout: 60))
    }

    /// An open editor doesn't survive leaving the app for too long (here 3 seconds), and nothing of it may be visible when someone comes back.
    func testLocksWithASheetOpen() {
        open(["-resetPIN", "-awayLimit", "3"]); pin("2580"); pin("2580"); see("My Cards")
        app.buttons["addButton"].tap(); write("field.title", "Half typed")
        leaveTheApp(); sleep(5)
        // Look at these two pictures: nothing of the card may show in the app switcher or when someone comes back.
        let phone = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        phone.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.998)).press(forDuration: 0.1, thenDragTo: phone.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)), withVelocity: .slow, thenHoldForDuration: 1)
        sleep(2); save("app-switcher")
        app.activate(); save("first-moment-back")
        let typed = app.textFields["field.title"]
        see("Enter PIN"); XCTAssertTrue(typed.waitForNonExistence(timeout: 10)); save("locked-after-sheet")
        pin("2580"); see("My Cards")
    }

    /// Someone who comes back soon goes on where they were. Only what was revealed is hidden again.
    func testAQuickReturnNeedsNoPIN() {
        open(["-resetPIN"]); pin("2580"); pin("2580"); see("My Cards")
        app.buttons["addButton"].tap(); write("field.title", "Half typed")
        leaveTheApp(); app.activate()
        XCTAssertTrue(app.textFields["field.title"].waitForExistence(timeout: 60)); XCTAssertEqual(app.textFields["field.title"].value as? String, "Half typed")
        XCTAssertFalse(app.staticTexts["Enter PIN"].exists)
        open(["-openFirst"]); pin("2580"); XCTAssertTrue(app.buttons["turnButton"].waitForExistence(timeout: 60))
        for name in ["CVV/CVC", "PIN"] { find(app.buttons["Show \(name)"]); tap(app.buttons["Show \(name)"]); XCTAssertTrue(app.buttons["Hide \(name)"].waitForExistence(timeout: 10)) }
        leaveTheApp(); app.activate()
        for name in ["CVV/CVC", "PIN"] { XCTAssertTrue(app.buttons["Show \(name)"].waitForExistence(timeout: 60), "\(name) is hidden again"); XCTAssertFalse(app.buttons["Hide \(name)"].exists) }
        XCTAssertFalse(app.staticTexts["Enter PIN"].exists)
    }

    private func leaveTheApp() {
        for _ in 0..<3 where app.state == .runningForeground {   // slow computers take a while, and can miss it
            XCUIDevice.shared.press(.home)
            for _ in 0..<40 where app.state == .runningForeground { sleep(1) }
        }
        XCTAssertNotEqual(app.state, .runningForeground)
    }

    /// Random taps, swipes and typing. Nothing may crash.
    func testRandomTaps() {
        var random = Seeded(20261227)
        for round in 0..<2 {
            open(round == 0 ? ["-skipLock"] : ["-signedOut", "-resetPIN"])
            for step in 0..<130 {
                let spot = app.coordinate(withNormalizedOffset: CGVector(dx: Double.random(in: 0.02...0.98, using: &random), dy: Double.random(in: 0.06...0.95, using: &random)))
                switch Int.random(in: 0..<10, using: &random) {
                case 0: app.swipeUp()
                case 1: app.swipeDown()
                case 2: if app.keyboards.count > 0, app.descendants(matching: .any).matching(NSPredicate(format: "hasKeyboardFocus == true")).count > 0 { app.typeText(["Card", "0000", "🏝️", "a\n"].randomElement(using: &random)!) }
                default: spot.tap()
                }
                if app.state != .runningForeground {   // a link or the camera may open another app; a crash may not happen
                    if app.state == .notRunning { XCTFail("The app stopped in round \(round), step \(step)"); return }
                    app.activate()
                }
            }
            XCTAssertEqual(app.state, .runningForeground)
        }
    }

    // MARK: Hands

    private func open(_ args: [String]) {
        app?.terminate()
        app = XCUIApplication(); app.launchArguments = ["-uitest"] + args; app.launch()
        _ = app.wait(for: .runningForeground, timeout: 10); usleep(500_000)
    }
    private func see(_ text: String, line: UInt = #line) {
        if app.staticTexts[text].firstMatch.waitForExistence(timeout: 60) || app.navigationBars[text].exists { return }
        save("missing-\(line)"); XCTFail("not on screen: \(text)", line: line)
    }
    /// The question has a button with the same name as the one that asked it.
    private func confirmDelete(_ title: String, line: UInt = #line) {
        XCTAssertTrue(app.staticTexts["Delete \"\(title)\"?"].waitForExistence(timeout: 60), "asks before it deletes", line: line); sleep(1)
        guard let yes = app.buttons.matching(identifier: "Delete").allElementsBoundByIndex.last(where: { $0.isHittable }) else { save("no-delete-\(line)"); XCTFail("no Delete in the question", line: line); return }
        yes.tap()
    }
    private func tap(_ e: XCUIElement, line: UInt = #line) {
        guard e.firstMatch.waitForExistence(timeout: 60) else { XCTFail("nothing to tap: \(e)", line: line); return }
        for _ in 0..<50 where !e.firstMatch.isHittable { usleep(200_000) }   // a screen may still be sliding in. What stays covered fails below.
        if !e.firstMatch.isHittable {
            save("covered-\(line)")
            for (n, l) in app.debugDescription.split(separator: "\n").prefix(150).enumerated() { print(String(format: "AUDIT note | covered at %d | %03d %@", Int(line), n, String(l))) }
        }
        e.firstMatch.tap()
    }
    private func flip(_ s: XCUIElement) { s.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap(); usleep(400_000) }
    /// Scrolls down until it can be tapped.
    private func find(_ e: XCUIElement) { for _ in 0..<14 where !(e.firstMatch.exists && e.firstMatch.isHittable) { app.swipeUp(velocity: .slow) } }
    private func cancel() { tap(app.buttons["Cancel"]); usleep(500_000) }
    private func pin(_ digits: String) { for d in digits { tap(app.buttons["key.\(d)"]) } }
    /// The keyboard can lie over the next field. A swipe goes too far on a slow Mac, so this drags just as far as the field is away.
    private func bringIntoSight(_ f: XCUIElement) {
        for _ in 0..<8 where !f.isHittable {
            let screen = app.frame, keys = app.keyboards.firstMatch
            let top = screen.height * 0.2, bottom = (keys.exists ? min(keys.frame.minY, screen.height) : screen.height) - 60
            let middle = (top + bottom) / 2, reach = (bottom - top) / 2
            let away = f.exists ? f.frame.midY - middle : reach   // not drawn yet: further down
            let step = max(-reach, min(reach, away))
            func at(_ y: CGFloat) -> XCUICoordinate { app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: screen.width / 2, dy: y)) }
            at(middle + step / 2).press(forDuration: 0.05, thenDragTo: at(middle - step / 2), withVelocity: .slow, thenHoldForDuration: 0.3)
            sleep(1)
        }
    }
    /// Types like a person who looks at the field: if the text isn't there, clears it and types again.
    /// GitHub's slow Macs lose the keyboard or a letter now and then. A field that never holds the text fails.
    private func write(_ field: String, _ text: String, line: UInt = #line) {
        let f = app.textFields[field].firstMatch
        if f.waitForExistence(timeout: 60), !f.isHittable { bringIntoSight(f) }
        tap(f)
        func typed() -> String { let v = f.value as? String ?? ""; return v == f.placeholderValue ? "" : v }
        func focus() -> Bool {
            for n in 0..<30 { if f.value(forKey: "hasKeyboardFocus") as? Bool == true { return true }; if n % 10 == 9 { f.tap() }; usleep(200_000) }
            return false
        }
        for _ in 0..<4 {
            let old = typed()
            if !old.isEmpty, focus() { f.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: old.count)) }
            if focus() { f.typeText(text) }
            for _ in 0..<20 where typed() != text { usleep(500_000) }   // the screen can lag behind the keys
            if typed() == text { return }
            print("AUDIT note | \(field) says \"\(typed())\" instead of \"\(text)\", typing again")
        }
        save("typed-\(line)"); XCTFail("typed \(text), but \(field) says \(typed())", line: line)
    }
    private func save(_ name: String) {
        guard let folder = env["SCW_PICTURES"] else { return }
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let device = UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone"
        FileManager.default.createFile(atPath: "\(folder)/\(device)-\(name).png", contents: XCUIScreen.main.screenshot().pngRepresentation)
    }
}

/// The same "random" numbers every time, so that a failure can be repeated.
private struct Seeded: RandomNumberGenerator {
    private var state: UInt64
    init(_ seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state; z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9; z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}
