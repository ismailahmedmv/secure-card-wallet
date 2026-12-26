import Foundation
import LocalAuthentication
import UIKit
import VisionKit
import CoreNFC

/// What the current device can do. The same binary runs on iPhone, iPad and on Apple silicon Macs
/// ("Designed for iPad"), so every hardware feature is checked at runtime instead of assumed.
enum DeviceCapabilities {
    /// True when this iOS build is running on a Mac (Designed for iPad) or as a Mac Catalyst app.
    static var isMac: Bool { ProcessInfo.processInfo.isiOSAppOnMac || ProcessInfo.processInfo.isMacCatalystApp }

    static var isPad: Bool { !isMac && UIDevice.current.userInterfaceIdiom == .pad }

    /// Contactless card reading. iPhone only: iPad and Mac have no NFC reader, and the call is also false
    /// when the NFC entitlement is missing.
    static var canReadNFC: Bool { !isMac && NFCTagReaderSession.readingAvailable }

    /// Live text and barcode scanning through the camera. Not supported on Mac, on devices without a
    /// Neural Engine, or when camera access was denied.
    @MainActor static var canScanLive: Bool { !isMac && DataScannerViewController.isSupported && DataScannerViewController.isAvailable }

    /// Live scanning is supported but the user turned off camera access for the app.
    @MainActor static var cameraBlocked: Bool { !isMac && DataScannerViewController.isSupported && !DataScannerViewController.isAvailable }

    /// Human-readable device name for backup metadata ("iPhone", "iPad" or "Mac").
    static var deviceName: String { isMac ? "Mac" : UIDevice.current.model }
}

/// Biometric sensor naming, so the UI says Touch ID on a Mac or an older iPad, not Face ID.
enum Biometry: Equatable {
    case none, faceID, touchID, opticID

    init(_ type: LABiometryType) {
        switch type {
        case .faceID: self = .faceID
        case .touchID: self = .touchID
        case .opticID: self = .opticID
        default: self = .none
        }
    }

    static var current: Biometry {
        let c = LAContext()
        guard c.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil) else { return .none }
        return Biometry(c.biometryType)
    }

    var name: String {
        switch self {
        case .faceID: "Face ID"
        case .touchID: "Touch ID"
        case .opticID: "Optic ID"
        case .none: "Face ID"
        }
    }

    var symbol: String {
        switch self {
        case .touchID: "touchid"
        case .opticID: "opticid"
        default: "faceid"
        }
    }
}
