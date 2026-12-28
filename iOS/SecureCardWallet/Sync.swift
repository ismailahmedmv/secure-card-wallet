import Foundation
import CryptoKit
import Observation
import SwiftUI
import AuthenticationServices

// MARK: - Platform-neutral item (shared with Android, see SYNC.md)

struct PortableItem: Codable, Equatable {
    var id: String
    var kind: String
    var title = "", number = "", holder = "", expiry = "", cvv = "", pin = "", login = "", secret = "", website = "", notes = ""
    var colorIndex = 0
    var favorite = false
    var updated: Int64 = 0
    /// nil when a version of the app that doesn't know this field wrote the item.
    var account: String?

    init(_ i: VaultItem) {
        id = i.id.uuidString.lowercased(); kind = i.kind.rawValue
        title = i.title; number = i.number; holder = i.holder; expiry = i.expiry; cvv = i.cvv; pin = i.pin
        login = i.login; secret = i.secret; website = i.website; notes = i.notes
        colorIndex = i.colorIndex; favorite = i.favorite; updated = PortableItem.ms(i.updated); account = i.account
    }

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        func s(_ k: CodingKeys) -> String { (try? c.decodeIfPresent(String.self, forKey: k)) ?? "" }
        id = s(.id); kind = s(.kind); title = s(.title); number = s(.number); holder = s(.holder); expiry = s(.expiry)
        cvv = s(.cvv); pin = s(.pin); login = s(.login); secret = s(.secret); website = s(.website); notes = s(.notes)
        colorIndex = (try? c.decodeIfPresent(Int.self, forKey: .colorIndex)) ?? 0
        favorite = (try? c.decodeIfPresent(Bool.self, forKey: .favorite)) ?? false
        updated = (try? c.decodeIfPresent(Int64.self, forKey: .updated)) ?? 0
        account = (try? c.decodeIfPresent(String.self, forKey: .account)) ?? nil
    }

    var vaultItem: VaultItem? {
        guard let uuid = UUID(uuidString: id), let k = ItemKind(rawValue: kind) else { return nil }
        return VaultItem(id: uuid, kind: k, title: title, number: number, holder: holder, account: account ?? "", expiry: expiry, cvv: cvv, pin: pin,
                         login: login, secret: secret, website: website, notes: notes, colorIndex: colorIndex, favorite: favorite,
                         updated: Date(timeIntervalSince1970: Double(updated) / 1000))
    }

    static func ms(_ d: Date) -> Int64 { Int64((d.timeIntervalSince1970 * 1000).rounded()) }
}

// MARK: - Crypto

enum SyncCrypto {
    static let info = Data("securecardwallet-sync-v1".utf8)
    static let checkPlain = Data("securecardwallet-sync-check".utf8)

    static func key(code: String, salt: Data) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: Data(RecoveryCode.normalize(code).utf8)), salt: salt, info: info, outputByteCount: 32)
    }
    static func seal(_ plain: Data, _ key: SymmetricKey) throws -> String { try AES.GCM.seal(plain, using: key).combined!.base64EncodedString() }
    static func open(_ b64: String, _ key: SymmetricKey) throws -> Data {
        guard let d = Data(base64Encoded: b64) else { throw BackupError.corrupt }
        return try AES.GCM.open(try AES.GCM.SealedBox(combined: d), using: key)
    }
    static func randomSalt() -> Data {
        var s = Data(count: 16); _ = s.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, 16, $0.baseAddress!) }; return s
    }
}

// MARK: - Firestore REST (ID-token authenticated; rules restrict every path to its owner)

struct FirestoreREST {
    let token: String
    static let base = "https://firestore.googleapis.com/v1/projects/card-wallet-c992e/databases/(default)/documents"

    enum FSError: LocalizedError { case http(Int, String), damaged
        var errorDescription: String? { if case .damaged = self { return "The synced wallet is damaged." }; if case let .http(c, m) = self { return c == 403 ? "Sync isn't allowed for this account." : "Sync failed (\(c)). \(m)" }; return nil }
    }

