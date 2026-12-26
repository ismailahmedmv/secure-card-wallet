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
}
