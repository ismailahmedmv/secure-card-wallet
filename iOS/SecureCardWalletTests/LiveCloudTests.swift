import XCTest
import CryptoKit
@testable import SecureCardWallet

/// End-to-end against the real Firebase project. Run with TEST_RUNNER_SCW_LIVE=1,
/// after firebase/firestore.rules is deployed.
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

        // B stores its key pair, but can't be found by email until the address is confirmed. (Confirmed accounts are
        // covered on the emulator by firebase/rules_test.py; nobody can confirm an example.com address.)
        XCTAssertFalse(IDToken.emailConfirmed(b.idToken))
        let bKey = P256.KeyAgreement.PrivateKey(); let codeB = RecoveryCode.generate(); let saltK = SyncCrypto.randomSalt()
        try await fb.set("keys/\(b.uid)", ["pub": b64(bKey.publicKey.x963Representation), "salt": b64(saltK),
            "box": FirestoreREST.str(try SyncCrypto.seal(bKey.rawRepresentation, ShareCrypto.keyBoxKey(code: codeB, salt: saltK))), "updatedAt": FirestoreREST.int(1)])
        do {
            try await fb.set("directory/\(ShareCrypto.emailHash(b.email))", ["uid": FirestoreREST.str(b.uid), "pub": b64(bKey.publicKey.x963Representation), "updatedAt": FirestoreREST.int(1)])
            XCTFail("published an unconfirmed email")
        } catch {}

        // A, also unconfirmed, can't send
        let item = VaultItem(kind: .bankCard, title: "Live Visa", number: "4111111111111111", cvv: "321")
        let sealed = try ShareCrypto.seal(try JSONEncoder().encode(SharePayload(item)), to: bKey.publicKey.x963Representation)
        do {
            try await fa.create("shares", ["from": FirestoreREST.str(a.uid), "fromEmail": FirestoreREST.str(a.email), "to": FirestoreREST.str(b.uid),
                "toEmail": FirestoreREST.str(b.email), "mode": FirestoreREST.str("once"), "kind": FirestoreREST.str("bankCard"), "epk": b64(sealed.epk),
                "salt": b64(sealed.salt), "box": FirestoreREST.str(sealed.box), "createdAt": FirestoreREST.int(1), "expiresAt": FirestoreREST.int(PortableItem.ms(Date()) + 3_600_000)])
            XCTFail("shared from an unconfirmed email")
        } catch {}

        // B restores its key from the recovery-code box; A must not be able to read it
        let kf = try await fb.get("keys/\(b.uid)")!
        let raw = try SyncCrypto.open(FirestoreREST.str(kf, "box")!, ShareCrypto.keyBoxKey(code: codeB, salt: Data(base64Encoded: FirestoreREST.str(kf, "salt")!)!))
        XCTAssertEqual(raw, bKey.rawRepresentation)
        do { _ = try await fa.get("keys/\(b.uid)"); XCTFail("read other keys") } catch {}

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
        try await fb.delete("keys/\(b.uid)")
        try await api.deleteAccount(idToken: a.idToken); try await api.deleteAccount(idToken: b.idToken)
    }
}