    private func call(_ method: String, _ url: String, _ body: [String: Any]? = nil) async throws -> [String: Any]? {
        var r = URLRequest(url: URL(string: url)!)
        r.httpMethod = method
        r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let body { r.setValue("application/json", forHTTPHeaderField: "Content-Type"); r.httpBody = try JSONSerialization.data(withJSONObject: body) }
        let (data, resp) = try await URLSession.shared.data(for: r)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if code == 404 { return nil }
        guard (200..<300).contains(code) else { throw FSError.http(code, String(data: data, encoding: .utf8)?.prefix(200).description ?? "") }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    }

    func get(_ path: String) async throws -> [String: Any]? { try await call("GET", "\(Self.base)/\(path)")?["fields"] as? [String: Any] }
    func set(_ path: String, _ fields: [String: Any]) async throws { _ = try await call("PATCH", "\(Self.base)/\(path)", ["fields": fields]) }
    func delete(_ path: String) async throws { _ = try await call("DELETE", "\(Self.base)/\(path)") }
    /// Returns (documentId, fields) for every document in a collection.
    func list(_ path: String) async throws -> [(String, [String: Any])] {
        var out: [(String, [String: Any])] = []; var page: String?
        repeat {
            var url = "\(Self.base)/\(path)?pageSize=300"
            if let page { url += "&pageToken=\(page.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? page)" }
            guard let r = try await call("GET", url) else { break }
            for d in r["documents"] as? [[String: Any]] ?? [] {
                if let name = d["name"] as? String { out.append((String(name.split(separator: "/").last ?? ""), d["fields"] as? [String: Any] ?? [:])) }
            }
            page = r["nextPageToken"] as? String
        } while page != nil
        return out
    }

    static func str(_ v: String) -> [String: Any] { ["stringValue": v] }
    static func int(_ v: Int64) -> [String: Any] { ["integerValue": String(v)] }
    static func bool(_ v: Bool) -> [String: Any] { ["booleanValue": v] }
    static func str(_ f: [String: Any], _ k: String) -> String? { (f[k] as? [String: Any])?["stringValue"] as? String }
    static func int(_ f: [String: Any], _ k: String) -> Int64 {
        let v = (f[k] as? [String: Any])?["integerValue"]; return (v as? String).flatMap { Int64($0) } ?? (v as? Int64) ?? 0
    }
    static func bool(_ f: [String: Any], _ k: String) -> Bool { (f[k] as? [String: Any])?["booleanValue"] as? Bool ?? false }
}

// MARK: - Merge planning (pure, unit-tested)

struct RemoteRecord: Equatable { var updated: Int64; var deleted: Bool; var box: String }

struct SyncPlan: Equatable {
    var applyLocal: [PortableItem] = []     // remote is newer → write locally
    var removeLocal: [String] = []          // remote tombstone is newer → delete locally
    var push: [PortableItem] = []           // local is newer → upload
    var pushDeletes: [String: Int64] = [:]  // local tombstones to upload
}

enum SyncPlanner {
    /// Items that were changed, added or deleted here while a sync was running. What the server had doesn't replace them. The next sync compares them again.
    static func changedMeanwhile(before: [VaultItem], now: [VaultItem]) -> Set<String> {
        let old = Dictionary(before.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }), new = Dictionary(now.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return Set(Set(old.keys).union(new.keys).filter { old[$0] != new[$0] }.map { $0.uuidString.lowercased() })
    }

    /// `decrypt` returns nil for records that can't be opened (skipped, never overwritten).
    /// `restored` ids were brought back by a restore: they are uploaded again as newer than an earlier delete.
    static func plan(local: [PortableItem], tombstones: [String: Int64], remote: [String: RemoteRecord], restored: Set<String> = [],
                     decrypt: (RemoteRecord) -> PortableItem?) -> SyncPlan {
        var p = SyncPlan()
        let localByID = Dictionary(local.map { ($0.id, $0) }, uniquingKeysWith: { a, b in a.updated >= b.updated ? a : b })
        for (id, r) in remote {
            let l = localByID[id]
            if let t = tombstones[id] {
                if r.updated > t && !r.deleted, let item = decrypt(r) { p.applyLocal.append(item) }   // edited elsewhere after we deleted
                else if !r.deleted || r.updated < t { p.pushDeletes[id] = t }
                continue
            }
            if r.deleted {
                if var l, restored.contains(id) { l.updated = max(l.updated, r.updated + 1); p.push.append(l) }
                else if let l, l.updated <= r.updated { p.removeLocal.append(id) }
                else if let l { p.push.append(l) }
                continue
            }
            if let l {
                if r.updated > l.updated, var item = decrypt(r) {
                    if item.account == nil, let ours = l.account, !ours.isEmpty {   // edited in an older version, which dropped the account number: keep ours and send it back
                        item.account = ours; item.updated = r.updated + 1; p.push.append(item)
                    }
                    p.applyLocal.append(item)
                }
                else if l.updated > r.updated { p.push.append(l) }
            } else if let item = decrypt(r) { p.applyLocal.append(item) }
        }
        for l in local where remote[l.id] == nil { p.push.append(l) }
        for (id, t) in tombstones where remote[id] == nil { p.pushDeletes[id] = t }
        p.applyLocal.sort { $0.id < $1.id }; p.removeLocal.sort(); p.push.sort { $0.id < $1.id }
        return p
    }

