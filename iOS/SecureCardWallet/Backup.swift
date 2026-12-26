import Foundation
import CryptoKit
import Observation
import UIKit

// MARK: - Recovery code (24 chars Crockford base32, shown as 6 groups of 4)

enum RecoveryCode {
    static let alphabet = Array("0123456789ABCDEFGHJKMNPQRSTVWXYZ")

    static func generate() -> String {
        var bytes = [UInt8](repeating: 0, count: 24)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return format(String(bytes.map { alphabet[Int($0) % 32] }))   // 256 % 32 == 0 → unbiased
    }
    static func normalize(_ s: String) -> String {
        String(s.uppercased().compactMap { c -> Character? in
            switch c {
            case "O": return "0"
            case "I", "L": return "1"
            default: return alphabet.contains(c) ? c : nil
            }
        })
    }
    static func format(_ normalized: String) -> String {
        stride(from: 0, to: normalized.count, by: 4).map { i -> String in
            let s = normalized.index(normalized.startIndex, offsetBy: i)
            let e = normalized.index(s, offsetBy: min(4, normalized.count - i))
            return String(normalized[s..<e])
        }.joined(separator: "-")
    }
    static func isValid(_ s: String) -> Bool { normalize(s).count == 24 }
}

// MARK: - Crypto + envelope

struct BackupPayload: Codable {
    var version = 1
    var items: [VaultItem]
    var createdAt: Date
    var device: String
}
extension BackupPayload {
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        version = try c.decode(Int.self, forKey: .version); createdAt = try c.decode(Date.self, forKey: .createdAt); device = try c.decode(String.self, forKey: .device)
        items = try c.decode([BackupItem].self, forKey: .items).compactMap(\.vaultItem)
    }
}

/// An item as either app writes it: the Android app names the kinds "BANK_CARD" and so on, and older iPhone backups have fractions of a millisecond in `updated`.
struct BackupItem: Decodable {
    /// nil when the id isn't a UUID or the kind is unknown.
    let vaultItem: VaultItem?
    private enum Keys: String, CodingKey { case updated }
    private static let androidKinds = ["BANK_CARD": "bankCard", "DISCOUNT_CARD": "discountCard", "PASSWORD": "password", "NOTE": "note"]

    init(from d: Decoder) throws {
        var p = try PortableItem(from: d)   // fills in missing fields
        p.kind = Self.androidKinds[p.kind] ?? p.kind
        p.updated = (try? d.container(keyedBy: Keys.self).decode(Double.self, forKey: .updated)).flatMap { Int64(exactly: $0.rounded()) } ?? 0
        vaultItem = p.vaultItem
    }
}

struct BackupEnvelope: Codable {
    var format = "securecardwallet-backup"
    var version = 1
    var uid: String
    var createdAt: Date
    var itemCount: Int
    var salt: String
    var box: String
}

enum BackupError: LocalizedError, Equatable {
    case wrongCode, corrupt, notFound, notConnected, unavailable(String), failed(String)
    var errorDescription: String? {
        switch self {
        case .wrongCode: "That recovery code doesn't match this backup."
        case .corrupt: "The backup file is damaged."
        case .notFound: "No backup found."
        case .notConnected: "Connect Google Drive first."
        case .unavailable(let m): m
        case .failed(let m): m
        }
    }
}

enum BackupCrypto {
    static let info = Data("securecardwallet-backup-v1".utf8)

