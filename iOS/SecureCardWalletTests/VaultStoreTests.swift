import XCTest
import CryptoKit
import Security
@testable import SecureCardWallet

final class VaultStoreTests: XCTestCase {
    private let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var file: URL { dir.appendingPathComponent("vault.sealed") }
    private let crypto = VaultCrypto(key: SymmetricKey(size: .bits256))
    private var saved: [String: Any] = [:]
    private var savedTombstones: [String: Int64]? { UserDefaults.standard.dictionary(forKey: "sync.tombstones") as? [String: Int64] }

    // The store keeps these two in UserDefaults, which the tests share with the app.
    override func setUp() {
        super.setUp()
        for k in ["sync.tombstones", "sync.restored"] { saved[k] = UserDefaults.standard.object(forKey: k); UserDefaults.standard.removeObject(forKey: k) }
    }
    override func tearDown() {
        for k in ["sync.tombstones", "sync.restored"] { UserDefaults.standard.set(saved[k], forKey: k) }
        try? FileManager.default.removeItem(at: dir)
        super.tearDown()
    }
    private func open() -> VaultStore { VaultStore(dir: dir, loadKey: { self.crypto }) }
    private func note(_ title: String, _ seconds: Double = 100) -> VaultItem { VaultItem(kind: .note, title: title, updated: Date(timeIntervalSince1970: seconds)) }

    // MARK: Keychain
    func testLookupTellsMissingFromUnavailable() {
        XCTAssertEqual(Keychain.Lookup(errSecSuccess, Data([1])), .found(Data([1])))
        XCTAssertEqual(Keychain.Lookup(errSecItemNotFound, nil), .notFound)
        XCTAssertEqual(Keychain.Lookup(errSecInteractionNotAllowed, nil), .unavailable)   // the device is locked
        XCTAssertEqual(Keychain.Lookup(errSecSuccess, nil), .unavailable)
    }
    func testAddNeverReplacesAndSetDoes() {
        let k = "test.keychain"; Keychain.delete(k); defer { Keychain.delete(k) }
        XCTAssertEqual(Keychain.lookup(k), .notFound); XCTAssertNil(Keychain.get(k))
        XCTAssertTrue(Keychain.add(Data([1]), for: k))
        XCTAssertFalse(Keychain.add(Data([2]), for: k)); XCTAssertEqual(Keychain.get(k), Data([1]))
        XCTAssertTrue(Keychain.set(Data([3]), for: k)); XCTAssertEqual(Keychain.lookup(k), .found(Data([3])))
    }
    func testANewKeyIsOnlyMadeWhenThereIsNone() {
        let saved = Data(repeating: 7, count: 32); var stored: [Data] = []
        func load(_ found: Keychain.Lookup, storing: Bool = true) -> Data? {
            VaultCrypto.loadOrCreateKey(found, store: { stored.append($0); return storing })?.withUnsafeBytes { Data($0) }
        }
        XCTAssertEqual(load(.found(saved)), saved); XCTAssertNil(load(.unavailable)); XCTAssertEqual(stored, [])
        XCTAssertNil(load(.notFound, storing: false))   // a key that couldn't be stored isn't used
        let new = load(.notFound); XCTAssertEqual(new?.count, 32); XCTAssertEqual(new, stored.last)
    }

    // MARK: Saving
    func testAChangeThatCouldNotBeSavedIsSavedLater() throws {
        let s = open(); s.upsert(note("First")); XCTAssertFalse(s.saveFailed)
        try FileManager.default.removeItem(at: dir)   // nowhere to write, like on a full device
        s.upsert(note("Second")); XCTAssertTrue(s.saveFailed); s.retrySave(); XCTAssertTrue(s.saveFailed)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        s.retrySave(); XCTAssertFalse(s.saveFailed); XCTAssertEqual(open().items.count, 2)
    }