    /// Once `plan` has been uploaded: does the server have every item and every deletion of this device?
    /// Not if something was changed meanwhile, or if the server's copy of an item can't be opened.
    static func isComplete(local: [PortableItem], tombstones: [String: Int64], remote: [String: RemoteRecord], uploaded plan: SyncPlan,
                           decrypt: (RemoteRecord) -> PortableItem?) -> Bool {
        var server = remote.filter { !$0.value.deleted && decrypt($0.value) != nil }.mapValues(\.updated)
        for p in plan.push { server[p.id] = p.updated }
        for id in plan.pushDeletes.keys { server[id] = nil }
        return local.allSatisfy { server[$0.id] == $0.updated } && tombstones.keys.allSatisfy { server[$0] == nil }
    }
}

// MARK: - Sync manager

/// Something that is `busy` while it works and never does two things at once.
protocol Pausable: AnyObject { var busy: Bool { get set } }
extension Pausable {
    /// Keeps it from starting anything during `work`, so it can't put back what is being deleted.
    @MainActor func paused<T>(_ work: @MainActor () async -> T) async -> T {
        while busy { try? await Task.sleep(for: .milliseconds(100)) }
        busy = true; defer { busy = false }
        return await work()
    }
}

@Observable final class SyncManager: Pausable {
    var busy = false
    var status: String?
    var needsCode = false        // remote vault is locked with a different recovery code
    var lastSync: Date? { didSet { UserDefaults.standard.set(lastSync, forKey: "sync.last") } }
    /// The uid of the account whose synced wallet this device has joined but not downloaded yet: from when its recovery code is accepted until the first sync has finished.
    private var joined: String? { didSet { UserDefaults.standard.set(joined, forKey: "sync.joined") } }
    private var pending: Task<Void, Never>?
    /// The items as the last sync left them. They are on the server already, so they don't need another sync.
    private(set) var settled: [VaultItem]?
    /// UI tests never sync.
    private let offForTests: Bool
    /// The remote "sync" switch is off for everyone. Never true in UI tests. It only pauses syncing: `remoteMeta`, `lookUpRemote` and
    /// `deleteRemote` don't look at it, because finding and deleting an account's synced vault must keep working.
    var pausedRemotely: Bool { access(keyPath: \.pausedRemotely); return !offForTests && !RemoteSwitches.sync }

    init(disabled: Bool = false) {
        offForTests = disabled; lastSync = UserDefaults.standard.object(forKey: "sync.last") as? Date
        joined = UserDefaults.standard.string(forKey: "sync.joined")
    }

    /// Call this after the remote switches were read, so that views look at `pausedRemotely` again.
    func switchesRead() { withMutation(keyPath: \.pausedRemotely) {} }

    /// What to tell someone who has sync set up while it is paused, or nil.
    func pausedNote(_ account: AccountStore) -> String? {
        guard pausedRemotely, account.isSignedIn, account.recoveryReady else { return nil }
        return awaitsFirstSync(account) ? "Sync is paused for maintenance. Your items will appear when it's back." : "Sync is paused for maintenance."
    }

    /// This device joined the account's synced wallet, but no sync has finished here yet.
    func awaitsFirstSync(_ account: AccountStore) -> Bool { joined != nil && joined == account.session?.uid }

