import XCTest
@testable import SecureCardWallet

/// After installing this version over the one people have now (scripts/full-test.sh ios-update). The normal test run skips it.
@MainActor final class AfterUpdateTests: XCTestCase {
    func testEverythingIsStillThere() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SCW_AFTER_UPDATE"] == "1", "Release check only (scripts/full-test.sh)")
        let store = VaultStore()
        XCTAssertFalse(store.unavailable); XCTAssertEqual(store.items.count, 11)
        for old in VaultStore.demoItems {
            let new = try XCTUnwrap(store.items.first { $0.title == old.title }, old.title)
            XCTAssertEqual([new.number, new.holder, new.expiry, new.cvv, new.pin, new.login, new.secret, new.website, new.notes, "\(new.colorIndex)", "\(new.favorite)", "\(new.kind)"],
                           [old.number, old.holder, old.expiry, old.cvv, old.pin, old.login, old.secret, old.website, old.notes, "\(old.colorIndex)", "\(old.favorite)", "\(old.kind)"])
        }
        XCTAssertEqual(store.items.first { $0.title.hasPrefix("Unusual") }?.notes, "line 1\nline 2 \"quoted\"")
        XCTAssertEqual(store.tombstones.count, 1, "a deletion that wasn't synced yet")

        let lock = LockManager()
        XCTAssertTrue(lock.hasPIN); XCTAssertFalse(lock.verify("0000")); XCTAssertTrue(lock.verify("2580"))
        XCTAssertEqual(Keychain.get("recovery.code"), Data("7K2M-9QXR-4TBD-P3WH-6NVC-8JZE".utf8))
        XCTAssertEqual(try JSONDecoder().decode(AuthSession.self, from: XCTUnwrap(Keychain.get("test.session"))).email, "alex@example.com")
        XCTAssertTrue(UserDefaults.standard.bool(forKey: "recovery.confirmed"))
        XCTAssertEqual(ThemeSettings().mode, .dark, "Clear Glass in dark becomes Glass Dark")
        XCTAssertEqual(UserDefaults.standard.object(forKey: "bio") as? Bool, false); XCTAssertFalse(PrivacyCover.isOn)
        let backup = BackupManager(); XCTAssertFalse(backup.iCloudOn); XCTAssertTrue(backup.driveOn)

        // and it can still be changed and saved
        store.upsert(VaultItem(kind: .note, title: "After the update")); XCTAssertEqual(VaultStore().items.count, 12)
    }
}

/// Two devices of one person, and someone else, with the server's real rules on Google's emulator on this computer
/// (scripts/full-test.sh ios-server). The app's own code runs unchanged; only the address and the made-up sign-in are
/// swapped. The normal test run skips it.
@MainActor final class TwoDevicesTests: XCTestCase {
    private struct Device {
        let store = VaultStore(inMemory: true), account = AccountStore(mock: true), sync = SyncManager()
        func sync() async -> Bool { await sync.syncNow(store: store, account: account) }
        var titles: [String] { store.items.map(\.title).sorted() }
    }

    override func setUp() async throws {
        let host = ProcessInfo.processInfo.environment["SCW_EMULATOR"]
        try XCTSkipUnless(host != nil, "Release check only (scripts/full-test.sh)")
        Emulator.host = host!; Emulator.offline = false
        URLProtocol.registerClass(Emulator.self)
    }
    override func tearDown() async throws {
        URLProtocol.unregisterClass(Emulator.self)
        ["sync.joined", "sync.last"].forEach(UserDefaults.standard.removeObject)
    }

    /// Everyone who signs in with the same email is the same person.
    private func device(_ email: String, code: String? = nil) async -> Device {
        let d = Device(); await d.account.email(signUp: true, email: email, password: "Made-up-pass1")
        Emulator.uid = d.account.session!.uid
        if let code { d.account.storeRecoveryCode(code, confirmed: true) }
        return d
    }

