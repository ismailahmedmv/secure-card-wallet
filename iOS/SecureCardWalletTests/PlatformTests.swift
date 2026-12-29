import XCTest
import LocalAuthentication
@testable import SecureCardWallet

/// Hardware gating for iPad and Mac ("Designed for iPad"), where NFC and live camera scanning don't exist.
@MainActor
final class PlatformTests: XCTestCase {
    func testBiometryNamesFollowTheSensor() {
        XCTAssertEqual(Biometry(.faceID).name, "Face ID")
        XCTAssertEqual(Biometry(.touchID).name, "Touch ID")
        XCTAssertEqual(Biometry(.touchID).symbol, "touchid")
        XCTAssertEqual(Biometry(.opticID).symbol, "opticid")
        XCTAssertEqual(Biometry(.none), .none)
    }

    func testMacGetsPhotoOnlyHint() {
        let hint = ScanControls.hardwareHint(kind: .bankCard, isMac: true, canScanLive: false, cameraBlocked: false)
        XCTAssertNotNil(hint)
        XCTAssertTrue(hint!.contains("photo"))
    }

    func testDeniedCameraIsExplained() {
        let hint = ScanControls.hardwareHint(kind: .discountCard, isMac: false, canScanLive: false, cameraBlocked: true)
        XCTAssertTrue(hint?.contains("Camera access is off") == true)
    }

    func testNoHintWhenLiveScanningWorks() {
        XCTAssertNil(ScanControls.hardwareHint(kind: .bankCard, isMac: false, canScanLive: true, cameraBlocked: false))
    }

    func testNFCIsNeverOfferedOffPhone() {
        if DeviceCapabilities.isMac || UIDevice.current.userInterfaceIdiom == .pad {
            XCTAssertFalse(DeviceCapabilities.canReadNFC)
            XCTAssertFalse(NFCCardReader.isAvailable)
        }
        XCTAssertFalse(DeviceCapabilities.isMac && DeviceCapabilities.canScanLive)
    }

    func testDeviceNameIsSet() {
        XCTAssertFalse(DeviceCapabilities.deviceName.isEmpty)
    }

    func testKeychainRoundTripUsesDataProtectionKeychain() {
        let key = "test.platform.\(UUID().uuidString)"
        defer { Keychain.delete(key) }
        Keychain.set(Data("secret".utf8), for: key)
        XCTAssertEqual(Keychain.get(key), Data("secret".utf8))
        Keychain.delete(key)
        XCTAssertNil(Keychain.get(key))
    }

    /// The app switcher's picture must not show a card, also when a sheet such as the editor is open.
    func testThePrivacyCoverIsAboveSheets() throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let old = UserDefaults.standard.object(forKey: "hideOnSwitch")
        defer { UserDefaults.standard.set(old, forKey: "hideOnSwitch"); PrivacyCover.shared.uncover(scene) }
        UserDefaults.standard.set(true, forKey: "hideOnSwitch")

        NotificationCenter.default.post(name: UIScene.didEnterBackgroundNotification, object: scene)
        let cover = try XCTUnwrap(PrivacyCover.shared.covers[ObjectIdentifier(scene)])
        XCTAssertFalse(cover.isHidden)
        XCTAssertEqual(cover.frame, scene.screen.bounds)
        XCTAssertTrue(scene.windows.filter { $0 !== cover }.allSatisfy { $0.windowLevel < cover.windowLevel })

        NotificationCenter.default.post(name: UIScene.didActivateNotification, object: scene)
        XCTAssertTrue(PrivacyCover.shared.covers.isEmpty)
        XCTAssertTrue(cover.isHidden)

        UserDefaults.standard.set(false, forKey: "hideOnSwitch")
        PrivacyCover.shared.cover(scene)
        XCTAssertTrue(PrivacyCover.shared.covers.isEmpty)
    }
}
