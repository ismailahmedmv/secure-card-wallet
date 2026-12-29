import XCTest
import AuthenticationServices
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

    private func token(_ claims: String) -> String {
        let p = Data(claims.utf8).base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        return "t.\(p).sig"   // StubServer answers requests with it
    }
    func testRecentSignInUsesTheServersTimes() {
        func recent(_ claims: String) -> Bool { AccountDeletion.recentSignIn(token(claims)) }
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
    @MainActor private func delete(_ other: AccountStore? = nil) async {
        let account = other ?? account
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
        backup.scheduleAutoBackup(store: store, account: account, sync: sync, delay: 0)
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

    // MARK: The "Sign in with Apple" link
    private var asked: [String] = []                   // the requests to the sign-in server, in order
    private var ended: [[String: String]] = []         // what the ones that end the link contained
    private var left = 0                               // how many documents and backups there still were then
    private var reply: (Int, String)? = (200, "{}")    // the answer to them, or nil for no connection
    private var confirmedAs = "uitest"                 // the account that signing in again belongs to

    /// The same account with the given sign-in methods and a server for signing in. The last sign-in was `age` seconds ago.
    private func signedIn(_ methods: [String], age: Int = 10) -> AccountStore {
        var age = age
        StubServer.answer = { [self] request, body in
            guard let url = request.url, url.host != "firestore.googleapis.com" else { return cloud.answer(request, body) }
            asked.append(url.lastPathComponent)
            switch url.lastPathComponent {
            case "token": return (200, #"{"id_token":"\#(token(age: age))","refresh_token":"r","expires_in":"3600"}"#)
            case "accounts:signInWithPassword", "accounts:signInWithIdp":
                age = 0; return (200, #"{"idToken":"new","refreshToken":"r","expiresIn":"3600","localId":"\#(confirmedAs)"}"#)
            case "accounts:revokeToken":
                left = cloud.docs.count + place.uploads.count; ended.append((try? JSONDecoder().decode([String: String].self, from: body)) ?? [:]); return reply
            default: return (200, "{}")
            }
        }
        let a = AccountStore(session: AuthSession(uid: "uitest", email: "tester@example.com", provider: methods[0], idToken: "old", refreshToken: "r", expiresAt: .distantPast),
                             api: FirebaseAuthREST(apiKey: "k"))
        a.providers = methods
        return a
    }
    private func token(age: Int) -> String { token(#"{"auth_time":1000,"iat":\#(1000 + age)}"#) }

    private func assertDeleted(_ account: AccountStore, _ note: String = "", line: UInt = #line) {
        XCTAssertTrue(wiped, note, line: line); XCTAssertFalse(account.isSignedIn, note, line: line)
        XCTAssertFalse(account.needsReauth, note, line: line); XCTAssertNil(account.errorMessage, note, line: line)
        XCTAssertEqual(Array(cloud.docs.keys), ["shares/other"], note, line: line); XCTAssertTrue(place.uploads.isEmpty, note, line: line)
    }
    /// The person is asked to confirm it's them, with Apple first or not, and nothing has been deleted.
    private func assertAsks(_ account: AccountStore, appleFirst: Bool = true, _ note: String = "", line: UInt = #line) {
        XCTAssertTrue(account.needsReauth, note, line: line); XCTAssertEqual(account.appleFirst, appleFirst, note, line: line)
        XCTAssertFalse(wiped, note, line: line); XCTAssertTrue(account.isSignedIn, note, line: line); XCTAssertNil(account.errorMessage, note, line: line)
        XCTAssertEqual(cloud.docs.count, 7, note, line: line); XCTAssertEqual(place.uploads.count, 1, note, line: line)
        XCTAssertFalse(asked.contains("accounts:revokeToken"), note, line: line); XCTAssertFalse(asked.contains("accounts:delete"), note, line: line)
    }

    @MainActor func testTheLinkIsEndedBeforeAnythingIsDeleted() async {
        await fill(); let apple = signedIn(["apple.com"]); apple.keep(appleCode: "code")
        await delete(apple)
        XCTAssertEqual(ended, [["providerId": "apple.com", "tokenType": "CODE", "token": "code", "idToken": token(age: 10)]]); XCTAssertEqual(left, 8)
        XCTAssertEqual(asked, ["token", "accounts:revokeToken", "accounts:delete"]); assertDeleted(apple)
    }

    /// Refused, an answer that makes no sense, or no connection. Some of these refusals would stop the deletion if they came from another step.
    @MainActor func testTheAccountIsDeletedEvenIfTheLinkCannotBeEnded() async {
        await fill(); let docs = cloud.docs, uploads = place.uploads
        func refused(_ code: String) -> (Int, String) { (400, #"{"error":{"message":"\#(code)"}}"#) }
        let replies: [(Int, String)?] = [refused("INVALID_IDP_RESPONSE"), refused("INVALID_ID_TOKEN"), refused("CREDENTIAL_TOO_OLD_LOGIN_AGAIN"), (500, ""), (200, "?"), nil]
        for (n, answer) in replies.enumerated() {
            cloud.docs = docs; place.uploads = uploads; wiped = false; asked = []; reply = answer
            let apple = signedIn(["apple.com"]); apple.keep(appleCode: "code")
            await delete(apple)
            assertDeleted(apple, "reply \(n)"); XCTAssertEqual(asked, ["token", "accounts:revokeToken", "accounts:delete"], "reply \(n)")
        }
    }

    /// The last sign-in is recent enough, but there is no code from it, for example because the app was closed since then.
    @MainActor func testWithoutACodeThePersonIsAskedToConfirmWithApple() async {
        await fill(); let apple = signedIn(["apple.com"])
        await delete(apple); assertAsks(apple)

        let cancelled = await apple.reauthenticate(apple: .failure(ASAuthorizationError(.canceled)), rawNonce: "n"); XCTAssertFalse(cancelled)
        apple.needsReauth = false   // the person closed the question, and tries again
        await delete(apple); assertAsks(apple)

        confirmedAs = "someone"
        let someoneElse = await apple.reauthenticate(appleToken: "apple", code: "theirs", rawNonce: "n"); XCTAssertFalse(someoneElse); XCTAssertNotNil(apple.errorMessage)
        await delete(apple); assertAsks(apple)

        confirmedAs = "uitest"
        let confirmed = await apple.reauthenticate(appleToken: "apple", code: "mine", rawNonce: "n"); XCTAssertTrue(confirmed); XCTAssertFalse(apple.needsReauth)
        await delete(apple); assertDeleted(apple); XCTAssertEqual(ended.map { $0["token"] }, ["mine"]); XCTAssertEqual(ended.first?["idToken"], token(age: 0))
    }

    /// Only confirming with Apple gives a code, and not always. The person is asked once at most.
    @MainActor func testAnyOtherAnswerIsEnoughToGoOn() async {
        await fill(); let docs = cloud.docs, uploads = place.uploads
        let answers: [(String, Bool, (AccountStore) async -> Bool)] = [
            ("password", true, { await $0.reauthenticate(password: "pw") }),
            ("Apple without a code", true, { await $0.reauthenticate(appleToken: "apple", code: nil, rawNonce: "n") }),
            ("Apple isn't available", false, { await $0.reauthenticate(apple: .failure(ASAuthorizationError(.failed)), rawNonce: "n") })]
        for (name, confirms, answer) in answers {
            cloud.docs = docs; place.uploads = uploads; wiped = false; asked = []
            let both = signedIn(["password", "apple.com"])
            await delete(both); assertAsks(both, name)
            let confirmed = await answer(both); XCTAssertEqual(confirmed, confirms, name); both.needsReauth = false
            await delete(both); assertDeleted(both, name)
        }
        XCTAssertTrue(ended.isEmpty)
    }

    /// Something else couldn't be deleted after the code was used. The next try goes on without a code and doesn't ask for one.
    @MainActor func testACodeIsUsedOnce() async {
        await fill(); let apple = signedIn(["apple.com"]); apple.keep(appleCode: "code"); cloud.refuse = { method, _ in method == "DELETE" }
        await delete(apple)
        XCTAssertFalse(wiped); XCTAssertEqual(apple.errorMessage, "Couldn't delete all your data, so your account is still here. Try again."); XCTAssertEqual(ended.count, 1)
        cloud.refuse = { _, _ in false }
        await delete(apple); assertDeleted(apple); XCTAssertEqual(ended.count, 1)
    }

    @MainActor func testACodeIsGoodForFourMinutes() async {
        await fill(); let apple = signedIn(["apple.com"])
        apple.keep(appleCode: "old", received: Date(timeIntervalSinceNow: -241))
        await delete(apple); assertAsks(apple)
        apple.keep(appleCode: "newer", received: Date(timeIntervalSinceNow: -200))
        await delete(apple); XCTAssertEqual(ended.map { $0["token"] }, ["newer"])
    }

    @MainActor func testSigningOutForgetsTheCodeAndTheAnswer() async {
        await fill(); let account = signedIn(["apple.com"])
        let confirmed = await account.reauthenticate(appleToken: "apple", code: "code", rawNonce: "n"); XCTAssertTrue(confirmed)
        account.signOut(); await account.email(signUp: false, email: "tester@example.com", password: "pw")
        XCTAssertTrue(account.isSignedIn); XCTAssertFalse(account.usesApple)
        account.providers = ["password", "apple.com"]
        await delete(account); assertAsks(account)
    }

    /// An old sign-in is still the only reason to ask someone who doesn't use Apple. An account that has a code already is asked the same way.
    @MainActor func testWithoutAppleNothingChanges() async {
        await fill()
        let old = signedIn(["google.com", "password"], age: 3600), oldApple = signedIn(["apple.com"], age: 3600); oldApple.keep(appleCode: "code")
        for account in [old, oldApple] { await delete(account); assertAsks(account, appleFirst: false) }

        asked = []; let recent = signedIn(["google.com", "password"]); recent.keep(appleCode: "code")   // Apple was removed as a sign-in method since
        await delete(recent); assertDeleted(recent); XCTAssertEqual(asked, ["token", "accounts:delete"])
    }

    @MainActor func testAMockAccountSendsNothing() async {
        await fill(); _ = signedIn(["apple.com"]); account.providers = ["apple.com"]; account.keep(appleCode: "code")
        await delete(); assertDeleted(account); XCTAssertTrue(asked.isEmpty)
    }
}