    /// From now on this device uses the recovery code of the account's synced wallet. Returns false if the code is a different one.
    func join(_ meta: Meta, code: String, account: AccountStore) -> Bool {
        guard Self.verify(code: code, meta: meta) else { return false }
        joined = account.session?.uid   // before the code is stored, because changes are backed up automatically from then on
        account.storeRecoveryCode(code, confirmed: true); needsCode = false
        return true
    }
    /// The same for a device that was set up with another code. It then syncs. Returns what to tell the person, or nil when the code was right.
    @MainActor func useCode(_ code: String, store: VaultStore, account: AccountStore) async -> String? {
        guard let meta = await remoteMeta(account: account) else { return "Couldn't reach the server. Try again." }
        guard join(meta, code: code, account: account) else { return "That code doesn't match your account." }
        await syncNow(store: store, account: account)
        return nil
    }
    /// The account was signed out here, or deleted. Not called for "Erase all data": the account stays, and its backup may still hold the wallet that isn't here yet.
    func leave() { joined = nil }

    struct Meta { var salt: Data; var check: String }
    /// The server refuses an item whose sealed text is this long (firestore.rules). About 44,000 letters.
    private static let maxBox = 60_000

    static func meta(uid: String, fs: FirestoreREST) async throws -> Meta? {
        guard let f = try await fs.get("vaults/\(uid)") else { return nil }
        // Damaged isn't the same as missing: a new wallet here would lock every other device out of the old one.
        guard let s = FirestoreREST.str(f, "salt"), let salt = Data(base64Encoded: s), let check = FirestoreREST.str(f, "check") else { throw FirestoreREST.FSError.damaged }
        return Meta(salt: salt, check: check)
    }
    static func verify(code: String, meta: Meta) -> Bool {
        (try? SyncCrypto.open(meta.check, SyncCrypto.key(code: code, salt: meta.salt))) == SyncCrypto.checkPlain
    }

    /// Does this account already have a synced vault (from another device)?
    @MainActor func remoteMeta(account: AccountStore) async -> Meta? {
        guard !offForTests, let uid = account.session?.uid, let token = try? await account.freshToken() else { return nil }
        return try? await Self.meta(uid: uid, fs: FirestoreREST(token: token))
    }

    /// The same check, but it tells "there is none" apart from "couldn't check".
    enum RemoteVault { case found(Meta), none, failed }
    @MainActor func lookUpRemote(account: AccountStore) async -> RemoteVault {
        guard !offForTests else { return .none }   // still checks while sync is switched off: an existing vault needs its own code
        guard let uid = account.session?.uid else { return .failed }
        do {
            guard let meta = try await Self.meta(uid: uid, fs: FirestoreREST(token: try await account.freshToken())) else { return .none }
            return .found(meta)
        } catch { return .failed }
    }

    func schedule(store: VaultStore, account: AccountStore, delay: Double = 1.5) {
        guard !offForTests else { return }
        pending?.cancel()
        pending = Task { @MainActor in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            await self.syncNow(store: store, account: account)
        }
    }