    static func key(code: String, salt: Data) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: Data(RecoveryCode.normalize(code).utf8)), salt: salt, info: info, outputByteCount: 32)
    }
    static func seal(items: [VaultItem], uid: String, code: String, now: Date = Date()) throws -> Data {
        var salt = Data(count: 16)
        _ = salt.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, 16, $0.baseAddress!) }
        let payload = BackupPayload(items: items, createdAt: now, device: DeviceCapabilities.deviceName)
        let plain = try JSONEncoder.backup.encode(payload)
        let box = try AES.GCM.seal(plain, using: key(code: code, salt: salt)).combined!
        let env = BackupEnvelope(uid: uid, createdAt: now, itemCount: items.count, salt: salt.base64EncodedString(), box: box.base64EncodedString())
        return try JSONEncoder.backup.encode(env)
    }
    static func envelope(_ data: Data) throws -> BackupEnvelope {
        guard let e = try? JSONDecoder.backup.decode(BackupEnvelope.self, from: data), e.format == "securecardwallet-backup" else { throw BackupError.corrupt }
        return e
    }
    static func open(_ data: Data, code: String) throws -> BackupPayload {
        let env = try envelope(data)
        guard let salt = Data(base64Encoded: env.salt), let boxData = Data(base64Encoded: env.box),
              let box = try? AES.GCM.SealedBox(combined: boxData) else { throw BackupError.corrupt }
        guard let plain = try? AES.GCM.open(box, using: key(code: code, salt: salt)) else { throw BackupError.wrongCode }
        guard let p = try? JSONDecoder.backup.decode(BackupPayload.self, from: plain) else { throw BackupError.corrupt }
        return p
    }
}

/// Dates are whole milliseconds: the Android app can't read fractions.
extension JSONEncoder { static var backup: JSONEncoder { let e = JSONEncoder(); e.dateEncodingStrategy = .custom { d, enc in var c = enc.singleValueContainer(); try c.encode(PortableItem.ms(d)) }; e.outputFormatting = .sortedKeys; return e } }
extension JSONDecoder { static var backup: JSONDecoder { let d = JSONDecoder(); d.dateDecodingStrategy = .millisecondsSince1970; return d } }

// MARK: - Providers

struct BackupInfo: Equatable { var provider: String; var createdAt: Date; var itemCount: Int }

protocol BackupProvider: AnyObject {
    var name: String { get }
    var symbol: String { get }
    func upload(_ data: Data, fileName: String, interactive: Bool) async throws
    func download(fileName: String, interactive: Bool) async throws -> Data?
    func remove(fileName: String) async throws
}

final class ICloudBackupProvider: BackupProvider {
    let name = "iCloud Drive"; let symbol = "icloud.fill"

