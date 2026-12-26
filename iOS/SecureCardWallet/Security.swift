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
    /// Replaces the value. Returns whether it was stored.
    @discardableResult static func set(_ data: Data, for key: String) -> Bool {
        SecItemDelete(base(key) as CFDictionary)
        return add(data, for: key)
    }
    /// Stores a value only if there is none yet. Returns whether it was stored.
    static func add(_ data: Data, for key: String) -> Bool {
        var q = base(key)
        q[kSecValueData as String] = data
        q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }
    /// `unavailable` doesn't mean there is no value: it can't be read right now, for example because the device is locked.
    enum Lookup: Equatable {
        case found(Data), notFound, unavailable
        init(_ status: OSStatus, _ data: Data?) {
            switch status {
            case errSecSuccess: self = data.map(Lookup.found) ?? .unavailable
            case errSecItemNotFound: self = .notFound
            default: self = .unavailable
            }
        }
    }
    static func lookup(_ key: String) -> Lookup {
        var q = base(key)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: AnyObject?
        let status = SecItemCopyMatching(q as CFDictionary, &out)
        return Lookup(status, out as? Data)
    }
    static func get(_ key: String) -> Data? { if case .found(let d) = lookup(key) { return d }; return nil }
    static func delete(_ key: String) { SecItemDelete(base(key) as CFDictionary) }
}

struct VaultCrypto {
    let key: SymmetricKey
    /// nil when the key can't be read, or a new one can't be stored, right now. A new key is only made when there is none. (Only tests pass arguments.)
    static func loadOrCreateKey(_ saved: Keychain.Lookup = Keychain.lookup("vault.key"), store: (Data) -> Bool = { Keychain.add($0, for: "vault.key") }) -> SymmetricKey? {
        switch saved {
        case .found(let d): return SymmetricKey(data: d)
        case .unavailable: return nil
        case .notFound:
            let k = SymmetricKey(size: .bits256)
            return store(k.withUnsafeBytes { Data($0) }) ? k : nil
        }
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
    var failedAttempts = 0
    var hasPIN: Bool { Keychain.get("pin.hash") != nil }

    func setPIN(_ pin: String) {
        let salt = PINHasher.newSalt()
        Keychain.set(salt, for: "pin.salt")
        Keychain.set(PINHasher.hash(pin, salt: salt), for: "pin.hash")
    }
    func verify(_ pin: String) -> Bool {
        guard let s = Keychain.get("pin.salt"), let h = Keychain.get("pin.hash") else { return false }
        let ok = PINHasher.hash(pin, salt: s) == h
        failedAttempts = ok ? 0 : failedAttempts + 1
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
            await MainActor.run { self.isUnlocked = true }
        }
    }
}
