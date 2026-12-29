import XCTest
import Observation
@testable import SecureCardWallet

final class SyncTests: XCTestCase {
    private func p(_ id: String, _ u: Int64, title: String = "x") -> PortableItem {
        var i = PortableItem(VaultItem(kind: .bankCard, title: title)); i.id = id; i.updated = u; return i
    }
    private func rec(_ item: PortableItem?, _ u: Int64, deleted: Bool = false) -> RemoteRecord {
        RemoteRecord(updated: u, deleted: deleted, box: item.flatMap { try? JSONEncoder().encode($0) }.map { String(decoding: $0, as: UTF8.self) } ?? "")
    }
    private let dec: (RemoteRecord) -> PortableItem? = { try? JSONDecoder().decode(PortableItem.self, from: Data($0.box.utf8)) }

    func testPortableRoundTripAndAndroidJSON() throws {
        let v = VaultItem(kind: .password, title: "GitHub", login: "a@b.c", secret: "pw", favorite: true)
        let back = try XCTUnwrap(PortableItem(v).vaultItem)
        XCTAssertEqual(back.id, v.id); XCTAssertEqual(back.secret, "pw"); XCTAssertTrue(back.favorite)
        let android = #"{"id":"0f8fad5b-d9cb-469f-a165-70867728950e","kind":"discountCard","title":"Gym","number":"G1","updated":1700000000000}"#
        let a = try XCTUnwrap(try JSONDecoder().decode(PortableItem.self, from: Data(android.utf8)).vaultItem)
        XCTAssertEqual(a.kind, .discountCard); XCTAssertEqual(a.number, "G1"); XCTAssertEqual(a.cvv, "")
    }

    func testAccountNumberSurvivesAnEditInAnOlderVersion() throws {
        var mine = p("a", 5); mine.account = "7730 0001"
        // What an older version sends: the same JSON without the field.
        let old = RemoteRecord(updated: 9, deleted: false, box: #"{"id":"a","kind":"bankCard","title":"Renamed","updated":9}"#)
        let plan = SyncPlanner.plan(local: [mine], tombstones: [:], remote: ["a": old], decrypt: dec)
        XCTAssertEqual(plan.applyLocal.map(\.title), ["Renamed"]); XCTAssertEqual(plan.applyLocal.map(\.account), ["7730 0001"])
        XCTAssertEqual(plan.push, plan.applyLocal); XCTAssertEqual(plan.push.map(\.updated), [10])
        // Nothing more to do afterwards.
        let after = SyncPlanner.plan(local: plan.applyLocal, tombstones: [:], remote: ["a": rec(plan.push[0], 10)], decrypt: dec)
        XCTAssertTrue(after.applyLocal.isEmpty && after.push.isEmpty)
        // Emptied on purpose in this version: it stays empty.
        var empty = mine; empty.account = ""; empty.updated = 9
        let emptied = SyncPlanner.plan(local: [mine], tombstones: [:], remote: ["a": rec(empty, 9)], decrypt: dec)
        XCTAssertEqual(emptied.applyLocal.map(\.account), [""]); XCTAssertTrue(emptied.push.isEmpty)
    }

    func testAccountNumberIsSavedSharedAndRestored() throws {
        let v = VaultItem(kind: .bankCard, title: "Visa", account: "7730 0001", updated: Date(timeIntervalSince1970: 5))
        XCTAssertEqual(PortableItem(v).vaultItem?.account, "7730 0001")
        XCTAssertEqual(try JSONDecoder().decode(SharePayload.self, from: JSONEncoder().encode(SharePayload(v))).vaultItem?.account, "7730 0001")
        XCTAssertEqual(try JSONDecoder().decode([VaultItem].self, from: JSONEncoder().encode([v])), [v])
        // A vault saved by an earlier version has no such field and must still open.
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(v)) as? [String: Any]); json["account"] = nil
        let old = try JSONDecoder().decode(VaultItem.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(old.title, "Visa"); XCTAssertEqual(old.account, "")
        let store = VaultStore(inMemory: true); store.applySync(upserts: [v], removing: [])
        var newer = old; newer.title = "Newer"; newer.updated = Date(timeIntervalSince1970: 9); store.merge([newer])
        XCTAssertEqual(store.items.map(\.title), ["Newer"]); XCTAssertEqual(store.items.map(\.account), ["7730 0001"])
        XCTAssertTrue(v.matches("77300001"))
    }

    func testNewestWinsBothWays() {
        let local = [p("a", 100, title: "local-new"), p("b", 50, title: "local-old")]
        let remote = ["a": rec(p("a", 90, title: "remote-old"), 90), "b": rec(p("b", 60, title: "remote-new"), 60), "c": rec(p("c", 10, title: "remote-only"), 10)]
        let plan = SyncPlanner.plan(local: local, tombstones: [:], remote: remote, decrypt: dec)
        XCTAssertEqual(plan.push.map(\.id), ["a"])
        XCTAssertEqual(plan.applyLocal.map(\.title), ["remote-new", "remote-only"])
    }