    // MARK: Loading
    func testNothingIsSavedUntilTheKeyIsAvailable() throws {
        let first = open(), kept = note("Kept"), gone = note("Gone")
        first.upsert(kept); first.upsert(gone); first.delete(gone)
        let bytes = try Data(contentsOf: file), tombstones = first.tombstones
        XCTAssertEqual(tombstones.count, 1); XCTAssertEqual(savedTombstones, tombstones)

        var locked = true
        let s = VaultStore(dir: dir, loadKey: { locked ? nil : self.crypto })
        XCTAssertTrue(s.unavailable); XCTAssertTrue(s.items.isEmpty)
        s.upsert(note("New")); s.delete(kept); s.eraseAll()
        XCTAssertEqual(try Data(contentsOf: file), bytes); XCTAssertEqual(savedTombstones, tombstones)
        s.retryLoad(); XCTAssertTrue(s.unavailable)

        locked = false; s.retryLoad()
        XCTAssertFalse(s.unavailable); XCTAssertEqual(s.items.map(\.title), ["Kept"]); XCTAssertEqual(s.tombstones, tombstones)
        s.upsert(note("New")); XCTAssertEqual(open().items.map(\.title), ["Kept", "New"])
    }
    func testVaultThatCannotBeReadIsLeftInPlace() throws {
        open().upsert(note("Kept")); let bytes = try Data(contentsOf: file)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path)
        let s = open()
        XCTAssertTrue(s.unavailable); XCTAssertTrue(s.items.isEmpty)
        s.upsert(note("New")); XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path), ["vault.sealed"])
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        s.retryLoad(); XCTAssertFalse(s.unavailable); XCTAssertEqual(s.items.map(\.title), ["Kept"])
    }
    func testVaultThatCannotBeOpenedIsKept() throws {
        let other = VaultCrypto(key: SymmetricKey(size: .bits256))
        VaultStore(dir: dir, loadKey: { other }).upsert(note("Old"))
        let old = try Data(contentsOf: file), kept = dir.appendingPathComponent("vault.sealed.unreadable")
        let s = open()
        XCTAssertFalse(s.unavailable); XCTAssertTrue(s.items.isEmpty); XCTAssertEqual(try Data(contentsOf: kept), old)
        s.upsert(note("New")); XCTAssertEqual(open().items.map(\.title), ["New"])

        try crypto.seal(Data("not a list of items".utf8)).write(to: file)
        XCTAssertFalse(open().unavailable)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path).sorted(), ["vault.sealed.unreadable", "vault.sealed.unreadable-2"])
        XCTAssertEqual(try Data(contentsOf: kept), old)   // the earlier one is untouched
    }

    // MARK: Restoring deleted items
    func testRestoringADeletedItem() {
        let s = open(), a = note("A"), id = a.id.uuidString.lowercased()
        s.upsert(a); s.delete(a); XCTAssertNotNil(s.tombstones[id])
        XCTAssertEqual(s.merge([a]).0, 1)
        XCTAssertNil(s.tombstones[id]); XCTAssertEqual(savedTombstones, [:])
        XCTAssertEqual(s.restored, [id]); XCTAssertEqual(open().restored, [id])

        var sent = PortableItem(a); sent.updated = 200_001
        s.clearRestored([id], uploaded: [sent])
        XCTAssertEqual(s.items, [VaultItem(id: a.id, kind: .note, title: "A", updated: Date(timeIntervalSince1970: 200.001))])   // only the time changed
        XCTAssertTrue(s.restored.isEmpty); XCTAssertTrue(open().restored.isEmpty); XCTAssertEqual(open().items, s.items)
        XCTAssertEqual(s.merge([a]).0, 0); XCTAssertTrue(s.restored.isEmpty)   // it was never gone this time
    }
    func testAnEditMadeDuringTheSyncIsKept() {
        let s = open(), a = note("A"); s.merge([a])
        var edited = a; edited.title = "Edited"; s.upsert(edited)
        let now = s.items
        var sent = PortableItem(a); sent.updated = 200_001
        s.clearRestored(s.restored, uploaded: [sent])
        XCTAssertEqual(s.items, now)
    }
    func testDeletingARestoredItemForgetsIt() {
        let s = open(), a = note("A"), b = note("B")
        s.merge([a, b]); s.delete(a)
        XCTAssertEqual(s.restored, [b.id.uuidString.lowercased()])
        s.eraseAll(); XCTAssertTrue(s.restored.isEmpty); XCTAssertTrue(open().restored.isEmpty)
    }
    func testInMemoryStoreSavesNothing() {
        let s = VaultStore(inMemory: true), a = note("A"), b = note("B")
        s.merge([a, b]); s.delete(a)
        XCTAssertFalse(s.unavailable); XCTAssertEqual(s.items, [b])
        XCTAssertNil(UserDefaults.standard.object(forKey: "sync.tombstones")); XCTAssertNil(UserDefaults.standard.object(forKey: "sync.restored"))
    }
}