    private func folder() async throws -> URL {
        let url = await Task.detached { FileManager.default.url(forUbiquityContainerIdentifier: AppConfig.iCloudContainer) }.value
        guard let base = url else { throw BackupError.unavailable("Sign in to iCloud and turn on iCloud Drive in Settings to use iCloud backup.") }
        let dir = base.appendingPathComponent("Documents/Backups", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
    private func coordinate(_ url: URL, write: Bool, _ body: @escaping (URL) throws -> Void) throws {
        var coordErr: NSError?; var inner: Error?
        let c = NSFileCoordinator()
        if write { c.coordinate(writingItemAt: url, options: .forReplacing, error: &coordErr) { do { try body($0) } catch { inner = error } } }
        else { c.coordinate(readingItemAt: url, options: [], error: &coordErr) { do { try body($0) } catch { inner = error } } }
        if let e = coordErr ?? inner { throw e }
    }
    func upload(_ data: Data, fileName: String, interactive: Bool) async throws {
        let url = try await folder().appendingPathComponent(fileName)
        try coordinate(url, write: true) { try data.write(to: $0, options: .atomic) }
    }
    func download(fileName: String, interactive: Bool) async throws -> Data? {
        let url = try await folder().appendingPathComponent(fileName)
        try? FileManager.default.startDownloadingUbiquitousItem(at: url)
        for _ in 0..<20 {
            if FileManager.default.fileExists(atPath: url.path) {
                var out: Data?
                try coordinate(url, write: false) { out = try Data(contentsOf: $0) }
                return out
            }
            let placeholder = url.deletingLastPathComponent().appendingPathComponent(".\(fileName).icloud")
            if !FileManager.default.fileExists(atPath: placeholder.path) { return nil }
            try await Task.sleep(for: .milliseconds(500))
        }
        throw BackupError.unavailable("iCloud is still downloading your backup. Try again in a moment.")
    }
    func remove(fileName: String) async throws {
        let url = try await folder().appendingPathComponent(fileName)
        try coordinate(url, write: true) { try? FileManager.default.removeItem(at: $0) }
    }
}

final class GoogleDriveBackupProvider: BackupProvider {
    let name = "Google Drive"; let symbol = "externaldrive.fill.badge.icloud"
    private let api = "https://www.googleapis.com/drive/v3/files"
    private let upload = "https://www.googleapis.com/upload/drive/v3/files"

    private func request(_ url: String, method: String = "GET", token: String, body: Data? = nil, contentType: String? = nil) async throws -> Data {
        var r = URLRequest(url: URL(string: url)!)
        r.httpMethod = method; r.httpBody = body
        r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let contentType { r.setValue(contentType, forHTTPHeaderField: "Content-Type") }
        let (data, resp) = try await URLSession.shared.data(for: r)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else { throw BackupError.failed("Google Drive error \(code).") }
        return data
    }
    private func fileID(_ name: String, token: String) async throws -> String? {
        let q = "name='\(name)'".addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed)!
        let data = try await request("\(api)?spaces=appDataFolder&q=\(q)&fields=files(id,name)", token: token)
        struct L: Decodable { struct F: Decodable { let id: String }; let files: [F] }
        return try JSONDecoder().decode(L.self, from: data).files.first?.id
    }
    func upload(_ data: Data, fileName: String, interactive: Bool) async throws {
        let token = try await GoogleAuth.driveAccessToken(interactive: interactive)
        if let id = try await fileID(fileName, token: token) {
            _ = try await request("\(upload)/\(id)?uploadType=media", method: "PATCH", token: token, body: data, contentType: "application/octet-stream")
        } else {
            let boundary = "scw-\(UUID().uuidString)"
            let meta = try JSONSerialization.data(withJSONObject: ["name": fileName, "parents": ["appDataFolder"]])
            var body = Data("--\(boundary)\r\nContent-Type: application/json; charset=UTF-8\r\n\r\n".utf8)
            body += meta + Data("\r\n--\(boundary)\r\nContent-Type: application/octet-stream\r\n\r\n".utf8) + data + Data("\r\n--\(boundary)--".utf8)
            _ = try await request("\(upload)?uploadType=multipart", method: "POST", token: token, body: body, contentType: "multipart/related; boundary=\(boundary)")
        }
    }
    func download(fileName: String, interactive: Bool) async throws -> Data? {
        let token = try await GoogleAuth.driveAccessToken(interactive: interactive)
        guard let id = try await fileID(fileName, token: token) else { return nil }
        return try await request("\(api)/\(id)?alt=media", token: token)
    }
    func remove(fileName: String) async throws {
        let token = try await GoogleAuth.driveAccessToken(interactive: false)
        if let id = try await fileID(fileName, token: token) { _ = try await request("\(api)/\(id)", method: "DELETE", token: token) }
    }
}

/// Local folder provider used by tests ("Test storage").
final class LocalBackupProvider: BackupProvider {
    let name = "Test storage"; let symbol = "internaldrive.fill"
    let dir: URL
    init(dir: URL) { self.dir = dir; try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) }
    func upload(_ data: Data, fileName: String, interactive: Bool) async throws { try data.write(to: dir.appendingPathComponent(fileName)) }
    func download(fileName: String, interactive: Bool) async throws -> Data? { try? Data(contentsOf: dir.appendingPathComponent(fileName)) }
    func remove(fileName: String) async throws { try? FileManager.default.removeItem(at: dir.appendingPathComponent(fileName)) }
}

// MARK: - Manager

@Observable final class BackupManager: Pausable {
    var iCloudOn: Bool { didSet { UserDefaults.standard.set(iCloudOn, forKey: "backup.icloud") } }
    var driveOn: Bool { didSet { UserDefaults.standard.set(driveOn, forKey: "backup.drive") } }
    var busy = false
    var status: String?
    var lastBackup: Date? { didSet { UserDefaults.standard.set(lastBackup, forKey: "backup.last") } }