    func testWhatChangedHereMeanwhileStays() {
        let same = VaultItem(kind: .note, title: "same"), edited = VaultItem(kind: .note, title: "a"), deleted = VaultItem(kind: .note, title: "gone"), added = VaultItem(kind: .note, title: "new")
        var later = edited; later.title = "b"
        XCTAssertEqual(SyncPlanner.changedMeanwhile(before: [same, edited, deleted], now: [same, later, added]), Set([edited, deleted, added].map { $0.id.uuidString.lowercased() }))
    }

    func testDeletionsPropagate() {
        let plan = SyncPlanner.plan(local: [p("a", 10)], tombstones: ["b": 200, "d": 5],
                                    remote: ["a": rec(nil, 20, deleted: true), "b": rec(p("b", 100), 100), "d": rec(p("d", 50, title: "edited later"), 50)], decrypt: dec)
        XCTAssertEqual(plan.removeLocal, ["a"])            // deleted elsewhere after our last edit
        XCTAssertEqual(plan.pushDeletes, ["b": 200])       // our delete is newer
        XCTAssertEqual(plan.applyLocal.map(\.title), ["edited later"])  // edit elsewhere beats older delete
    }

    func testRestoredItemIsUploadedAgain() {
        let deleted = ["a": rec(nil, 200, deleted: true)]
        let plan = SyncPlanner.plan(local: [p("a", 100)], tombstones: [:], remote: deleted, restored: ["a"], decrypt: dec)
        XCTAssertEqual(plan, SyncPlan(push: [p("a", 201)]))                 // just newer than the delete
        XCTAssertEqual(SyncPlanner.plan(local: [p("a", 300)], tombstones: [:], remote: deleted, restored: ["a"], decrypt: dec), SyncPlan(push: [p("a", 300)]))
        let sent = p("a", 201)
        XCTAssertEqual(SyncPlanner.plan(local: [sent], tombstones: [:], remote: ["a": rec(sent, 201)], decrypt: dec), SyncPlan())   // the next sync has nothing to do
    }

    func testDeletedItemThatWasNotRestoredIsRemoved() {
        let plan = SyncPlanner.plan(local: [p("a", 100)], tombstones: [:], remote: ["a": rec(nil, 200, deleted: true)], restored: ["b"], decrypt: dec)
        XCTAssertEqual(plan, SyncPlan(removeLocal: ["a"]))
    }

    func testUndecryptableIsNeverApplied() {
        let plan = SyncPlanner.plan(local: [], tombstones: [:], remote: ["z": RemoteRecord(updated: 1, deleted: false, box: "garbage")], decrypt: dec)
        XCTAssertTrue(plan.applyLocal.isEmpty)
    }

    func testCompleteOnlyWhenTheServerHasEverything() {
        let a = p("a", 100), b = p("b", 50)
        func complete(_ local: [PortableItem], tombstones: [String: Int64] = [:], remote: [String: RemoteRecord] = [:], uploaded: SyncPlan = SyncPlan()) -> Bool {
            SyncPlanner.isComplete(local: local, tombstones: tombstones, remote: remote, uploaded: uploaded, decrypt: dec)
        }
        XCTAssertTrue(complete([]))
        XCTAssertTrue(complete([a, b], remote: ["b": rec(b, 50)], uploaded: SyncPlan(push: [a])))    // one uploaded now, one was there already
        XCTAssertTrue(complete([], remote: ["b": rec(b, 50)], uploaded: SyncPlan(pushDeletes: ["b": 60])))
        XCTAssertFalse(complete([a, b], remote: ["b": rec(b, 50)]))                                  // a was added during the sync
        XCTAssertFalse(complete([p("a", 120)], uploaded: SyncPlan(push: [a])))                       // a was edited during the sync
        XCTAssertFalse(complete([], tombstones: ["b": 60], remote: ["b": rec(b, 50)]))               // b was deleted during the sync
        XCTAssertFalse(complete([], tombstones: ["a": 110], uploaded: SyncPlan(push: [a])))          // so was a, right after its upload
        XCTAssertFalse(complete([a], remote: ["a": RemoteRecord(updated: 100, deleted: false, box: "garbage")]))
        XCTAssertFalse(complete([a], remote: ["a": rec(nil, 100, deleted: true)]))
    }

