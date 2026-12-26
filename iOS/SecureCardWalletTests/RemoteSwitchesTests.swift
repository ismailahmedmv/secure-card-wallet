import XCTest
@testable import SecureCardWallet

final class RemoteSwitchesTests: XCTestCase {
    private var d: UserDefaults!
    override func setUp() { d = UserDefaults(suiteName: "switches-test"); d.removePersistentDomain(forName: "switches-test") }

    func testDefaultsToOn() { XCTAssertTrue(RemoteSwitches.value("sync", defaults: d)) }

    func testAppliesKnownSwitchesOnly() {
        RemoteSwitches.apply(Data(#"{"sync": false, "sharing": true, "other": false}"#.utf8), defaults: d)
        XCTAssertFalse(RemoteSwitches.value("sync", defaults: d))
        XCTAssertTrue(RemoteSwitches.value("sharing", defaults: d))
        XCTAssertNil(d.object(forKey: "switch.other"))
    }

    func testIgnoresBadFilesAndKeepsLastValue() {
        RemoteSwitches.apply(Data(#"{"sync": false}"#.utf8), defaults: d)
        RemoteSwitches.apply(Data("<html>not json".utf8), defaults: d)
        RemoteSwitches.apply(Data(#"{"sync": "yes", "sharing": 0}"#.utf8), defaults: d)
        XCTAssertFalse(RemoteSwitches.value("sync", defaults: d))
        XCTAssertTrue(RemoteSwitches.value("sharing", defaults: d))
    }
}
