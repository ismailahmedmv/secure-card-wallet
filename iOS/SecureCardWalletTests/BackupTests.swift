import XCTest
import CryptoKit
@testable import SecureCardWallet

final class BackupTests: XCTestCase {
    private let code = "ABCD-EFGH-JKMN-PQRS-TVWX-YZ01"

    /// A backup file around the given payload JSON, sealed the way both apps do it.
    private func backup(_ payload: String, createdAt: String) throws -> Data {
        let salt = SyncCrypto.randomSalt()
        let box = try AES.GCM.seal(Data(payload.utf8), using: BackupCrypto.key(code: code, salt: salt)).combined!
        return Data(#"{"format":"securecardwallet-backup","version":1,"uid":"u1","createdAt":\#(createdAt),"itemCount":1,"salt":"\#(salt.base64EncodedString())","box":"\#(box.base64EncodedString())"}"#.utf8)
    }
    private func id(_ n: Int) -> UUID { UUID(uuidString: "0f8fad5b-d9cb-469f-a165-70867728950\(n)")! }

    func testOpensAndroidBackup() throws {
        let data = try backup(#"""
        {"version":1,"items":[
          {"id":"0f8fad5b-d9cb-469f-a165-708677289501","kind":"BANK_CARD","title":"Visa","number":"4111 1111 1111 1111","holder":"ALEX MORGAN","expiry":"09/29","cvv":"123","pin":"4821","login":"","secret":"","website":"","notes":"Main card","colorIndex":2,"favorite":true,"updated":1700000000123},
          {"id":"0f8fad5b-d9cb-469f-a165-708677289502","kind":"DISCOUNT_CARD","title":"Gym","number":"GYM-1","holder":"","expiry":"","cvv":"","pin":"","login":"","secret":"","website":"","notes":"","colorIndex":0,"favorite":false,"updated":1700000000124},
          {"id":"0f8fad5b-d9cb-469f-a165-708677289503","kind":"PASSWORD","title":"GitHub","number":"","holder":"","expiry":"","cvv":"","pin":"","login":"a@b.c","secret":"pw","website":"github.com","notes":"","colorIndex":5,"favorite":false,"updated":1700000000125},
          {"id":"not-a-uuid","kind":"NOTE","title":"Skipped"},
          {"id":"0f8fad5b-d9cb-469f-a165-708677289509","kind":"SOMETHING_NEW","title":"Skipped"},
          {"id":"0f8fad5b-d9cb-469f-a165-708677289504","kind":"NOTE"}
        ],"createdAt":1700000000456,"device":"Android"}
        """#, createdAt: "1700000000456")
        let p = try BackupCrypto.open(data, code: code)
        XCTAssertEqual(p.items, [
            VaultItem(id: id(1), kind: .bankCard, title: "Visa", number: "4111 1111 1111 1111", holder: "ALEX MORGAN", expiry: "09/29", cvv: "123", pin: "4821",
                      notes: "Main card", colorIndex: 2, favorite: true, updated: Date(timeIntervalSince1970: 1_700_000_000.123)),
            VaultItem(id: id(2), kind: .discountCard, title: "Gym", number: "GYM-1", updated: Date(timeIntervalSince1970: 1_700_000_000.124)),
            VaultItem(id: id(3), kind: .password, title: "GitHub", login: "a@b.c", secret: "pw", website: "github.com", colorIndex: 5, updated: Date(timeIntervalSince1970: 1_700_000_000.125)),
            VaultItem(id: id(4), kind: .note, updated: Date(timeIntervalSince1970: 0))])
        XCTAssertEqual(p.device, "Android"); XCTAssertEqual(PortableItem.ms(p.createdAt), 1_700_000_000_456)
        XCTAssertEqual(PortableItem.ms(try BackupCrypto.envelope(data).createdAt), 1_700_000_000_456)
    }

    func testOpensOlderBackupWithFractionalDates() throws {
        let data = try backup(#"""
        {"version":1,"items":[{"id":"0F8FAD5B-D9CB-469F-A165-708677289501","kind":"bankCard","title":"Visa","number":"4111","holder":"","expiry":"","cvv":"","pin":"","login":"","secret":"","website":"","notes":"","colorIndex":0,"favorite":false,"updated":1700000000123.4568}],"createdAt":1700000000455.789,"device":"iPhone"}
        """#, createdAt: "1700000000455.789")
        let p = try BackupCrypto.open(data, code: code)
        XCTAssertEqual(p.items, [VaultItem(id: id(1), kind: .bankCard, title: "Visa", number: "4111", updated: Date(timeIntervalSince1970: 1_700_000_000.123))])
        XCTAssertEqual(PortableItem.ms(p.createdAt), 1_700_000_000_456)
        XCTAssertEqual(PortableItem.ms(try BackupCrypto.envelope(data).createdAt), 1_700_000_000_456)
    }

    func testRoundTripWithWholeNumberDates() throws {
        let now = Date(timeIntervalSince1970: 1_700_000_000.4567891)
        let items = ItemKind.allCases.map { VaultItem(kind: $0, title: $0.title, number: "1", holder: "h", expiry: "09/29", cvv: "1", pin: "2", login: "l", secret: "s", website: "w", notes: "n", colorIndex: 3, favorite: true, updated: now) }
        let data = try BackupCrypto.seal(items: items, uid: "u1", code: code, now: now), env = try BackupCrypto.envelope(data)
        let p = try BackupCrypto.open(data, code: code)
        XCTAssertEqual(p.items.map(PortableItem.init), items.map(PortableItem.init))   // everything is the same, to the millisecond

        let box = try AES.GCM.SealedBox(combined: XCTUnwrap(Data(base64Encoded: env.box)))
        let plain = try AES.GCM.open(box, using: BackupCrypto.key(code: code, salt: XCTUnwrap(Data(base64Encoded: env.salt))))
        for json in [String(decoding: data, as: UTF8.self), String(decoding: plain, as: UTF8.self)] {
            XCTAssertTrue(json.contains(#""createdAt":1700000000457"#), json)
            XCTAssertNil(json.range(of: #""(createdAt|updated)":\d+[^\d,}]"#, options: .regularExpression), json)
        }
        let store = VaultStore(inMemory: true); store.items = items
        let r = store.merge(p.items)
        XCTAssertEqual(r.0, 0); XCTAssertEqual(r.1, 0)   // restoring what is already here changes nothing
    }

    @MainActor func testBackupNowIsTrueWhenAPlaceStoredIt() async {
        let works = StubBackup(), fails = StubBackup(); fails.fails = true
        func stored(_ places: [BackupProvider]) async -> Bool { await BackupManager(overrideProviders: places).backupNow(items: [], uid: "u1", code: code) }
        let one = await stored([works]), oneOfTwo = await stored([fails, works]), none = await stored([fails]), nowhere = await stored([])
        XCTAssertEqual([one, oneOfTwo, none, nowhere], [true, true, false, false]); XCTAssertEqual(works.uploads.count, 2)
    }

    @MainActor func testAutoBackupDoesNothingOnceSignedOut() async throws {
        let place = StubBackup(), manager = BackupManager(overrideProviders: [place]), uploaded = expectation(description: "uploaded")
        let store = VaultStore(inMemory: true), sync = SyncManager(disabled: true), leaving = AccountStore(mock: true, signedIn: true)
        place.onUpload = { uploaded.fulfill() }; store.upsert(VaultItem(kind: .note, title: "Mine"))
        manager.scheduleAutoBackup(store: store, account: leaving, sync: sync, delay: 0); leaving.signOut()
        try await Task.sleep(for: .milliseconds(200)); XCTAssertEqual(place.uploads.count, 0)
        manager.scheduleAutoBackup(store: store, account: AccountStore(mock: true, signedIn: true), sync: sync, delay: 0)
        await fulfillment(of: [uploaded], timeout: 5); XCTAssertEqual(place.uploads.count, 1)
    }
}

/// A place for backups that keeps every upload in memory, or refuses it.
final class StubBackup: BackupProvider {
    let name = "Stub", symbol = "internaldrive.fill"
    var fails = false, uploads: [Data] = [], onUpload: () -> Void = {}
    @MainActor func upload(_ data: Data, fileName: String, interactive: Bool) async throws {
        if fails { throw BackupError.unavailable("Not now.") }
        uploads.append(data); onUpload()
    }
    func download(fileName: String, interactive: Bool) async throws -> Data? { uploads.last }
    func remove(fileName: String) async throws { uploads = [] }
}
