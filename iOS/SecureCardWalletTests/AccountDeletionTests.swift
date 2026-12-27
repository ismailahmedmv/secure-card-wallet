import XCTest
@testable import SecureCardWallet

final class AccountDeletionTests: XCTestCase {
    // MARK: The order
    private let access = AccountDeletion.Access(uid: "uid1", email: "a@example.com", token: "tok")
    private var log: [String] = []
    @MainActor private func outcome(prepare: Error? = nil, data: Error? = nil, account: Error? = nil) async -> AccountDeletion.Outcome {
        log = []
        return await AccountDeletion.run(
            prepare: { log.append("prepare"); if let prepare { throw prepare }; return access },
            removeData: { XCTAssertEqual($0, access); log.append("data"); if let data { throw data } },
            deleteAccount: { XCTAssertEqual($0, access); log.append("account"); if let account { throw account } }, wipe: { log.append("wipe") })
    }

    @MainActor func testDeletesTheDataBeforeTheAccountThenWipesTheDevice() async {
        let r = await outcome()
        XCTAssertEqual(r, .done); XCTAssertEqual(log, ["prepare", "data", "account", "wipe"])
    }
    @MainActor func testAnOldSignInAsksToConfirmAndTouchesNothing() async {
        let r = await outcome(prepare: AuthError.server("CREDENTIAL_TOO_OLD_LOGIN_AGAIN"))
        XCTAssertEqual(r, .needsReauth); XCTAssertEqual(log, ["prepare"])
    }
    @MainActor func testAFailureStopsEverythingAfterIt() async {
        let disabled = await outcome(prepare: AuthError.server("USER_DISABLED"))
        XCTAssertEqual(disabled, .failed("This account has been disabled.")); XCTAssertEqual(log, ["prepare"])
        let kept = await outcome(data: FirestoreREST.FSError.http(500, ""))
        XCTAssertEqual(kept, .failed("Couldn't delete all your data, so your account is still here. Try again.")); XCTAssertEqual(log, ["prepare", "data"])
        let offline = await outcome(data: URLError(.notConnectedToInternet))
        XCTAssertEqual(offline, .failed("Couldn't reach the server. Check your connection and try again.")); XCTAssertEqual(log, ["prepare", "data"])
        let tooLate = await outcome(account: AuthError.server("CREDENTIAL_TOO_OLD_LOGIN_AGAIN"))
        XCTAssertEqual(tooLate, .needsReauth); XCTAssertEqual(log, ["prepare", "data", "account"])
    }

