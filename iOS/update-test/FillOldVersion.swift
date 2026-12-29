import XCTest
@testable import SecureCardWallet

/// scripts/full-test.sh copies this into the version people have now, and runs it there. It fills the app with made-up
/// cards and settings. Then the new version is installed over it, and AfterUpdateTests looks whether everything is still there.
final class FillOldVersion: XCTestCase {
    func testFill() throws {
        let store = VaultStore(); store.eraseAll()
        VaultStore.demoItems.forEach(store.upsert)
        store.upsert(VaultItem(kind: .note, title: "Unusual ✓ ރާއްޖެ 🏝️", notes: "line 1\nline 2 \"quoted\"")); XCTAssertEqual(store.items.count, 11)
        let gone = VaultItem(kind: .note, title: "Deleted before the update"); store.upsert(gone); store.delete(gone)
        LockManager().setPIN("2580")
        Keychain.set(Data("7K2M-9QXR-4TBD-P3WH-6NVC-8JZE".utf8), for: "recovery.code")
        // Kept under another name, so that the app doesn't start syncing with a made-up account.
        Keychain.set(try JSONEncoder().encode(AuthSession(uid: "old", email: "alex@example.com", provider: "password", idToken: "i", refreshToken: "r", expiresAt: .distantFuture)), for: "test.session")
        let d = UserDefaults.standard
        d.set(true, forKey: "recovery.confirmed"); d.set("glass26", forKey: "theme.style"); d.set("dark", forKey: "theme.mode")
        d.set(false, forKey: "bio"); d.set(false, forKey: "hideOnSwitch"); d.set(false, forKey: "backup.icloud"); d.set(true, forKey: "backup.drive")
        d.synchronize()
    }
}