    func testCryptoAndCodeCheck() throws {
        let salt = SyncCrypto.randomSalt(), code = RecoveryCode.generate()
        let meta = SyncManager.Meta(salt: salt, check: try SyncCrypto.seal(SyncCrypto.checkPlain, SyncCrypto.key(code: code, salt: salt)))
        XCTAssertTrue(SyncManager.verify(code: code.lowercased(), meta: meta))
        XCTAssertFalse(SyncManager.verify(code: RecoveryCode.generate(), meta: meta))
    }

    func testLookUpRemoteTellsNoneFromFailed() async {
        XCTAssertTrue(URLProtocol.registerClass(StubServer.self)); defer { URLProtocol.unregisterClass(StubServer.self) }
        func look(_ reply: (Int, String)?, disabled: Bool = false, signedIn: Bool = true) async -> String {
            StubServer.reply = reply
            switch await SyncManager(disabled: disabled).lookUpRemote(account: AccountStore(mock: true, signedIn: signedIn)) {
            case .found(let meta): return "found \(meta.check)"
            case .none: return "none"
            case .failed: return "failed"
            }
        }
        let vault = #"{"fields":{"salt":{"stringValue":"AAAA"},"check":{"stringValue":"c"}}}"#
        let cases: [(reply: (Int, String)?, want: String)] = [((200, vault), "found c"), ((404, "{}"), "none"), ((200, #"{"fields":{}}"#), "failed"),   // damaged, not missing: a new wallet would lock the other devices out
                                                              ((503, ""), "failed"), ((401, "{}"), "failed"), (nil, "failed")]
        for c in cases { let got = await look(c.reply); XCTAssertEqual(got, c.want, "\(String(describing: c.reply))") }
        let off = await look(nil, disabled: true), signedOut = await look((200, vault), signedIn: false)
        XCTAssertEqual(off, "none"); XCTAssertEqual(signedOut, "failed")
    }

    // MARK: Syncing with a server
    private let original = ["sync.last", "sync.joined", "switch.sync"].map { ($0, UserDefaults.standard.object(forKey: $0)) }   // the tests share these with the app
    private let account = AccountStore(mock: true, signedIn: true), store = VaultStore(inMemory: true), sync = SyncManager()
    private func connect(_ cloud: StubCloud) {
        XCTAssertTrue(URLProtocol.registerClass(StubServer.self)); StubServer.answer = cloud.answer
        RemoteSwitches.session = .shared   // only the shared session asks StubServer
        addTeardownBlock { RemoteSwitches.session = URLSession(configuration: .ephemeral) }
    }
    override func tearDown() {
        URLProtocol.unregisterClass(StubServer.self); StubServer.answer = nil
        for (key, value) in original { UserDefaults.standard.set(value, forKey: key) }
        super.tearDown()
    }

    @MainActor func testSyncNowIsTrueOnceEverythingIsUploaded() async {
        let cloud = StubCloud(); connect(cloud)
        let nothing = await sync.syncNow(store: store, account: account)
        XCTAssertTrue(nothing)
        let kept = VaultItem(kind: .note, title: "Kept"), gone = VaultItem(kind: .note, title: "Gone")
        store.upsert(kept); store.upsert(gone)
        let added = await sync.syncNow(store: store, account: account)
        XCTAssertTrue(added); XCTAssertEqual(cloud.items.count, 2)

        store.delete(gone)
        let deleted = await sync.syncNow(store: store, account: account)
        XCTAssertTrue(deleted); XCTAssertTrue(store.tombstones.isEmpty)

        let other = VaultStore(inMemory: true)   // a second device: what it downloads is on the server too
        let downloaded = await SyncManager().syncNow(store: other, account: account)
        XCTAssertTrue(downloaded); XCTAssertEqual(other.items.map(\.title), ["Kept"])
    }

    @MainActor func testSyncNowIsFalseWhenItCannotUploadEverything() async {
        let cloud = StubCloud(); connect(cloud)
        store.upsert(VaultItem(kind: .note, title: "Mine"))
        func syncs(_ manager: SyncManager? = nil, _ who: AccountStore? = nil) async -> Bool { await (manager ?? sync).syncNow(store: store, account: who ?? account) }

        cloud.offline = true
        let offline = await syncs(); cloud.offline = false
        cloud.refuse = { method, path in method == "PATCH" && path.contains("/items/") }
        let refused = await syncs(); cloud.refuse = { _, _ in false }
        let off = await syncs(SyncManager(disabled: true)), signedOut = await syncs(nil, AccountStore(mock: true))
        sync.busy = true
        let busy = await syncs(); XCTAssertTrue(sync.busy); sync.busy = false
        XCTAssertEqual([offline, refused, off, signedOut, busy], Array(repeating: false, count: 5)); XCTAssertTrue(cloud.items.isEmpty)

        let once = await syncs(); XCTAssertTrue(once)
        let id = store.items[0].id.uuidString.lowercased()
        cloud.docs["vaults/uitest/items/\(id)"]?["box"] = FirestoreREST.str("garbage")
        let unreadable = await syncs(); XCTAssertFalse(unreadable)

        account.storeRecoveryCode(RecoveryCode.generate(), confirmed: true)
        let otherCode = await syncs(); XCTAssertFalse(otherCode); XCTAssertTrue(sync.needsCode)
    }

    @MainActor func testSyncWhenFreeWaitsForTheRunningSync() async throws {
        let cloud = StubCloud(); connect(cloud)
        store.upsert(VaultItem(kind: .note, title: "Mine"))
        sync.busy = true
        let waiting = Task { await sync.syncWhenFree(store: store, account: account) }
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertTrue(cloud.docs.isEmpty)
        sync.busy = false
        let done = await waiting.value
        XCTAssertTrue(done); XCTAssertEqual(cloud.items.count, 1)
    }

    /// The device was wiped while its items were being downloaded: they must not come back.
    @MainActor func testSigningOutDuringASyncLeavesTheDeviceEmpty() async {
        let cloud = StubCloud(); connect(cloud)
        store.upsert(VaultItem(kind: .note, title: "Mine"))
        let first = await sync.syncNow(store: store, account: account); XCTAssertTrue(first)

        let device = VaultStore(inMemory: true), asked = expectation(description: "asked for the items"), wiped = DispatchSemaphore(value: 0)
        cloud.beforeList = { asked.fulfill(); wiped.wait() }
        let running = Task { await sync.syncNow(store: device, account: account) }
        await fulfillment(of: [asked], timeout: 5)
        account.signOut(); wiped.signal()
        let done = await running.value
        XCTAssertFalse(done); XCTAssertTrue(device.items.isEmpty)
    }

    /// The remote switch only pauses syncing: a new device must still find the account's synced wallet, and deleting that must still work.
    @MainActor func testTheRemoteSwitchOnlyPausesSyncing() async {
        let cloud = StubCloud(), uiTests = SyncManager(disabled: true); connect(cloud)
        let saved = UserDefaults.standard.object(forKey: "switch.sync")   // the tests share this with the app
        defer { UserDefaults.standard.set(saved, forKey: "switch.sync") }
        func look(_ manager: SyncManager, _ who: AccountStore) async -> String {
            switch await manager.lookUpRemote(account: who) { case .found: "found"; case .none: "none"; case .failed: "failed" }
        }

        UserDefaults.standard.set(true, forKey: "switch.sync")
        store.upsert(VaultItem(kind: .note, title: "Mine"))
        let on = await sync.syncNow(store: store, account: account)
        UserDefaults.standard.set(false, forKey: "switch.sync")
        store.upsert(VaultItem(kind: .note, title: "Later"))
        let off = await sync.syncNow(store: store, account: account)
        XCTAssertTrue(on); XCTAssertFalse(off); XCTAssertEqual(cloud.items.count, 1)

        let found = await look(sync, account), signedOut = await look(sync, AccountStore(mock: true)), inUITests = await look(uiTests, account)
        XCTAssertEqual([found, signedOut, inUITests], ["found", "failed", "none"])
        let meta = await sync.remoteMeta(account: account), noMeta = await uiTests.remoteMeta(account: account)
        XCTAssertNotNil(meta); XCTAssertNil(noMeta)
        await uiTests.deleteRemote(account: account); XCTAssertEqual(cloud.docs.count, 2)   // the wallet and its item
        await sync.deleteRemote(account: account); XCTAssertTrue(cloud.docs.isEmpty)
    }

    // MARK: While sync is paused, and before the first sync
    /// What the switch was when it was last read. `StubCloud.switches` is what it is now.
    private func turnSync(on: Bool) { UserDefaults.standard.set(on, forKey: "switch.sync") }

    /// Another device has synced the item "Theirs". Returns the recovery code of that wallet.
    @MainActor private func syncFromAnotherDevice() async throws -> String {
        let other = VaultStore(inMemory: true); other.upsert(VaultItem(kind: .note, title: "Theirs"))
        let synced = await SyncManager().syncNow(store: other, account: account); XCTAssertTrue(synced)
        return try XCTUnwrap(account.recoveryCode)
    }
    /// Then this new device has just been given the right recovery code.
    @MainActor private func joinAWalletFromAnotherDevice() async throws {
        let code = try await syncFromAnotherDevice()
        account.storeRecoveryCode(RecoveryCode.generate(), confirmed: false)   // this device doesn't have the code yet
        guard case .found(let meta) = await sync.lookUpRemote(account: account) else { return XCTFail("The synced wallet wasn't found") }
        XCTAssertFalse(sync.join(meta, code: RecoveryCode.generate(), account: account)); XCTAssertFalse(sync.awaitsFirstSync(account)); XCTAssertFalse(account.recoveryReady)
        XCTAssertTrue(sync.join(meta, code: code.lowercased(), account: account)); XCTAssertTrue(sync.awaitsFirstSync(account)); XCTAssertTrue(account.recoveryReady)
        XCTAssertEqual(account.recoveryCode, code)
    }

    @MainActor func testThePausedNote() async throws {
        let uiTests = SyncManager(disabled: true), noCode = AccountStore(mock: true, signedIn: true); noCode.storeRecoveryCode(RecoveryCode.generate(), confirmed: false)
        turnSync(on: true)
        XCTAssertFalse(sync.pausedRemotely); XCTAssertNil(sync.pausedNote(account))

        let told = expectation(description: "views look at it again")
        withObservationTracking { _ = sync.pausedRemotely } onChange: { told.fulfill() }
        turnSync(on: false); sync.switchesRead()
        await fulfillment(of: [told], timeout: 5)
        XCTAssertTrue(sync.pausedRemotely); XCTAssertEqual(sync.pausedNote(account), "Sync is paused for maintenance.")
        XCTAssertNil(sync.pausedNote(noCode)); XCTAssertNil(sync.pausedNote(AccountStore(mock: true)))
        XCTAssertFalse(uiTests.pausedRemotely); XCTAssertNil(uiTests.pausedNote(account))

        turnSync(on: true); connect(StubCloud()); try await joinAWalletFromAnotherDevice()
        XCTAssertNil(sync.pausedNote(account))
        turnSync(on: false)
        XCTAssertEqual(sync.pausedNote(account), "Sync is paused for maintenance. Your items will appear when it's back.")
    }

    /// An app that stays open notices by itself that sync is back.
    @MainActor func testWhilePausedEveryAttemptReadsTheSwitchAgain() async {
        let cloud = StubCloud(); connect(cloud); store.upsert(VaultItem(kind: .note, title: "Mine"))
        var file: String?, reads = 0; cloud.switches = { reads += 1; return file }
        func syncs(_ manager: SyncManager? = nil, _ who: AccountStore? = nil) async -> Bool { await (manager ?? sync).syncNow(store: store, account: who ?? account) }

        turnSync(on: false); sync.status = "Sync will retry"
        let unreadable = await syncs(); file = #"{"sync": false}"#
        let off = await syncs()
        XCTAssertFalse(unreadable); XCTAssertFalse(off); XCTAssertEqual(reads, 2); XCTAssertTrue(cloud.docs.isEmpty)
        XCTAssertTrue(sync.pausedRemotely); XCTAssertNil(sync.status); XCTAssertFalse(sync.busy)

        file = #"{"sync": true}"#
        let inUITests = await syncs(SyncManager(disabled: true)), signedOut = await syncs(nil, AccountStore(mock: true))
        XCTAssertFalse(inUITests); XCTAssertFalse(signedOut); XCTAssertEqual(reads, 2)   // these don't sync, so they don't ask

        let told = expectation(description: "views look at it again")
        withObservationTracking { _ = sync.pausedRemotely } onChange: { told.fulfill() }
        let back = await syncs()
        await fulfillment(of: [told], timeout: 5)
        XCTAssertTrue(back); XCTAssertEqual(reads, 3); XCTAssertEqual(cloud.items.count, 1); XCTAssertNil(sync.pausedNote(account))
        let on = await syncs(); XCTAssertTrue(on); XCTAssertEqual(reads, 3)   // while it is on, nothing asks again
    }

    /// The attempt that follows a change also goes on when sync is back. Whatever else wants to sync meanwhile leaves it to that one.
    @MainActor func testAChangeIsSyncedOnceWhenTheSwitchIsBackOn() async {
        let cloud = StubCloud(), asked = expectation(description: "asked for the switches"), go = DispatchSemaphore(value: 0); connect(cloud)
        var reads = 0, lists = 0; cloud.beforeList = { lists += 1 }
        cloud.switches = { reads += 1; asked.fulfill(); _ = go.wait(timeout: .now() + 5); return #"{"sync": true}"# }
        turnSync(on: false); store.upsert(VaultItem(kind: .note, title: "Mine"))
        sync.schedule(store: store, account: account, delay: 0)
        await fulfillment(of: [asked], timeout: 5)
        let second = await sync.syncNow(store: store, account: account); XCTAssertFalse(second)
        go.signal()
        await sync.paused { XCTAssertEqual(cloud.items.count, 1) }   // like deleting the account, this waits until the attempt has ended
        XCTAssertEqual(reads, 1); XCTAssertEqual(lists, 1)
    }

    /// Someone else signs in while the switch is being read, and hasn't confirmed their new recovery code yet.
    @MainActor func testAnAccountThatIsNotSetUpIsNotSyncedAfterReadingTheSwitch() async {
        let cloud = StubCloud(), asked = expectation(description: "asked for the switches"), go = DispatchSemaphore(value: 0); connect(cloud)
        cloud.switches = { asked.fulfill(); _ = go.wait(timeout: .now() + 5); return #"{"sync": true}"# }
        turnSync(on: false); store.upsert(VaultItem(kind: .note, title: "Mine"))
        let running = Task { await sync.syncNow(store: store, account: account) }
        await fulfillment(of: [asked], timeout: 5)
        account.signOut(); await account.email(signUp: false, email: "other@example.com", password: "")
        account.storeRecoveryCode(RecoveryCode.generate(), confirmed: false); go.signal()
        let done = await running.value
        XCTAssertFalse(done); XCTAssertFalse(sync.pausedRemotely); XCTAssertTrue(cloud.docs.isEmpty); XCTAssertNil(sync.status)
    }

    @MainActor func testAJoinedDeviceWaitsForItsFirstSync() async throws {
        let cloud = StubCloud(), someoneElse = AccountStore(mock: true); connect(cloud)
        try await joinAWalletFromAnotherDevice()
        await someoneElse.email(signUp: false, email: "other@example.com", password: "")
        let reopened = SyncManager()   // it still knows after the app was closed
        XCTAssertTrue(reopened.awaitsFirstSync(account)); XCTAssertFalse(reopened.awaitsFirstSync(someoneElse))

        cloud.offline = true
        let offline = await reopened.syncNow(store: store, account: account); cloud.offline = false; turnSync(on: false)
        let paused = await reopened.syncNow(store: store, account: account); turnSync(on: true)
        XCTAssertFalse(offline); XCTAssertFalse(paused); XCTAssertTrue(reopened.awaitsFirstSync(account)); XCTAssertTrue(SyncManager().awaitsFirstSync(account))

        let synced = await reopened.syncNow(store: store, account: account)
        XCTAssertTrue(synced); XCTAssertEqual(store.items.map(\.title), ["Theirs"])
        XCTAssertFalse(reopened.awaitsFirstSync(account)); XCTAssertFalse(SyncManager().awaitsFirstSync(account))
    }

    /// The first sync then isn't complete, but everything that can be downloaded is here.
    @MainActor func testAnItemThatCannotBeOpenedDoesNotProlongTheWait() async throws {
        let cloud = StubCloud(); connect(cloud); try await joinAWalletFromAnotherDevice()
        let mine = VaultItem(kind: .note, title: "Mine"); store.upsert(mine)
        cloud.docs["vaults/uitest/items/\(mine.id.uuidString.lowercased())"] = ["box": FirestoreREST.str("garbage"), "updated": FirestoreREST.int(.max)]
        let complete = await sync.syncNow(store: store, account: account)
        XCTAssertFalse(complete); XCTAssertEqual(store.items.map(\.title), ["Mine", "Theirs"]); XCTAssertFalse(sync.awaitsFirstSync(account))
    }

    /// This device was set up with a recovery code of its own, and is given the synced wallet's code later, in Settings.
    @MainActor func testEnteringTheCodeInSettingsStartsTheWaitToo() async throws {
        let cloud = StubCloud(), place = StubBackup(), backup = BackupManager(overrideProviders: [place]); connect(cloud)
        let code = try await syncFromAnotherDevice(); account.storeRecoveryCode(RecoveryCode.generate(), confirmed: true)
        store.upsert(VaultItem(kind: .note, title: "Mine"))
        let ownCode = await sync.syncNow(store: store, account: account); XCTAssertFalse(ownCode); XCTAssertTrue(sync.needsCode)

        func enter(_ code: String) async -> String? { await sync.useCode(code, store: store, account: account) }
        let wrong = await enter(RecoveryCode.generate()); cloud.offline = true
        let offline = await enter(code); cloud.offline = false; turnSync(on: false)
        XCTAssertEqual(wrong, "That code doesn't match your account."); XCTAssertEqual(offline, "Couldn't reach the server. Try again.")
        XCTAssertTrue(sync.needsCode); XCTAssertFalse(sync.awaitsFirstSync(account)); XCTAssertNotEqual(account.recoveryCode, code)

        let right = await enter(code.lowercased())
        XCTAssertNil(right); XCTAssertEqual(account.recoveryCode, code); XCTAssertFalse(sync.needsCode); XCTAssertNil(sync.status)
        XCTAssertTrue(sync.awaitsFirstSync(account)); XCTAssertEqual(store.items.map(\.title), ["Mine"])
        backup.scheduleAutoBackup(store: store, account: account, sync: sync, delay: 0)
        try await Task.sleep(for: .milliseconds(200)); XCTAssertTrue(place.uploads.isEmpty)

        cloud.switches = { #"{"sync": true}"# }
        let synced = await sync.syncNow(store: store, account: account)
        XCTAssertTrue(synced); XCTAssertFalse(sync.awaitsFirstSync(account)); XCTAssertEqual(store.items.map(\.title), ["Mine", "Theirs"])
    }

    @MainActor func testSigningOutEndsTheWait() async throws {
        connect(StubCloud()); try await joinAWalletFromAnotherDevice()
        sync.leave()
        XCTAssertFalse(sync.awaitsFirstSync(account)); XCTAssertFalse(SyncManager().awaitsFirstSync(account)); XCTAssertFalse(sync.awaitsFirstSync(AccountStore(mock: true)))
    }

    private func titles(_ backup: Data?) throws -> [String] { try BackupCrypto.open(XCTUnwrap(backup), code: XCTUnwrap(account.recoveryCode)).items.map(\.title).sorted() }

    @MainActor func testAutomaticBackupsWaitForTheFirstSync() async throws {
        let place = StubBackup(), backup = BackupManager(overrideProviders: [place]), uploaded = expectation(description: "uploaded")
        connect(StubCloud()); try await joinAWalletFromAnotherDevice(); turnSync(on: false)
        func automatic() async throws -> Int {
            backup.scheduleAutoBackup(store: store, account: account, sync: sync, delay: 0)
            try await Task.sleep(for: .milliseconds(200)); return place.uploads.count
        }
        store.upsert(VaultItem(kind: .note, title: "Mine"))
        let added = try await automatic(); store.eraseAll()
        let erased = try await automatic(); store.upsert(VaultItem(kind: .note, title: "Mine"))
        XCTAssertEqual([added, erased], [0, 0])
        let byHand = await backup.backupNow(items: store.items, uid: "uitest", code: try XCTUnwrap(account.recoveryCode))
        XCTAssertTrue(byHand); XCTAssertEqual(try titles(place.uploads.last), ["Mine"])

        place.onUpload = { uploaded.fulfill() }
        backup.scheduleAutoBackup(store: store, account: account, sync: sync, delay: 0.5); turnSync(on: true)
        let synced = await sync.syncNow(store: store, account: account); XCTAssertTrue(synced)   // done before that backup is due
        await fulfillment(of: [uploaded], timeout: 5)
        XCTAssertEqual(place.uploads.count, 2); XCTAssertEqual(try titles(place.uploads.last), ["Mine", "Theirs"])
    }

    // MARK: Signing out
    /// The backup may hold the wallet that isn't on this device yet, so it stays as it is and the person is asked first.
    @MainActor func testSigningOutBeforeTheFirstSyncKeepsTheBackup() async throws {
        let place = StubBackup(); connect(StubCloud()); try await joinAWalletFromAnotherDevice(); turnSync(on: false)
        func safe() async -> Bool { await AccountSection.syncAndBackUp(store: store, account: account, sync: sync, backup: BackupManager(overrideProviders: [place])) }
        let empty = await safe(); store.upsert(VaultItem(kind: .note, title: "Mine"))
        let paused = await safe(); XCTAssertTrue(empty); XCTAssertFalse(paused); XCTAssertTrue(place.uploads.isEmpty)
        turnSync(on: true)
        let synced = await safe(); XCTAssertTrue(synced); XCTAssertEqual(try titles(place.uploads.last), ["Mine", "Theirs"])
    }

    @MainActor func testSignOutNeedsASyncOrABackup() async {
        let cloud = StubCloud(), place = StubBackup(); connect(cloud)
        func safe(_ places: [BackupProvider]) async -> Bool {
            await AccountSection.syncAndBackUp(store: store, account: account, sync: sync, backup: BackupManager(overrideProviders: places))
        }
        let empty = await safe([place]); XCTAssertTrue(empty); XCTAssertEqual(place.uploads.count, 0)   // nothing to lose, and the backup stays as it is

        store.upsert(VaultItem(kind: .note, title: "Mine"))
        cloud.offline = true; place.fails = true
        let neither = await safe([place]), nowhere = await safe([]); XCTAssertFalse(neither); XCTAssertFalse(nowhere)
        place.fails = false
        let backedUp = await safe([place]); XCTAssertTrue(backedUp)
        cloud.offline = false; place.fails = true
        let synced = await safe([place]); XCTAssertTrue(synced); XCTAssertEqual(cloud.items.count, 1)
    }

    @MainActor func testAChangeMadeWhileSigningOutIsSavedToo() async throws {
        let cloud = StubCloud(), place = StubBackup(); connect(cloud); cloud.offline = true
        store.upsert(VaultItem(kind: .note, title: "Mine"))
        place.onUpload = { [store] in if place.uploads.count == 1 { store.upsert(VaultItem(kind: .note, title: "Late")) } }
        let safe = await AccountSection.syncAndBackUp(store: store, account: account, sync: sync, backup: BackupManager(overrideProviders: [place]))
        XCTAssertTrue(safe); XCTAssertEqual(place.uploads.count, 2)
        XCTAssertEqual(try BackupCrypto.open(XCTUnwrap(place.uploads.last), code: XCTUnwrap(account.recoveryCode)).items.map(\.title), ["Mine", "Late"])
    }
}

/// Answers the requests of the test accounts (their tokens begin with "t", their API key is "k"), sign-in requests and the one for the remote switches.
/// `reply` is a status and a body, or nil for no connection.
final class StubServer: URLProtocol {
    static var reply: (Int, String)?
    /// Set this to answer each request differently. It also gets the body, which URLSession passes on as a stream.
    static var answer: ((URLRequest, Data) -> (Int, String)?)?
    override class func canInit(with request: URLRequest) -> Bool {
        request.value(forHTTPHeaderField: "Authorization")?.hasPrefix("Bearer t") == true || request.url?.query == "key=k"
            || request.url?.host == "identitytoolkit.googleapis.com" || request.url == RemoteSwitches.url
    }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let (status, body) = Self.answer.map({ $0(request, Self.body(of: request)) }) ?? Self.reply else {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet)); return
        }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8)); client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
    private static func body(of request: URLRequest) -> Data {
        guard let stream = request.httpBodyStream else { return request.httpBody ?? Data() }
        stream.open(); defer { stream.close() }
        var out = Data(), part = [UInt8](repeating: 0, count: 4096)
        while case let n = stream.read(&part, maxLength: part.count), n > 0 { out.append(contentsOf: part[..<n]) }
        return out
    }
}

/// Keeps documents in memory, the way Firestore does. The keys are paths such as "vaults/uitest/items/<id>".
final class StubCloud {
    var docs: [String: [String: Any]] = [:]
    var offline = false
    var refuse: (_ method: String, _ path: String) -> Bool = { _, _ in false }
    var beforeList: () -> Void = {}
    var switches: () -> String? = { nil }   // the content of switches.json, or nil if it can't be read
    var queries: [String] = []   // the bodies of all queries
    var items: [String] { docs.keys.filter { $0.contains("/items/") } }