    func testRecentSignInUsesTheServersTimes() {
        func recent(_ claims: String) -> Bool {
            let p = Data(claims.utf8).base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
            return AccountDeletion.recentSignIn("e30.\(p).sig")
        }
        XCTAssertTrue(recent(#"{"auth_time":1000,"iat":1239}"#)); XCTAssertFalse(recent(#"{"auth_time":1000,"iat":1240}"#))
        XCTAssertFalse(recent(#"{"iat":1240}"#)); XCTAssertFalse(AccountDeletion.recentSignIn("t"))
    }

    // MARK: With a server
    private let lastSync = UserDefaults.standard.object(forKey: "sync.last")   // the tests share this with the app
    private let cloud = StubCloud(), place = StubBackup(), store = VaultStore(inMemory: true)
    private let account = AccountStore(mock: true, signedIn: true), sync = SyncManager(), shares = ShareCenter()
    private lazy var backup = BackupManager(overrideProviders: [place])
    private var wiped = false
    private let entry = "directory/\(ShareCrypto.emailHash("tester@example.com"))"

    override func setUp() { super.setUp(); XCTAssertTrue(URLProtocol.registerClass(StubServer.self)); StubServer.answer = cloud.answer }
    override func tearDown() {
        URLProtocol.unregisterClass(StubServer.self); StubServer.answer = nil; UserDefaults.standard.set(lastSync, forKey: "sync.last")
        super.tearDown()
    }

    /// A synced and backed-up item, a key pair, a directory entry, and three shares, one of them between two other people.
    @MainActor private func fill() async {
        store.upsert(VaultItem(kind: .note, title: "Mine"))
        await shares.refresh(account: account)
        await sync.syncNow(store: store, account: account)
        await backup.backupNow(items: store.items, uid: "uitest", code: account.recoveryCode ?? "")
        cloud.docs[entry] = ["uid": FirestoreREST.str("uitest")]
        for (id, from, to) in [("sent", "uitest", "bob"), ("received", "bob", "uitest"), ("other", "bob", "eve")] {
            cloud.docs["shares/\(id)"] = ["from": FirestoreREST.str(from), "to": FirestoreREST.str(to)]
        }
        XCTAssertEqual(cloud.docs.count, 7); XCTAssertNotNil(cloud.docs["keys/uitest"]); XCTAssertEqual(place.uploads.count, 1)
    }
    @MainActor private func delete() async {
        await AccountSection.delete(account: account, sync: sync, shares: shares, backup: backup) { self.wiped = true }
        XCTAssertFalse(account.deleting); XCTAssertFalse(sync.busy); XCTAssertFalse(backup.busy)
    }

    @MainActor func testRemovesEverythingOfThisAccountOnly() async {
        await fill()
        await delete()
        XCTAssertEqual(Array(cloud.docs.keys), ["shares/other"]); XCTAssertTrue(place.uploads.isEmpty)
        XCTAssertTrue(wiped); XCTAssertFalse(account.isSignedIn); XCTAssertNil(account.errorMessage)
    }

    /// An account that never shared has no directory entry, and one with the same email may belong to someone else. The server refuses to delete either.
    @MainActor func testLeavesOutADirectoryEntryThatIsNotThisAccounts() async {
        await delete()
        XCTAssertTrue(wiped)

        cloud.docs[entry] = ["uid": FirestoreREST.str("someone")]; wiped = false
        cloud.refuse = { method, path in method == "DELETE" && path.hasPrefix("directory/") }
        await AccountSection.delete(account: AccountStore(mock: true, signedIn: true), sync: sync, shares: shares, backup: backup) { self.wiped = true }
        XCTAssertTrue(wiped); XCTAssertEqual(cloud.docs.count, 1)
    }

    @MainActor func testKeepsTheAccountWhenSomethingCouldNotBeDeleted() async {
        await fill()
        for refused in ["directory/", "shares/sent", "keys/", "vaults/uitest/items/"] {
            cloud.refuse = { method, path in method == "DELETE" && path.hasPrefix(refused) }
            await delete()
            XCTAssertFalse(wiped, refused); XCTAssertTrue(account.isSignedIn, refused); XCTAssertEqual(place.uploads.count, 1, refused)
            XCTAssertEqual(account.errorMessage, "Couldn't delete all your data, so your account is still here. Try again.", refused)
        }
        cloud.refuse = { _, _ in false }; cloud.offline = true
        await delete()
        XCTAssertFalse(wiped); XCTAssertEqual(account.errorMessage, "Couldn't reach the server. Check your connection and try again.")

        cloud.offline = false   // the person keeps the account after all: the next sync puts everything back
        await shares.refresh(account: account)
        let synced = await sync.syncNow(store: store, account: account)
        XCTAssertTrue(synced); XCTAssertEqual(cloud.items.count, 1); XCTAssertNotNil(cloud.docs["keys/uitest"])
        await delete()
        XCTAssertTrue(wiped); XCTAssertEqual(Array(cloud.docs.keys), ["shares/other"])
    }

    /// While the account is being deleted, the app may want to sync, publish its sharing key or back up.
    @MainActor func testNothingIsPutBackMeanwhile() async {
        await fill()
        let asked = expectation(description: "asked for the items"), go = DispatchSemaphore(value: 0)
        cloud.beforeList = { asked.fulfill(); go.wait() }
        let deleting = Task { await delete() }
        await fulfillment(of: [asked], timeout: 5)
        XCTAssertTrue(account.deleting); XCTAssertNil(cloud.docs["keys/uitest"])
        let refreshing = Task { await shares.refresh(account: account) }
        backup.scheduleAutoBackup(items: { [account, store] in account.isSignedIn ? store.items : nil }, uid: "uitest", code: "x", delay: 0)
        try? await Task.sleep(for: .milliseconds(200))
        let synced = await sync.syncNow(store: store, account: account); XCTAssertFalse(synced)
        go.signal()
        await deleting.value; await refreshing.value
        try? await Task.sleep(for: .milliseconds(300))
        XCTAssertTrue(wiped); XCTAssertEqual(Array(cloud.docs.keys), ["shares/other"]); XCTAssertTrue(place.uploads.isEmpty)
    }

    @MainActor func testWaitsForARunningSyncAndBackup() async throws {
        sync.busy = true; backup.busy = true
        let deleting = Task { await delete() }
        try await Task.sleep(for: .milliseconds(250)); XCTAssertFalse(wiped); sync.busy = false
        try await Task.sleep(for: .milliseconds(250)); XCTAssertFalse(wiped); backup.busy = false
        await deleting.value
        XCTAssertTrue(wiped)
    }
}
