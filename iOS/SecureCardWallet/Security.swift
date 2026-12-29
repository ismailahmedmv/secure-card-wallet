import Foundation
import CryptoKit
import Security
import LocalAuthentication
import Observation

enum Keychain {
    static let service = "com.picad.securecardwallet"
    private static func base(_ key: String) -> [String: Any] {
        // kSecUseDataProtectionKeychain makes a Mac (Designed for iPad) use the same iOS-style keychain,
        // with the same per-device accessibility rules, instead of the legacy file-based macOS keychain.
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: key,
         kSecUseDataProtectionKeychain as String: true]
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
    /// Wrong PINs in a row. Kept in the Keychain beside the PIN, so neither closing nor reinstalling the app resets the wait below.
    private(set) var failedAttempts = Int(LockManager.saved("pin.failed")) { didSet { Self.save(Double(failedAttempts), "pin.failed") } }
    /// The current wait and when it began, in seconds since the phone started (including sleep). Unlike the clock,
    /// nobody can set that forward to skip the wait.
    private var wait = LockManager.saved("pin.wait") { didSet { Self.save(wait, "pin.wait") } }
    private var waitStart = LockManager.saved("pin.waitStart") { didSet { Self.save(waitStart, "pin.waitStart") } }
    private static func saved(_ key: String) -> Double { Keychain.get(key).flatMap { String(data: $0, encoding: .utf8) }.flatMap(Double.init) ?? 0 }
    private static func save(_ value: Double, _ key: String) { Keychain.set(Data(String(value).utf8), for: key) }
    static func uptime() -> TimeInterval { Double(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1_000_000_000 }
    /// 4 or 6. A PIN from before there was a choice has 4 digits and nothing saved here.
    var pinLength: Int { Keychain.get("pin.length") == Data("6".utf8) ? 6 : 4 }
    var hasPIN: Bool { Keychain.get("pin.hash") != nil }

    /// A 4-digit PIN has only 10,000 values, so after 5 wrong tries each further miss makes the person wait:
    /// 30 s, then doubling up to an hour.
    static func lockout(afterFailures n: Int) -> TimeInterval { n < 5 ? 0 : min(30 * pow(2, Double(n - 5)), 3600) }
    func secondsLeft(uptime now: TimeInterval = LockManager.uptime()) -> Int {
        guard wait > 0 else { return 0 }
        // The phone restarted: we can't tell how long it was off, so the wait starts again.
        if now < waitStart { waitStart = now }
        return max(0, Int((wait - (now - waitStart)).rounded(.up)))
    }
    private func clearFailures() { failedAttempts = 0; wait = 0; waitStart = 0 }

    func setPIN(_ pin: String) {
        let salt = PINHasher.newSalt()
        Keychain.set(Data(String(pin.count).utf8), for: "pin.length")
        Keychain.set(salt, for: "pin.salt")
        Keychain.set(PINHasher.hash(pin, salt: salt), for: "pin.hash")
        clearFailures()
    }
    func verify(_ pin: String, uptime now: TimeInterval = LockManager.uptime()) -> Bool {
        guard secondsLeft(uptime: now) == 0, let s = Keychain.get("pin.salt"), let h = Keychain.get("pin.hash") else { return false }
        let ok = PINHasher.hash(pin, salt: s) == h
        if ok { clearFailures() } else { failedAttempts += 1; wait = Self.lockout(afterFailures: failedAttempts); waitStart = now }
        return ok
    }
    func resetPIN() { Keychain.delete("pin.salt"); Keychain.delete("pin.hash"); Keychain.delete("pin.length") }
    func lock() { isUnlocked = false }

    /// How long the app stays open for people who leave it and come back.
    static let awayLimit: TimeInterval = LaunchArgs.uiTest ? LaunchArgs.value("-awayLimit").flatMap(TimeInterval.init) ?? 300 : 300
    private var leftAt: TimeInterval?
    /// Goes up each time the app leaves the screen, so that what was revealed is hidden again.
    private(set) var timesLeft = 0
    func leave(uptime now: TimeInterval = LockManager.uptime()) { leftAt = now; timesLeft += 1 }
    /// The app is about to be on screen again. Locks it when it was away for too long.
    func comeBack(uptime now: TimeInterval = LockManager.uptime()) {
        guard let left = leftAt else { return }
        leftAt = nil
        if now - left >= Self.awayLimit { lock() }
    }

    var biometryAvailable: Bool { LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil) }
    var biometry: Biometry { Biometry.current }
    var biometrySymbol: String { biometry.symbol }
    func unlockWithBiometrics() async {
        let c = LAContext()
        if (try? await c.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: "Unlock your vault")) == true {
            await MainActor.run { self.isUnlocked = true; self.clearFailures() }
        }
    }
}