    let iCloud: BackupProvider
    let drive: BackupProvider
    private let override: [BackupProvider]?
    private var pending: Task<Void, Never>?

    init(overrideProviders: [BackupProvider]? = nil) {
        iCloud = ICloudBackupProvider(); drive = GoogleDriveBackupProvider()
        override = overrideProviders
        iCloudOn = UserDefaults.standard.object(forKey: "backup.icloud") as? Bool ?? true
        driveOn = UserDefaults.standard.bool(forKey: "backup.drive")
        lastBackup = overrideProviders == nil ? UserDefaults.standard.object(forKey: "backup.last") as? Date : nil
    }

    var allProviders: [BackupProvider] { override ?? [iCloud, drive] }
    var enabledProviders: [BackupProvider] { override ?? ([iCloudOn ? iCloud : nil, driveOn ? drive : nil].compactMap { $0 }) }
    static func fileName(uid: String) -> String { "scw-\(uid).scwbackup" }

    /// Looks for an existing backup for this account (used right after sign-in).
    func findExisting(uid: String) async -> (BackupProvider, BackupEnvelope)? {
        for p in allProviders {
            if let d = try? await p.download(fileName: Self.fileName(uid: uid), interactive: false), let e = try? BackupCrypto.envelope(d) { return (p, e) }
        }
        return nil
    }

    /// Returns whether at least one provider stored the backup.
    @discardableResult @MainActor func backupNow(items: [VaultItem], uid: String, code: String, interactive: Bool = true) async -> Bool {
        let providers = enabledProviders
        guard !providers.isEmpty else { status = "Turn on iCloud or Google Drive backup first."; return false }
        busy = true; defer { busy = false }
        do {
            let data = try BackupCrypto.seal(items: items, uid: uid, code: code)
            var done: [String] = [], failed: [String] = []
            for p in providers {
                do { try await p.upload(data, fileName: Self.fileName(uid: uid), interactive: interactive); done.append(p.name) }
                catch { failed.append("\(p.name): \((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)") }
            }
            if !done.isEmpty { lastBackup = Date() }
            status = failed.isEmpty ? "Backed up to \(done.joined(separator: " and "))" : (done.isEmpty ? "" : "Backed up to \(done.joined(separator: " and ")). ") + failed.joined(separator: " ")
            return !done.isEmpty
        } catch { status = error.localizedDescription; return false }
    }

    /// Backs up shortly after a change. Skipped if the account has signed out by then: the wiped device must not replace the backup with an empty one.
    /// Also skipped until the first sync of a device that joined a synced wallet has finished: the backup may hold items that aren't here yet.
    func scheduleAutoBackup(store: VaultStore, account: AccountStore, sync: SyncManager, delay: Double = 4) {
        guard account.recoveryReady, let s = account.session, let code = account.recoveryCode else { return }
        pending?.cancel()
        pending = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            while self?.busy == true, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(100)) }
            guard !Task.isCancelled, let self, account.session?.uid == s.uid, !sync.awaitsFirstSync(account) else { return }
            await self.backupNow(items: store.items, uid: s.uid, code: code, interactive: false)
        }
    }

    @MainActor func restore(from provider: BackupProvider, uid: String, code: String, into store: VaultStore) async throws -> (Int, Int) {
        busy = true; defer { busy = false }
        guard let data = try await provider.download(fileName: Self.fileName(uid: uid), interactive: true) else { throw BackupError.notFound }
        let payload = try BackupCrypto.open(data, code: code)
        return store.merge(payload.items)
    }

    /// The person's own iCloud and Google Drive. If one of them refuses, that mustn't keep them from deleting the account.
    @MainActor func deleteAll(uid: String) async {
        for p in allProviders { try? await p.remove(fileName: Self.fileName(uid: uid)) }
    }
}