    /// Returns whether everything on this device is on the server now. Also false if it couldn't run, for example because another sync is still busy.
    /// While the remote switch is off, this reads it again first, and carries on if it is back on.
    @discardableResult @MainActor func syncNow(store: VaultStore, account: AccountStore) async -> Bool {
        guard !offForTests, !busy, !store.unavailable, account.isSignedIn, account.recoveryReady else { return false }
        busy = true; defer { busy = false }
        if pausedRemotely {
            await RemoteSwitches.refresh(); switchesRead()
            if pausedRemotely { status = nil; return false }
        }
        guard account.recoveryReady, let uid = account.session?.uid, let code = account.recoveryCode else { return false }   // may have signed out meanwhile
        do {
            let fs = FirestoreREST(token: try await account.freshToken())
            var meta = try await Self.meta(uid: uid, fs: fs)
            if meta == nil {
                let salt = SyncCrypto.randomSalt()
                let check = try SyncCrypto.seal(SyncCrypto.checkPlain, SyncCrypto.key(code: code, salt: salt))
                try await fs.set("vaults/\(uid)", ["salt": FirestoreREST.str(salt.base64EncodedString()), "check": FirestoreREST.str(check),
                                                   "v": FirestoreREST.int(1), "updatedAt": FirestoreREST.int(PortableItem.ms(Date()))])
                meta = Meta(salt: salt, check: check)
            }
            guard let meta, Self.verify(code: code, meta: meta) else {
                needsCode = true; status = "Sync paused: enter the recovery code you use on your other devices."; return false
            }
            needsCode = false
            let key = SyncCrypto.key(code: code, salt: meta.salt)
            var remote: [String: RemoteRecord] = [:]
            for (id, f) in try await fs.list("vaults/\(uid)/items") {
                remote[id] = RemoteRecord(updated: FirestoreREST.int(f, "updated"), deleted: FirestoreREST.bool(f, "deleted"), box: FirestoreREST.str(f, "box") ?? "")
            }
            let before = store.items, restored = store.restored
            let decrypt = { (r: RemoteRecord) -> PortableItem? in (try? SyncCrypto.open(r.box, key)).flatMap { try? JSONDecoder().decode(PortableItem.self, from: $0) } }
            let plan = SyncPlanner.plan(local: store.items.map(PortableItem.init), tombstones: store.tombstones, remote: remote, restored: restored, decrypt: decrypt)
            var tooLong: [PortableItem] = []
            for item in plan.push {
                let box = try SyncCrypto.seal(try JSONEncoder().encode(item), key)
                guard box.count < Self.maxBox else { tooLong.append(item); continue }   // the others still sync
                try await fs.set("vaults/\(uid)/items/\(item.id)", ["box": FirestoreREST.str(box), "updated": FirestoreREST.int(item.updated), "deleted": FirestoreREST.bool(false)])
            }
            for (id, t) in plan.pushDeletes {
                try await fs.set("vaults/\(uid)/items/\(id)", ["box": FirestoreREST.str(""), "updated": FirestoreREST.int(t), "deleted": FirestoreREST.bool(true)])
            }
            guard account.session?.uid == uid else { return false }   // signed out meanwhile: the items stay off this device
            let untouched = store.items == before
            store.clearTombstones(Array(plan.pushDeletes.keys))
            store.clearRestored(restored, uploaded: plan.push.filter { !tooLong.contains($0) })
            let changed = SyncPlanner.changedMeanwhile(before: before, now: store.items)
            let apply = plan.applyLocal.compactMap(\.vaultItem).filter { !changed.contains($0.id.uuidString.lowercased()) }, remove = Set(plan.removeLocal).subtracting(changed)
            if !apply.isEmpty || !remove.isEmpty { store.applySync(upserts: apply, removing: remove) }
            if untouched { settled = store.items }
            lastSync = Date(); joined = nil
            if let item = tooLong.first {
                status = "\"\(item.title)\" is too long to sync, so it is only on this device. Make it shorter to sync it."
                return false
            }
            let changes = apply.count + remove.count
            status = changes > 0 ? "Synced — \(changes) change\(changes == 1 ? "" : "s") from your other devices." : nil
            return SyncPlanner.isComplete(local: store.items.map(PortableItem.init), tombstones: store.tombstones, remote: remote, uploaded: plan, decrypt: decrypt)
        } catch {
            status = "Sync will retry: " + ((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
            return false
        }
    }

    /// Waits for a sync that is already running, then syncs, so that the newest changes are included.
    @MainActor func syncWhenFree(store: VaultStore, account: AccountStore) async -> Bool {
        while busy, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(100)) }
        return await syncNow(store: store, account: account)
    }

    /// Wipes the synced copy (used by "Start fresh"), as far as that works right now.
    /// Returns false when something is left. A new recovery code can't open what is left.
    @discardableResult @MainActor func deleteRemote(account: AccountStore) async -> Bool {
        guard !offForTests else { return true }
        guard let uid = account.session?.uid, let token = try? await account.freshToken() else { return false }
        do { try await deleteRemote(uid: uid, token: token); return true } catch { return false }
    }
    /// Same, for deleting the account: throws when something couldn't be deleted.
    func deleteRemote(uid: String, token: String) async throws {
        guard !offForTests else { return }
        let fs = FirestoreREST(token: token)
        for (id, _) in try await fs.list("vaults/\(uid)/items") { try await fs.delete("vaults/\(uid)/items/\(id)") }
        try await fs.delete("vaults/\(uid)")
    }
}

// MARK: - Settings UI

struct SyncSection: View {
    @Environment(SyncManager.self) private var sync
    @Environment(VaultStore.self) private var store
    @Environment(AccountStore.self) private var account
    @State private var enterCode = false

