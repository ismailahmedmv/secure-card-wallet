import Foundation
import CryptoKit
import Security
import LocalAuthentication
import Observation

enum Keychain {
    static let service = "com.picad.securecardwallet"
    private static func base(_ key: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: key]
    }
    static func set(_ data: Data, for key: String) {
        SecItemDelete(base(key) as CFDictionary)
        var q = base(key)
        q[kSecValueData as String] = data
        q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        SecItemAdd(q as CFDictionary, nil)
    }
    static func get(_ key: String) -> Data? {
        var q = base(key)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: AnyObject?
        return SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess ? out as? Data : nil
    }
    static func delete(_ key: String) { SecItemDelete(base(key) as CFDictionary) }
}

struct VaultCrypto {
    let key: SymmetricKey
    static func loadOrCreateKey() -> SymmetricKey {
        if let d = Keychain.get("vault.key") { return SymmetricKey(data: d) }
        let k = SymmetricKey(size: .bits256)
        Keychain.set(k.withUnsafeBytes { Data($0) }, for: "vault.key")
        return k
    }
    func seal(_ data: Data) throws -> Data { try AES.GCM.seal(data, using: key).combined! }
    func open(_ data: Data) throws -> Data { try AES.GCM.open(AES.GCM.SealedBox(combined: data), using: key) }
}

enum PINHasher {
    static func hash(_ pin: String, salt: Data) -> Data {
        var d = salt + Data(pin.utf8)
        for _ in 0..<20_000 { d = Data(SHA256.hash(data: d + salt)) }
        return d
    }
    static func newSalt() -> Data { Data((0..<16).map { _ in UInt8.random(in: 0...255) }) }
}

@Observable final class LockManager {
    var isUnlocked = false
    /// Wrong PINs in a row. Kept across launches, so closing the app doesn't reset the wait below.
    private(set) var failedAttempts = UserDefaults.standard.integer(forKey: "pin.failed") {
        didSet { UserDefaults.standard.set(failedAttempts, forKey: "pin.failed") }
    }
    private(set) var lockedUntil = UserDefaults.standard.object(forKey: "pin.lockedUntil") as? Date {
        didSet { UserDefaults.standard.set(lockedUntil, forKey: "pin.lockedUntil") }
    }
    var hasPIN: Bool { Keychain.get("pin.hash") != nil }

    /// A 4-digit PIN has only 10,000 values, so after 5 wrong tries each further miss makes the person wait:
    /// 30 s, then doubling up to an hour.
    static func lockout(afterFailures n: Int) -> TimeInterval { n < 5 ? 0 : min(30 * pow(2, Double(n - 5)), 3600) }
    func secondsLeft(now: Date = Date()) -> Int { max(0, Int((lockedUntil?.timeIntervalSince(now) ?? 0).rounded(.up))) }

    func setPIN(_ pin: String) {
        let salt = PINHasher.newSalt()
        Keychain.set(salt, for: "pin.salt")
        Keychain.set(PINHasher.hash(pin, salt: salt), for: "pin.hash")
        failedAttempts = 0; lockedUntil = nil
    }
    func verify(_ pin: String) -> Bool {
        guard secondsLeft() == 0, let s = Keychain.get("pin.salt"), let h = Keychain.get("pin.hash") else { return false }
        let ok = PINHasher.hash(pin, salt: s) == h
        failedAttempts = ok ? 0 : failedAttempts + 1
        let wait = Self.lockout(afterFailures: failedAttempts)
        lockedUntil = wait > 0 ? Date().addingTimeInterval(wait) : nil
        return ok
    }
    func resetPIN() { Keychain.delete("pin.salt"); Keychain.delete("pin.hash") }
    func lock() { isUnlocked = false }

    var biometryAvailable: Bool { LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil) }
    var biometrySymbol: String {
        let c = LAContext(); _ = c.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        return c.biometryType == .touchID ? "touchid" : "faceid"
    }
    func unlockWithBiometrics() async {
        let c = LAContext()
        if (try? await c.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: "Unlock your vault")) == true {
            await MainActor.run { self.isUnlocked = true; self.failedAttempts = 0; self.lockedUntil = nil }
        }
    }
}
