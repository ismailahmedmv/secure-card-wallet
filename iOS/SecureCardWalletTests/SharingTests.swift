import XCTest
import CryptoKit
@testable import SecureCardWallet

final class SharingTests: XCTestCase {
    func testRoundTripAndWrongRecipient() throws {
        let bob = P256.KeyAgreement.PrivateKey(), eve = P256.KeyAgreement.PrivateKey()
        let item = VaultItem(kind: .bankCard, title: "Visa", number: "4111111111111111", cvv: "123", colorIndex: 2)
        let plain = try JSONEncoder().encode(SharePayload(item))
        let s = try ShareCrypto.seal(plain, to: bob.publicKey.x963Representation)
        XCTAssertEqual(s.epk.count, 65)
        let out = try JSONDecoder().decode(SharePayload.self, from: try ShareCrypto.open(epk: s.epk, salt: s.salt, box: s.box, with: bob))
        XCTAssertEqual(out.number, "4111111111111111"); XCTAssertEqual(out.vaultItem?.kind, .bankCard); XCTAssertNotEqual(out.vaultItem?.id, item.id)
        XCTAssertThrowsError(try ShareCrypto.open(epk: s.epk, salt: s.salt, box: s.box, with: eve))
    }
    private let inboxQuery = #"{"structuredQuery":{"from":[{"collectionId":"shares"}],"where":{"fieldFilter":{"field":{"fieldPath":"to"},"op":"EQUAL","value":{"stringValue":"uitest"}}}}}"#
    private func json(_ o: Any) throws -> String { String(decoding: try JSONSerialization.data(withJSONObject: o, options: .sortedKeys), as: UTF8.self) }
    func testQueryBody() throws {
        XCTAssertEqual(try json(FirestoreREST.queryBody("shares", "to", "uitest")), inboxQuery)
        XCTAssertEqual(try json(FirestoreREST.queryBody("shares", "to", "uitest", above: Share.unexpired(at: 1_700_000_000_000))),
            #"{"structuredQuery":{"from":[{"collectionId":"shares"}],"where":{"compositeFilter":{"filters":["#
            + #"{"fieldFilter":{"field":{"fieldPath":"to"},"op":"EQUAL","value":{"stringValue":"uitest"}}},"#
            + #"{"fieldFilter":{"field":{"fieldPath":"expiresAt"},"op":"GREATER_THAN","value":{"integerValue":"1700000300000"}}}],"op":"AND"}}}}"#)
    }
    /// The query with the expiry filter fails until its index exists on the server, so it must stay off until then.
    @MainActor func testInboxStillUsesTheOldQuery() async throws {
        XCTAssertTrue(URLProtocol.registerClass(StubServer.self)); defer { URLProtocol.unregisterClass(StubServer.self); StubServer.answer = nil }
        let cloud = StubCloud(); StubServer.answer = cloud.answer
        await ShareCenter().refresh(account: AccountStore(mock: true, signedIn: true))
        XCTAssertFalse(Share.asksOnlyForUnexpired); XCTAssertEqual(cloud.queries.count, 2)
        XCTAssertEqual(try json(JSONSerialization.jsonObject(with: Data(XCTUnwrap(cloud.queries.first).utf8))), inboxQuery)
    }
    @MainActor func testBothSidesDeleteExpiredShares() async {
        XCTAssertTrue(URLProtocol.registerClass(StubServer.self)); defer { URLProtocol.unregisterClass(StubServer.self); StubServer.answer = nil }
        let cloud = StubCloud(), shares = ShareCenter(); StubServer.answer = cloud.answer
        func share(_ side: String, until expiresAt: Int64) -> [String: Any] { [side: FirestoreREST.str("uitest"), "expiresAt": FirestoreREST.int(expiresAt)] }
        cloud.docs = ["shares/sent": share("from", until: .max), "shares/sent-expired": share("from", until: 1), "shares/received": share("to", until: .max), "shares/received-expired": share("to", until: 1)]
        await shares.refresh(account: AccountStore(mock: true, signedIn: true))
        XCTAssertEqual(shares.sent.map(\.id), ["sent"]); XCTAssertEqual(shares.inbox.map(\.id), ["received"])
        XCTAssertEqual(cloud.docs.keys.filter { $0.hasPrefix("shares/") }.sorted(), ["shares/received", "shares/sent"])
    }
    func testEmailHash() {
        XCTAssertEqual(ShareCrypto.emailHash("  A@B.co "), "c3e5dfe6e6ae5dc0f7d7c49b5c7c63ff4b1c6b24d1b1fc5d8d8f2b0c1c1b8d4c".count == 64 ? ShareCrypto.emailHash("a@b.co") : "")
        XCTAssertEqual(ShareCrypto.emailHash("abc"), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }
    func testKeyBox() throws {
        let k = P256.KeyAgreement.PrivateKey(); let salt = SyncCrypto.randomSalt(); let code = RecoveryCode.generate()
        let box = try SyncCrypto.seal(k.rawRepresentation, ShareCrypto.keyBoxKey(code: code, salt: salt))
        let raw = try SyncCrypto.open(box, ShareCrypto.keyBoxKey(code: code.lowercased(), salt: salt))
        XCTAssertEqual(try P256.KeyAgreement.PrivateKey(rawRepresentation: raw).publicKey.x963Representation, k.publicKey.x963Representation)
    }
    func testEmailConfirmedClaim() {
        func token(_ json: String) -> String {
            let p = Data(json.utf8).base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
            return "e30.\(p).sig"
        }
        XCTAssertTrue(IDToken.emailConfirmed(token(#"{"email":"a@b.co","email_verified":true}"#)))
        XCTAssertFalse(IDToken.emailConfirmed(token(#"{"email":"a@b.co","email_verified":false}"#)))
        XCTAssertFalse(IDToken.emailConfirmed(token(#"{"email":"a@b.co"}"#)))
        XCTAssertFalse(IDToken.emailConfirmed("t"))
    }
    func testOnlyTheAccountsOwnCodeMayReplaceTheKeyPair() throws {
        let salt = SyncCrypto.randomSalt(), code = RecoveryCode.generate()
        let vault = SyncManager.Meta(salt: salt, check: try SyncCrypto.seal(SyncCrypto.checkPlain, SyncCrypto.key(code: code, salt: salt)))
        XCTAssertTrue(ShareCenter.mayCreateKey(code: code, vault: nil)); XCTAssertTrue(ShareCenter.mayCreateKey(code: code, vault: vault))
        XCTAssertFalse(ShareCenter.mayCreateKey(code: RecoveryCode.generate(), vault: vault))
    }
}