    var body: some View {
        Section {
            LabeledContent {
                if sync.busy { ProgressView() } else { Text(sync.lastSync.map { $0.formatted(.relative(presentation: .named)) } ?? "Not yet").foregroundStyle(.secondary) }
            } label: { TileLabel("Sync across devices", systemImage: "arrow.triangle.2.circlepath.icloud.fill") }
            Button { Task { await sync.syncNow(store: store, account: account) } } label: { TileLabel("Sync now", systemImage: "arrow.clockwise") }
                .disabled(sync.busy || sync.pausedRemotely).accessibilityIdentifier("syncNow")
            if let note = sync.pausedNote(account) { Text(note).font(.footnote).foregroundStyle(.secondary).accessibilityIdentifier("syncPausedNote") }
            if sync.needsCode {
                Button { enterCode = true } label: { TileLabel("Enter recovery code", systemImage: "key.fill") }
                    .sheet(isPresented: $enterCode) { SyncCodeSheet() }   // on its own button: SettingsExtras.swift says why
            }
            if let s = sync.status { Text(s).font(.footnote).foregroundStyle(sync.needsCode ? .orange : .secondary) }
        } header: { Text("Sync") } footer: {
            Text("Your cards sync end-to-end encrypted between all your devices signed in to this account. Only your recovery code can unlock them.")
        }
    }
}

/// Shown above the cards, passwords and notes while sync is paused.
struct SyncPausedNote: View {
    @Environment(SyncManager.self) private var sync
    @Environment(AccountStore.self) private var account
    /// In a `List` the note is a section of its own that looks like the other rows.
    var inList = false

    var body: some View {
        if let note = sync.pausedNote(account) {
            if inList { Section { label(note).themedRow() } } else { label(note).padding(14).appGlass(in: .rect(cornerRadius: 14)) }
        }
    }
    private func label(_ note: String) -> some View {
        Label(note, systemImage: "pause.circle.fill").font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityIdentifier("syncPausedNote")
    }
}

struct SyncCodeSheet: View {
    @Environment(SyncManager.self) private var sync
    @Environment(VaultStore.self) private var store
    @Environment(AccountStore.self) private var account
    @Environment(\.dismiss) private var dismiss
    @State private var code = ""
    @State private var error: String?
    @State private var checking = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("XXXX-XXXX-XXXX-XXXX-XXXX-XXXX", text: $code).font(.body.monospaced())
                        .textInputAutocapitalization(.characters).autocorrectionDisabled().accessibilityIdentifier("syncCodeField")
                } footer: { Text("Enter the recovery code from the device you set up first. This device will then use the same code.") }
                if let error { Text(error).foregroundStyle(.orange) }
            }
            .navigationTitle("Recovery code").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Unlock") { Task { await unlock() } }.disabled(!RecoveryCode.isValid(code) || checking)
                }
            }
        }
    }

    @MainActor private func unlock() async {
        checking = true; defer { checking = false }
        error = await sync.useCode(code, store: store, account: account)
        if error == nil { dismiss() }
    }
}

/// Shown during sign-in on a new device when the account already has a synced vault.
struct RestoreFromSyncView: View {
    @Environment(AccountStore.self) private var account
    @Environment(SyncManager.self) private var sync
    @Environment(ShareCenter.self) private var shares
    @Environment(VaultStore.self) private var store
    let meta: SyncManager.Meta
    var startFresh: () -> Void
    @State private var code = ""
    @State private var error: String?
    @State private var confirmFresh = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Image(systemName: "arrow.triangle.2.circlepath.icloud.fill").font(.system(size: 40)).foregroundStyle(.cyan)
                Text("Welcome back").font(.title.bold())
                Text("Your wallet is synced from another device. Enter your recovery code to unlock it here.").foregroundStyle(.secondary)
                TextField("XXXX-XXXX-XXXX-XXXX-XXXX-XXXX", text: $code)
                    .font(.system(.body, design: .monospaced)).textInputAutocapitalization(.characters).autocorrectionDisabled()
                    .padding(14).appGlass(in: .rect(cornerRadius: 14)).accessibilityIdentifier("restoreCodeField")
                if let error { Text(error).foregroundStyle(.orange).font(.footnote) }
                Button {
                    guard sync.join(meta, code: code, account: account) else { error = "That code doesn't match your account."; return }
                    Task { await sync.syncNow(store: store, account: account) }
                } label: { HStack { Spacer(); Text("Unlock").font(.headline); Spacer() }.frame(minHeight: 44) }
                .buttonStyle(.glassProminent).disabled(!RecoveryCode.isValid(code))
                Button("I lost my code — start fresh", role: .destructive) { confirmFresh = true }.font(.footnote)
            }
            .padding(24).frame(maxWidth: 560).frame(maxWidth: .infinity)
        }
        .confirmationDialog("Start with an empty wallet? Items synced from your other devices can't be recovered without the code.", isPresented: $confirmFresh, titleVisibility: .visible) {
            Button("Start fresh", role: .destructive) {
                error = nil
                Task {
                    await shares.removeKeys(account: account)
                    if await sync.deleteRemote(account: account) { startFresh() } else { error = "Couldn't start fresh. Check your internet connection and try again." }
                }
            }
        }
    }
}

