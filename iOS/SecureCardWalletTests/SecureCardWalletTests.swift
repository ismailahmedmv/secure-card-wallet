import XCTest
import CryptoKit
@testable import SecureCardWallet

final class SecureCardWalletTests: XCTestCase {
    func testLuhn() {
        XCTAssertTrue(CardLogic.luhnValid("4111 1111 1111 1111"))
        XCTAssertTrue(CardLogic.luhnValid("378282246310005"))
        XCTAssertTrue(CardLogic.luhnValid("5555555555554444"))
        XCTAssertFalse(CardLogic.luhnValid("4111111111111112"))
        XCTAssertFalse(CardLogic.luhnValid("123"))
        XCTAssertFalse(CardLogic.luhnValid(""))
    }
    func testBrand() {
        XCTAssertEqual(CardLogic.brand(for: "4111"), .visa)
        XCTAssertEqual(CardLogic.brand(for: "5555 5555"), .mastercard)
        XCTAssertEqual(CardLogic.brand(for: "2221000000000009"), .mastercard)
        XCTAssertEqual(CardLogic.brand(for: "378282246310005"), .amex)
        XCTAssertEqual(CardLogic.brand(for: "6011000990139424"), .discover)
        XCTAssertEqual(CardLogic.brand(for: "9999"), .generic)
        XCTAssertEqual(CardLogic.brand(for: ""), .generic)
    }
    func testFormatting() {
        XCTAssertEqual(CardLogic.formatted("4111111111111111"), "4111 1111 1111 1111")
        XCTAssertEqual(CardLogic.formatted("41 11-11"), "4111 11")
        XCTAssertEqual(CardLogic.masked("4111111111111111"), "•••• •••• •••• 1111")
        XCTAssertEqual(CardLogic.ending("4111111111111111"), "•••• 1111")
        XCTAssertEqual(ItemEditor.formatExpiry("1229"), "12/29")
        XCTAssertEqual(ItemEditor.formatExpiry("1"), "1")
        XCTAssertEqual(ItemEditor.formatExpiry("12/2"), "12/2")
    }
    func testExpiry() {
        let cal = Calendar(identifier: .gregorian)
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 1))!
        XCTAssertEqual(CardLogic.expiryStatus("11/26", now: now, calendar: cal), .expired)
        XCTAssertEqual(CardLogic.expiryStatus("12/26", now: now, calendar: cal), .soon)
        XCTAssertEqual(CardLogic.expiryStatus("09/29", now: now, calendar: cal), .valid)
        XCTAssertEqual(CardLogic.expiryStatus("13/29", now: now, calendar: cal), .unknown)
        XCTAssertEqual(CardLogic.expiryStatus("abc", now: now, calendar: cal), .unknown)
    }
    func testGenerator() {
        for _ in 0..<100 {
            let p = PasswordGenerator.generate(length: 20)
            XCTAssertEqual(p.count, 20)
            XCTAssertTrue(p.contains(where: \.isUppercase))
            XCTAssertTrue(p.contains(where: \.isLowercase))
            XCTAssertTrue(p.contains(where: \.isNumber))
            XCTAssertTrue(p.contains { PasswordGenerator.symbolSet.contains($0) })
        }
        let simple = PasswordGenerator.generate(length: 12, uppercase: false, digits: false, symbols: false)
        XCTAssertEqual(simple.count, 12)
        XCTAssertTrue(simple.allSatisfy(\.isLowercase))
        XCTAssertNotEqual(PasswordGenerator.generate(), PasswordGenerator.generate())
    }
    func testStrength() {
        XCTAssertEqual(PasswordGenerator.strength("abc"), 0)
        XCTAssertLessThan(PasswordGenerator.strength("password"), 2)
        XCTAssertEqual(PasswordGenerator.strength(PasswordGenerator.generate(length: 20)), 4)
    }
    func testCryptoRoundTrip() throws {
        let c = VaultCrypto(key: SymmetricKey(size: .bits256))
        let d = Data("4111 1111 1111 1111".utf8)
        let sealed = try c.seal(d)
        XCTAssertNotEqual(sealed, d)
        XCTAssertNil(String(data: sealed, encoding: .utf8).flatMap { $0.contains("4111") ? $0 : nil })
        XCTAssertEqual(try c.open(sealed), d)
        XCTAssertThrowsError(try VaultCrypto(key: SymmetricKey(size: .bits256)).open(sealed))
        var tampered = sealed; tampered[tampered.count - 1] ^= 0xFF
        XCTAssertThrowsError(try c.open(tampered))
    }
    func testPINHash() {
        let salt = PINHasher.newSalt()
        XCTAssertEqual(PINHasher.hash("1234", salt: salt), PINHasher.hash("1234", salt: salt))
        XCTAssertNotEqual(PINHasher.hash("1234", salt: salt), PINHasher.hash("1235", salt: salt))
        XCTAssertNotEqual(PINHasher.hash("1234", salt: salt), PINHasher.hash("1234", salt: PINHasher.newSalt()))
    }
    func testChangingThePINAsksForTheCurrentOneFirst() {
        let l = LockManager(); l.setPIN("2468"); defer { l.resetPIN() }
        var c = PINChange()
        func enter(_ pin: String) -> Bool { c.enter(pin, verify: { l.verify($0) }, wait: { l.secondsLeft() }, save: { l.setPIN($0) }) }
        XCTAssertFalse(enter("1111")); XCTAssertEqual(c.step, .current); XCTAssertEqual(c.message, "Incorrect PIN")
        XCTAssertEqual(l.failedAttempts, 1)   // counts like a wrong PIN on the lock screen
        XCTAssertFalse(enter("2468")); XCTAssertEqual(c.step, .new); XCTAssertEqual(c.message, ""); XCTAssertEqual(l.failedAttempts, 0)
        XCTAssertFalse(enter("1357")); XCTAssertEqual(c.step, .confirm)
        XCTAssertFalse(enter("1358")); XCTAssertEqual(c.step, .new); XCTAssertEqual(c.message, "PINs didn't match. Try again.")
        XCTAssertTrue(l.verify("2468"))       // the old PIN works until the new one is saved
        XCTAssertFalse(enter("1357")); XCTAssertTrue(enter("1357"))
        XCTAssertFalse(l.verify("2468")); XCTAssertTrue(l.verify("1357"))

        c = PINChange()
        for _ in 1...5 { XCTAssertFalse(enter("1111")) }
        XCTAssertTrue(c.message.hasPrefix("Too many attempts. Try again in"), c.message)
        XCTAssertFalse(enter("1357")); XCTAssertEqual(c.step, .current); XCTAssertTrue(c.message.hasPrefix("Too many attempts"), c.message)   // not even the right PIN while waiting
    }
    func testPINFieldKeepsFourDigits() {
        XCTAssertEqual(PINChange.digits(""), ""); XCTAssertEqual(PINChange.digits("12"), "12"); XCTAssertEqual(PINChange.digits("1 2a3-45"), "1234")
        XCTAssertEqual(PINChange.digits("１٢3"), "3")   // the lock screen only has the keys 0 to 9
    }
    func testLockManagerPIN() {
        let l = LockManager()
        l.setPIN("2468")
        XCTAssertTrue(l.hasPIN)
        XCTAssertFalse(l.verify("1111")); XCTAssertEqual(l.failedAttempts, 1)
        XCTAssertTrue(l.verify("2468")); XCTAssertEqual(l.failedAttempts, 0)
        l.resetPIN(); XCTAssertFalse(l.hasPIN)
    }
    func testAQuickReturnNeedsNoScan() {
        let l = LockManager(), limit = LockManager.awayLimit
        XCTAssertEqual(limit, 300)
        l.isUnlocked = true; l.comeBack(uptime: 9_000); XCTAssertTrue(l.isUnlocked, "nothing to come back from")
        l.leave(uptime: 1_000); l.comeBack(uptime: 1_000 + limit - 1); XCTAssertTrue(l.isUnlocked)
        l.comeBack(uptime: 9_000); XCTAssertTrue(l.isUnlocked, "time inside the app doesn't count")
        l.leave(uptime: 1_300); l.comeBack(uptime: 1_300 + limit - 1); XCTAssertTrue(l.isUnlocked, "each visit elsewhere counts by itself")
        XCTAssertEqual(l.timesLeft, 2, "what was revealed is hidden each time")
        l.leave(uptime: 2_000); l.comeBack(uptime: 2_000 + limit); XCTAssertFalse(l.isUnlocked)
        l.isUnlocked = true; l.lock(); l.leave(uptime: 3_000); l.comeBack(uptime: 3_001); XCTAssertFalse(l.isUnlocked, "\"Lock now\" stays locked")
        XCTAssertFalse(LockManager().isUnlocked, "a fresh start is locked")
    }
    func testStoreCRUD() {
        let s = VaultStore(inMemory: true, seed: false)
        XCTAssertTrue(s.items.isEmpty)
        var i = VaultItem(kind: .password, title: "Test")
        s.upsert(i); XCTAssertEqual(s.items.count, 1)
        i.title = "Renamed"; s.upsert(i)
        XCTAssertEqual(s.items.count, 1); XCTAssertEqual(s.items.first?.title, "Renamed")
        s.upsert(VaultItem(kind: .password, title: "Alpha", favorite: false))
        s.upsert(VaultItem(kind: .password, title: "Zeta", favorite: true))
        XCTAssertEqual(s.items(of: .password).map(\.title), ["Zeta", "Alpha", "Renamed"])
        s.delete(i); XCTAssertEqual(s.items.count, 2)
        s.eraseAll(); XCTAssertTrue(s.items.isEmpty)
    }
    func testDemoDataValid() {
        for c in VaultStore.demoItems where c.kind == .bankCard { XCTAssertTrue(CardLogic.luhnValid(c.number), c.title) }
        XCTAssertEqual(VaultStore(inMemory: true, seed: true).items.count, VaultStore.demoItems.count)
    }
    func testCodable() throws {
        let items = VaultStore.demoItems
        let back = try JSONDecoder().decode([VaultItem].self, from: JSONEncoder().encode(items))
        XCTAssertEqual(back, items)
    }
    func testNormalizeOnSave() {
        let raw = VaultItem(kind: .bankCard, title: "  Visa ", number: "4111111111111111", expiry: "1230", cvv: "12a3")
        let n = raw.normalized
        XCTAssertEqual(n.title, "Visa"); XCTAssertEqual(n.number, "4111 1111 1111 1111"); XCTAssertEqual(n.expiry, "12/30"); XCTAssertEqual(n.cvv, "123")
        let note = VaultItem(kind: .discountCard, title: "Gym", number: "GYM-1 2")
        XCTAssertEqual(note.normalized.number, "GYM-1 2")
    }
    func testBarcode() { XCTAssertNotNil(BarcodeView.make("GYM-004512")) }

    // MARK: Recovery code + backup
    func testRecoveryCodeFormat() {
        let c = RecoveryCode.generate()
        XCTAssertEqual(c.count, 29)
        XCTAssertEqual(c.split(separator: "-").count, 6)
        XCTAssertTrue(RecoveryCode.isValid(c))
        XCTAssertNotEqual(c, RecoveryCode.generate())
        XCTAssertEqual(RecoveryCode.normalize("abcd-oil0 xyz"), "ABCD0110XYZ")
        XCTAssertFalse(RecoveryCode.isValid("ABCD-EFGH"))
    }
    func testBackupRoundTripAndWrongCode() throws {
        let code = RecoveryCode.generate()
        let items = VaultStore.demoItems
        let data = try BackupCrypto.seal(items: items, uid: "u1", code: code)
        let env = try BackupCrypto.envelope(data)
        XCTAssertEqual(env.uid, "u1"); XCTAssertEqual(env.itemCount, items.count)
        XCTAssertFalse(String(data: data, encoding: .utf8)!.contains("4111"), "plaintext must not leak")
        let p = try BackupCrypto.open(data, code: code.lowercased().replacingOccurrences(of: "-", with: " "))
        XCTAssertEqual(p.items.map(\.id), items.map(\.id)); XCTAssertEqual(p.items.map(\.number), items.map(\.number))
        XCTAssertThrowsError(try BackupCrypto.open(data, code: RecoveryCode.generate())) { XCTAssertEqual($0 as? BackupError, .wrongCode) }
        XCTAssertThrowsError(try BackupCrypto.open(Data("nope".utf8), code: code)) { XCTAssertEqual($0 as? BackupError, .corrupt) }
    }
    func testMergeNewestWins() {
        let store = VaultStore(inMemory: true)
        var a = VaultItem(kind: .note, title: "A"); a.updated = Date(timeIntervalSince1970: 100)
        store.items = [a]
        var newer = a; newer.title = "A2"; newer.updated = Date(timeIntervalSince1970: 200)
        var older = a; older.title = "A0"; older.updated = Date(timeIntervalSince1970: 50)
        let b = VaultItem(kind: .note, title: "B")
        XCTAssertEqual(store.merge([older]).1, 0)
        let r = store.merge([newer, b])
        XCTAssertEqual(r.0, 1); XCTAssertEqual(r.1, 1)
        XCTAssertEqual(store.items.first { $0.id == a.id }?.title, "A2")
    }
    func testMergeIgnoresMillisecondRoundTripNoise() throws {
        // Sub-millisecond timestamps, like Date() produces, must not look newer after a backup round trip.
        let items = (0..<50).map { i -> VaultItem in
            var it = VaultItem(kind: .note, title: "N\(i)")
            it.updated = Date(timeIntervalSince1970: 1_796_000_000 + Double(i) * 0.000_123_7 + 0.000_000_3)
            return it
        }
        let restored = try JSONDecoder.backup.decode([VaultItem].self, from: JSONEncoder.backup.encode(items))
        let store = VaultStore(inMemory: true)
        store.items = items
        let r = store.merge(restored)
        XCTAssertEqual(r.0, 0); XCTAssertEqual(r.1, 0)
    }
    func testLocalProviderBackupAndRestore() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let mgr = BackupManager(overrideProviders: [LocalBackupProvider(dir: dir)])
        let code = RecoveryCode.generate()
        await mgr.backupNow(items: VaultStore.demoItems, uid: "u2", code: code)
        XCTAssertEqual(mgr.status, "Backed up to Test storage")
        let found = await mgr.findExisting(uid: "u2")
        XCTAssertEqual(found?.1.itemCount, VaultStore.demoItems.count)
        let store = VaultStore(inMemory: true)
        let r = try await mgr.restore(from: mgr.allProviders[0], uid: "u2", code: code, into: store)
        XCTAssertEqual(r.0, VaultStore.demoItems.count)
        let none = await mgr.findExisting(uid: "other")
        XCTAssertNil(none)
    }
    func testRevokeAppleRequest() async throws {
        let c = URLSessionConfiguration.ephemeral; c.protocolClasses = [StubServer.self]
        let api = FirebaseAuthREST(apiKey: "k", session: URLSession(configuration: c))
        var sent: (URLRequest, Data)?, reply = (200, "{}")
        StubServer.answer = { sent = ($0, $1); return reply }; defer { StubServer.answer = nil }
        try await api.revokeApple(idToken: "id", authorizationCode: "code")
        XCTAssertEqual(sent?.0.url?.absoluteString, "https://identitytoolkit.googleapis.com/v2/accounts:revokeToken?key=k"); XCTAssertEqual(sent?.0.httpMethod, "POST")
        XCTAssertEqual(sent?.0.timeoutInterval, 10)   // an account deletion waits for it
        XCTAssertEqual(try JSONDecoder().decode([String: String].self, from: XCTUnwrap(sent?.1)), ["providerId": "apple.com", "tokenType": "CODE", "token": "code", "idToken": "id"])
        reply = (400, #"{"error":{"message":"INVALID_ID_TOKEN"}}"#)
        do { try await api.revokeApple(idToken: "id", authorizationCode: "code"); XCTFail("refused") } catch { XCTAssertEqual(error as? AuthError, .server("INVALID_ID_TOKEN")) }
    }
    func testValidation() {
        XCTAssertTrue(Validation.email("a@b.co")); XCTAssertFalse(Validation.email("a@b")); XCTAssertFalse(Validation.email("@b.co"))
        XCTAssertNotNil(Validation.password("short1")); XCTAssertNotNil(Validation.password("longpassword")); XCTAssertNil(Validation.password("longpass12"))
        XCTAssertEqual(AuthError.server("EMAIL_EXISTS").errorDescription, "An account with this email already exists. Sign in instead.")
    }

    // MARK: PIN lockout and erase

    func testPINLockoutSchedule() {
        XCTAssertEqual(LockManager.lockout(afterFailures: 4), 0)
        XCTAssertEqual(LockManager.lockout(afterFailures: 5), 30)
        XCTAssertEqual(LockManager.lockout(afterFailures: 6), 60)
        XCTAssertEqual(LockManager.lockout(afterFailures: 20), 3600)
    }

    func testPINWaitSurvivesRelaunchAndRestart() {
        let l = LockManager(); l.setPIN("2468"); defer { l.setPIN("2468"); l.resetPIN() }
        for _ in 0..<6 { _ = l.verify("1111", uptime: 1_000 + 31 * Double(l.failedAttempts)) }
        let start = 1_000 + 31 * 5.0
        XCTAssertEqual(l.failedAttempts, 6)
        XCTAssertFalse(l.verify("2468", uptime: start + 59)); XCTAssertEqual(l.failedAttempts, 6)   // still waiting, not counted
        XCTAssertEqual(LockManager().secondsLeft(uptime: start + 10), 50)   // relaunch
        for k in ["pin.failed", "pin.wait", "pin.waitStart"] { XCTAssertNotNil(Keychain.get(k), k) }   // beside the PIN, so a reinstall keeps them
        let restarted = LockManager()
        XCTAssertEqual(restarted.secondsLeft(uptime: 5), 60)                // phone restarted: the wait starts again
        XCTAssertTrue(restarted.verify("2468", uptime: 65)); XCTAssertEqual(restarted.failedAttempts, 0)
        XCTAssertEqual(LockManager().secondsLeft(uptime: 66), 0)
    }

    func testDeleteAllLeavesTombstonesSoSyncPropagatesTheErase() {
        let store = VaultStore(inMemory: true)
        let a = VaultItem(kind: .note, title: "A"), b = VaultItem(kind: .password, title: "B")
        store.upsert(a); store.upsert(b)
        store.deleteAll()
        XCTAssertTrue(store.items.isEmpty)
        XCTAssertTrue(Set(store.tombstones.keys).isSuperset(of: [a.id.uuidString.lowercased(), b.id.uuidString.lowercased()]))
        // The next sync must delete the remote copies rather than pull them back.
        let remote = [a, b].map { RemoteRecord(updated: PortableItem.ms($0.updated), deleted: false, box: "x") }
        let plan = SyncPlanner.plan(local: [], tombstones: store.tombstones.filter { k, _ in [a, b].contains { $0.id.uuidString.lowercased() == k } },
                                    remote: Dictionary(uniqueKeysWithValues: zip([a, b].map { $0.id.uuidString.lowercased() }, remote))) { _ in nil }
        XCTAssertTrue(plan.applyLocal.isEmpty)
        XCTAssertEqual(plan.pushDeletes.count, 2)
    }

    // MARK: Ease of use

    func testSearchLooksEverywhereButInSecrets() {
        let card = VaultItem(kind: .bankCard, title: "Everyday Visa", number: "4111 1111 1111 1111", cvv: "739", pin: "4821"), login = VaultItem(kind: .password, title: "Shop", login: "a@example.com", secret: "hidden", website: "visa.example.com")
        for q in ["visa", " VISA ", "11111111", "1111 1111", "1111-1111"] { XCTAssertTrue(card.matches(q), q) }
        for q in ["739", "4821", "zzz"] { XCTAssertFalse(card.matches(q), q) }
        XCTAssertTrue(login.matches("visa")); XCTAssertFalse(login.matches("hidden"))
        let store = VaultStore(inMemory: true); store.upsert(card); store.upsert(login)
        XCTAssertEqual(store.search("visa").map(\.kind), [.bankCard, .password])
    }

    func testOnlyWebPagesOpen() {
        func address(_ s: String) -> String? { VaultItem(kind: .password, website: s).webAddress?.absoluteString }
        XCTAssertEqual(address(" github.com "), "https://github.com"); XCTAssertEqual(address("http://shop.example.com/a?b=1"), "http://shop.example.com/a?b=1")
        for bad in ["", "github", "javascript:alert(1)", "file:///etc/passwd", "tel://123.4", "https://bank.example@evil.example", "not a site.com", "https://"] { XCTAssertNil(address(bad), bad) }
    }

    func testRemindsInTheLastMonth() {
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(identifier: "Indian/Maldives")!
        func day(_ y: Int, _ m: Int, _ d: Int) -> Date { calendar.date(from: DateComponents(year: y, month: m, day: d))! }
        let items = ["09/29", "01/27", "1/2027", "11/26", "01/20", "", "13/30", "ab/cd"].map { VaultItem(kind: .bankCard, title: "x", expiry: $0) } + [VaultItem(kind: .note, expiry: "05/30")]
        XCTAssertEqual(ExpiryReminders.days(items, now: day(2026, 12, 27), calendar: calendar), [day(2027, 1, 1), day(2029, 9, 1)])
    }

    @MainActor func testReminderNamesNoCard() { XCTAssertNil((ExpiryReminders.title + ExpiryReminders.text).rangeOfCharacter(from: .decimalDigits)) }

    func testFourAndSixDigitPINs() {
        let lock = LockManager(); defer { lock.resetPIN() }
        lock.setPIN("2580"); Keychain.delete("pin.length")   // how an older version left it
        XCTAssertEqual(lock.pinLength, 4); XCTAssertTrue(LockManager().verify("2580"), "an older PIN still opens the app")
        lock.setPIN("258025"); XCTAssertEqual(LockManager().pinLength, 6); XCTAssertTrue(lock.verify("258025")); XCTAssertFalse(lock.verify("2580"))
        lock.resetPIN(); XCTAssertEqual(lock.pinLength, 4)
        XCTAssertEqual(PINChange.digits("12345678", most: 6), "123456")
    }

    /// Swiping a card: a good part of the way or a flick turns it over, less falls back.
    @MainActor func testTurningACard() {
        let turn = CardTurn(); XCTAssertFalse(turn.turned)
        turn.drag(30); XCTAssertEqual(turn.degrees, 30); turn.release(30, speed: 0); XCTAssertFalse(turn.turned); XCTAssertEqual(turn.degrees, 0)
        turn.release(-60, speed: 0); XCTAssertTrue(turn.turned); XCTAssertEqual(turn.degrees, -180)
        turn.release(20, speed: -900); XCTAssertTrue(turn.turned, "a flick back the other way")
        turn.release(20, speed: 900); XCTAssertFalse(turn.turned)
        for _ in 0..<3 { turn.flip() }; XCTAssertTrue(turn.turned); XCTAssertEqual(turn.degrees, 540)
        XCTAssertFalse(CardTurn.showsBack(80)); XCTAssertTrue(CardTurn.showsBack(-100)); XCTAssertFalse(CardTurn.showsBack(280)); XCTAssertTrue(CardTurn.showsBack(540))
    }
}