    func testTwoDevicesStayTheSame() async throws {
        let email = "ann-\(UUID().uuidString.prefix(8).lowercased())@example.com", code = RecoveryCode.generate()
        let phone = await device(email, code: code)
        VaultStore.demoItems.forEach(phone.store.upsert)
        var ok = await phone.sync(); XCTAssertTrue(ok, phone.sync.status ?? "")
        XCTAssertEqual(phone.sync.settled, phone.store.items)

        let tablet = await device(email)
        let wrong = await tablet.sync.useCode(RecoveryCode.generate(), store: tablet.store, account: tablet.account)
        XCTAssertEqual(wrong, "That code doesn't match your account."); XCTAssertTrue(tablet.store.items.isEmpty)
        let right = await tablet.sync.useCode(code, store: tablet.store, account: tablet.account); XCTAssertNil(right)
        XCTAssertEqual(tablet.titles, phone.titles)
        XCTAssertEqual(tablet.store.items.first { $0.title == "Everyday Visa" }?.number, "4111 1111 1111 1111")

        // Both change something without a connection. The newest change wins.
        Emulator.offline = true
        var a = phone.store.items.first { $0.title == "Travel Card" }!; a.title = "From the phone"; phone.store.upsert(a)
        ok = await phone.sync(); XCTAssertFalse(ok)
        try await Task.sleep(for: .milliseconds(20))
        var b = tablet.store.items.first { $0.title == "Travel Card" }!; b.title = "From the tablet"; tablet.store.upsert(b)
        tablet.store.delete(tablet.store.items.first { $0.title == "Netflix" }!)
        ok = await tablet.sync(); XCTAssertFalse(ok)
        Emulator.offline = false
        for d in [tablet, phone, tablet] { ok = await d.sync(); XCTAssertTrue(ok, d.sync.status ?? "") }
        XCTAssertEqual(phone.titles, tablet.titles); XCTAssertTrue(phone.titles.contains("From the tablet")); XCTAssertFalse(phone.titles.contains("Netflix"))
        XCTAssertNotEqual(phone.sync.settled, nil)

        // "Erase all data" reaches the other device.
        phone.store.deleteAll(); _ = await phone.sync(); _ = await tablet.sync(); XCTAssertTrue(tablet.store.items.isEmpty)
    }

    func testNobodySeesAnotherPersonsWallet() async throws {
        let code = RecoveryCode.generate(), ann = await device("ann-\(UUID().uuidString.prefix(8).lowercased())@example.com", code: code)
        ann.store.upsert(VaultItem(kind: .bankCard, title: "Ann's Visa", number: "4111 1111 1111 1111")); _ = await ann.sync()
        let uid = ann.account.session!.uid
        let stored = try await FirestoreREST(token: "t").list("vaults/\(uid)/items"); XCTAssertEqual(stored.count, 1)
        XCTAssertFalse("\(stored)".contains("4111") || "\(stored)".contains("Visa"), "the server can't read it")

        _ = await device("eve-\(UUID().uuidString.prefix(8).lowercased())@example.com")   // from here on, requests are Eve's
        let asEve = FirestoreREST(token: "t")
        do { _ = try await asEve.list("vaults/\(uid)/items"); XCTFail("listed the items") } catch {}
        do { _ = try await asEve.get("vaults/\(uid)"); XCTFail("read the vault") } catch {}
        do { try await asEve.set("vaults/\(uid)/items/\(stored[0].0)", ["box": FirestoreREST.str("x")]); XCTFail("changed an item") } catch {}
        do { try await asEve.delete("vaults/\(uid)/items/\(stored[0].0)"); XCTFail("deleted an item") } catch {}
        do { _ = try await asEve.get("keys/\(uid)"); XCTFail("read the keys") } catch {}
    }
}

/// Sends the app's Firestore requests to the emulator, signed in as `uid`. Any other address fails, so nothing reaches the live service.
private final class Emulator: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var host = "", uid = "", offline = false

    override class func canInit(with r: URLRequest) -> Bool { r.url?.scheme == "https" }
    override class func canonicalRequest(for r: URLRequest) -> URLRequest { r }
    override func stopLoading() {}

    /// The emulator accepts an unsigned token.
    private static var token: String {
        func part(_ d: [String: Any]) -> String {
            ((try? JSONSerialization.data(withJSONObject: d)) ?? Data()).base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        }
        let now = Int(Date().timeIntervalSince1970)
        return part(["alg": "none", "typ": "JWT"]) + "." + part(["iss": "https://securetoken.google.com/demo-scw", "aud": "demo-scw", "iat": now, "exp": now + 3600, "auth_time": now,
            "sub": uid, "user_id": uid, "email_verified": true, "firebase": ["identities": [String: Any](), "sign_in_provider": "password"]]) + "."
    }

    override func startLoading() {
        guard !Self.offline, let url = request.url?.absoluteString, url.hasPrefix("https://firestore.googleapis.com/") else {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet)); return
        }
        var r = URLRequest(url: URL(string: url.replacingOccurrences(of: "https://firestore.googleapis.com", with: "http://\(Self.host)")
            .replacingOccurrences(of: "projects/card-wallet-c992e/", with: "projects/demo-scw/"))!)
        r.httpMethod = request.httpMethod
        r.setValue("application/json", forHTTPHeaderField: "Content-Type"); r.setValue("Bearer \(Self.token)", forHTTPHeaderField: "Authorization")
        if let s = request.httpBodyStream {   // that's how the system hands over a body here
            s.open(); defer { s.close() }
            var body = Data(), buffer = [UInt8](repeating: 0, count: 16_384)
            while case let n = s.read(&buffer, maxLength: buffer.count), n > 0 { body.append(contentsOf: buffer[0..<n]) }
            r.httpBody = body
        }
        URLSession(configuration: .ephemeral).dataTask(with: r) { [self] data, response, error in
            if let error { client?.urlProtocol(self, didFailWithError: error); return }
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data ?? Data()); client?.urlProtocolDidFinishLoading(self)
        }.resume()
    }
}