// MARK: - Sign-in methods (account linking)

struct SignInMethodsSection: View {
    @Environment(AccountStore.self) private var account
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var nonce = AppleNonce.random()
    @State private var addPassword = false
    @State private var confirmRemove: String?

    private let all: [(id: String, name: String, icon: String)] = [("apple.com", "Apple", "apple.logo"), ("google.com", "Google", "g.circle.fill"), ("password", "Email & password", "envelope.fill")]

    var body: some View {
        Section {
            ForEach(all, id: \.id) { p in
                let linked = account.providers.contains(p.id)
                let row = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
                row {
                    TileLabel(p.name, systemImage: p.icon)
                    if !textSize.isAccessibilitySize { Spacer() }
                    if linked {
                        if account.providers.count > 1 {
                            Button("Remove", role: .destructive) { confirmRemove = p.id }.buttonStyle(.borderless).font(.callout)
                                .confirmationDialog("Remove this sign-in method?", isPresented: Binding(get: { confirmRemove == p.id }, set: { if !$0 { confirmRemove = nil } }), titleVisibility: .visible) {
                                    Button("Remove", role: .destructive) { Task { await account.unlink(p.id) } }
                                }
                        } else { Text("Connected").foregroundStyle(.secondary) }
                    } else if p.id == "apple.com" {
                        SignInWithAppleButton(.continue) { req in
                            nonce = AppleNonce.random(); req.requestedScopes = [.email]; req.nonce = AppleNonce.sha256(nonce)
                        } onCompletion: { r in Task { await account.link(apple: r, rawNonce: nonce) } }
                        .signInWithAppleButtonStyle(.whiteOutline).frame(width: 140, height: 32)
                    } else {
                        Button("Add") { if p.id == "google.com" { Task { await account.linkGoogle() } } else { addPassword = true } }
                            .buttonStyle(.borderless).accessibilityIdentifier("link.\(p.id)")
                            .sheet(isPresented: Binding(get: { addPassword && p.id == "password" }, set: { addPassword = $0 })) { AddPasswordSheet() }
                    }
                }
            }
            if let m = account.linkMessage { Text(m).font(.footnote).foregroundStyle(.secondary) }
        } header: { Text("Sign-in methods") } footer: {
            Text("Connect more ways to sign in. They all open the same wallet, on any device. Android has no Apple sign-in and Windows uses email only, so add an email password before you move to one of those.")
        }
        .task { await account.refreshProviders() }
    }
}

struct AddPasswordSheet: View {
    @Environment(AccountStore.self) private var account
    @Environment(\.dismiss) private var dismiss
    @State private var email = ""
    @State private var password = ""
    @State private var confirm = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Email", text: $email).keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled()
                    SecureField("New password", text: $password)
                    SecureField("Confirm password", text: $confirm)
                } footer: { Text("At least 8 characters with letters and numbers.") }
                if let e = account.errorMessage { Text(e).foregroundStyle(.orange) }
            }
            .navigationTitle("Email & password").navigationBarTitleDisplayMode(.inline)
            .onAppear { email = account.session?.email ?? ""; account.errorMessage = nil }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") {
                        guard password == confirm else { account.errorMessage = "Passwords don't match."; return }
                        Task { if await account.linkPassword(email: email, password: password) { dismiss() } }
                    }.disabled(password.isEmpty || account.busy)
                }
            }
        }
    }
}
