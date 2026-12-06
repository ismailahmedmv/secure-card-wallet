import XCTest
import CryptoKit
@testable import SecureCardWallet

/// End-to-end against the real Firebase project. Run with TEST_RUNNER_SCW_LIVE=1.
final class LiveCloudTests: XCTestCase {
    private func b64(_ d: Data) -> [String: Any] { FirestoreREST.str(d.base64EncodedString()) }

    func testShareAndSyncLive() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SCW_LIVE"] == "1", "live test disabled")
        let api = FirebaseAuthREST(apiKey: AppConfig.firebaseAPIKey!)
        let stamp = Int(Date().timeIntervalSince1970)
        let a = try await api.signUp(email: "scw-live-a-\(stamp)@example.com", password: "LiveTest123")
        let b = try await api.signUp(email: "scw-live-b-\(stamp)@example.com", password: "LiveTest123")
        let fa = FirestoreREST(token: a.idToken), fb = FirestoreREST(token: b.idToken)
        defer { Task { try? await api.deleteAccount(idToken: a.idToken); try? await api.deleteAccount(idToken: b.idToken) } }

        // B publishes key + directory entry
        let bKey = P256.KeyAgreement.PrivateKey(); let codeB = RecoveryCode.generate(); let saltK = SyncCrypto.randomSalt()
        try await fb.set("keys/\(b.uid)", ["pub": b64(bKey.publicKey.x963Representation), "salt": b64(saltK),
            "box": FirestoreREST.str(try SyncCrypto.seal(bKey.rawRepresentation, ShareCrypto.keyBoxKey(code: codeB, salt: saltK))), "updatedAt": FirestoreREST.int(1)])
        try await fb.set("directory/\(ShareCrypto.emailHash(b.email))", ["uid": FirestoreREST.str(b.uid), "pub": b64(bKey.publicKey.x963Representation), "updatedAt": FirestoreREST.int(1)])

        // A looks B up and sends a one-time share
        let d = try await fa.get("directory/\(ShareCrypto.emailHash(b.email.uppercased()))")
        XCTAssertEqual(d.flatMap { FirestoreREST.str($0, "uid") }, b.uid)
        let pub = Data(base64Encoded: FirestoreREST.str(d!, "pub")!)!
        let item = VaultItem(kind: .bankCard, title: "Live Visa", number: "4111111111111111", cvv: "321")
        let sealed = try ShareCrypto.seal(try JSONEncoder().encode(SharePayload(item)), to: pub)
        try await fa.create("shares", ["from": FirestoreREST.str(a.uid), "fromEmail": FirestoreREST.str(a.email), "to": FirestoreREST.str(b.uid),
            "toEmail": FirestoreREST.str(b.email), "mode": FirestoreREST.str("once"), "kind": FirestoreREST.str("bankCard"), "epk": b64(sealed.epk),
            "salt": b64(sealed.salt), "box": FirestoreREST.str(sealed.box), "createdAt": FirestoreREST.int(1), "expiresAt": FirestoreREST.int(PortableItem.ms(Date()) + 3_600_000)])
        let sentRows = try await fa.query("shares", "from", a.uid); XCTAssertEqual(sentRows.count, 1)

        // B receives, restores key from the recovery-code box, decrypts, deletes
        let inbox = try await fb.query("shares", "to", b.uid)
        XCTAssertEqual(inbox.count, 1)
        let kf = try await fb.get("keys/\(b.uid)")!
        let raw = try SyncCrypto.open(FirestoreREST.str(kf, "box")!, ShareCrypto.keyBoxKey(code: codeB, salt: Data(base64Encoded: FirestoreREST.str(kf, "salt")!)!))
        let s = Share(id: inbox[0].0, f: inbox[0].1)
        let plain = try ShareCrypto.open(epk: Data(base64Encoded: s.epk)!, salt: Data(base64Encoded: s.salt)!, box: s.box, with: try P256.KeyAgreement.PrivateKey(rawRepresentation: raw))
        XCTAssertEqual(try JSONDecoder().decode(SharePayload.self, from: plain).cvv, "321")
        // A must not be able to read B's keys
        do { _ = try await fa.get("keys/\(b.uid)"); XCTFail("read other keys") } catch {}
        try await fb.delete("shares/\(s.id)")
        let after = try await fb.query("shares", "to", b.uid); XCTAssertEqual(after.count, 0)

        // Sync: A pushes an encrypted item, reads it back, B is denied
        let codeA = RecoveryCode.generate(); let salt = SyncCrypto.randomSalt(); let key = SyncCrypto.key(code: codeA, salt: salt)
        try await fa.set("vaults/\(a.uid)", ["salt": b64(salt), "check": FirestoreREST.str(try SyncCrypto.seal(SyncCrypto.checkPlain, key)), "v": FirestoreREST.int(1)])
        let p = PortableItem(item)
        try await fa.set("vaults/\(a.uid)/items/\(p.id)", ["box": FirestoreREST.str(try SyncCrypto.seal(try JSONEncoder().encode(p), key)), "updated": FirestoreREST.int(p.updated), "deleted": FirestoreREST.bool(false)])
        let meta = try await SyncManager.meta(uid: a.uid, fs: fa)!
        XCTAssertTrue(SyncManager.verify(code: codeA, meta: meta)); XCTAssertFalse(SyncManager.verify(code: codeB, meta: meta))
        let items = try await fa.list("vaults/\(a.uid)/items"); XCTAssertEqual(items.count, 1)
        XCTAssertEqual(try JSONDecoder().decode(PortableItem.self, from: try SyncCrypto.open(FirestoreREST.str(items[0].1, "box")!, key)).number, "4111111111111111")
        do { _ = try await fb.list("vaults/\(a.uid)/items"); XCTFail("read other vault") } catch {}
        for (id, _) in items { try await fa.delete("vaults/\(a.uid)/items/\(id)") }
        try await fa.delete("vaults/\(a.uid)"); try await fa.delete("keys/\(a.uid)")
        try await fb.delete("keys/\(b.uid)"); try await fb.delete("directory/\(ShareCrypto.emailHash(b.email))")
        try await api.deleteAccount(idToken: a.idToken); try await api.deleteAccount(idToken: b.idToken)
    }
}