    /// The shares that a query for one field asks for.
    private func shares(matching body: Data) -> [[String: Any]] {
        let query = ((try? JSONSerialization.jsonObject(with: body)) as? [String: Any])?["structuredQuery"] as? [String: Any]
        guard let filter = (query?["where"] as? [String: Any])?["fieldFilter"] as? [String: Any],
              let field = (filter["field"] as? [String: Any])?["fieldPath"] as? String, let value = (filter["value"] as? [String: Any])?["stringValue"] as? String else { return [] }
        return docs.filter { $0.key.hasPrefix("shares/") && FirestoreREST.str($0.value, field) == value }.map { ["document": ["name": $0.key, "fields": $0.value] as [String: Any]] }
    }

    func answer(_ request: URLRequest, _ body: Data) -> (Int, String)? {
        if offline { return nil }
        if request.url == RemoteSwitches.url { return switches().map { (200, $0) } }
        let method = request.httpMethod ?? "GET", url = request.url!.path
        func json(_ o: Any) -> (Int, String) { (200, String(decoding: (try? JSONSerialization.data(withJSONObject: o)) ?? Data(), as: UTF8.self)) }
        if url.hasSuffix(":runQuery") { queries.append(String(decoding: body, as: UTF8.self)); return json(shares(matching: body)) }
        let path = url.components(separatedBy: "/documents/").last ?? ""
        if refuse(method, path) { return (403, "{}") }
        // Like the server's rules, which look at the document that is to be deleted.
        if method == "DELETE", docs[path] == nil, path.hasPrefix("directory/") || path.hasPrefix("shares/") { return (403, "{}") }
        switch method {
        case "PATCH": docs[path] = ((try? JSONSerialization.jsonObject(with: body)) as? [String: Any])?["fields"] as? [String: Any]; return (200, "{}")
        case "DELETE": docs[path] = nil; return (200, "{}")
        default:
            guard path.hasSuffix("/items") else { return docs[path].map { json(["fields": $0]) } ?? (404, "{}") }
            beforeList()
            return json(["documents": docs.filter { $0.key.hasPrefix(path + "/") }.map { ["name": $0.key, "fields": $0.value] as [String: Any] }])
        }
    }
}
