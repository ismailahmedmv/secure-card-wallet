import XCTest
@testable import SecureCardWallet

final class SyncTests: XCTestCase {
    private func p(_ id: String, _ u: Int64, title: String = "x") -> PortableItem {
        var i = PortableItem(VaultItem(kind: .bankCard, title: title)); i.id = id; i.updated = u; return i
    }
    private func rec(_ item: PortableItem?, _ u: Int64, deleted: Bool = false) -> RemoteRecord {
        RemoteRecord(updated: u, deleted: deleted, box: item.map { String(data: try! JSONEncoder().encode($0), encoding: .utf8)! } ?? "")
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

    func testNewestWinsBothWays() {
        let local = [p("a", 100, title: "local-new"), p("b", 50, title: "local-old")]
        let remote = ["a": rec(p("a", 90, title: "remote-old"), 90), "b": rec(p("b", 60, title: "remote-new"), 60), "c": rec(p("c", 10, title: "remote-only"), 10)]
        let plan = SyncPlanner.plan(local: local, tombstones: [:], remote: remote, decrypt: dec)
        XCTAssertEqual(plan.push.map(\.id), ["a"])
        XCTAssertEqual(plan.applyLocal.map(\.title), ["remote-new", "remote-only"])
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
        let cases: [(reply: (Int, String)?, want: String)] = [((200, vault), "found c"), ((404, "{}"), "none"), ((200, #"{"fields":{}}"#), "none"),
                                                              ((503, ""), "failed"), ((401, "{}"), "failed"), (nil, "failed")]
        for c in cases { let got = await look(c.reply); XCTAssertEqual(got, c.want, "\(String(describing: c.reply))") }
        let off = await look(nil, disabled: true), signedOut = await look((200, vault), signedIn: false)
        XCTAssertEqual(off, "none"); XCTAssertEqual(signedOut, "failed")
    }
}

/// Answers the requests of the mock account ("Bearer t"). `reply` is a status and a body, or nil for no connection.
private final class StubServer: URLProtocol {
    static var reply: (Int, String)?
    override class func canInit(with request: URLRequest) -> Bool { request.value(forHTTPHeaderField: "Authorization") == "Bearer t" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let (status, body) = Self.reply else { client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet)); return }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8)); client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
