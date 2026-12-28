import Foundation
import CryptoKit
import Observation
import SwiftUI

// MARK: - Sharing protocol v1 (see SHARING.md; Android must match)

struct SharePayload: Codable, Equatable {
    var v = 1
    var kind: String
    var title = "", number = "", holder = "", expiry = "", cvv = "", pin = "", login = "", secret = "", website = "", notes = "", account = ""
    var colorIndex = 0

    init(_ i: VaultItem) {
        kind = i.kind.rawValue; title = i.title; number = i.number; holder = i.holder; expiry = i.expiry; cvv = i.cvv; pin = i.pin
        login = i.login; secret = i.secret; website = i.website; notes = i.notes; account = i.account; colorIndex = i.colorIndex
    }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        func s(_ k: CodingKeys) -> String { (try? c.decodeIfPresent(String.self, forKey: k)) ?? "" }
        v = (try? c.decodeIfPresent(Int.self, forKey: .v)) ?? 1
        kind = s(.kind); title = s(.title); number = s(.number); holder = s(.holder); expiry = s(.expiry); cvv = s(.cvv); pin = s(.pin)
        login = s(.login); secret = s(.secret); website = s(.website); notes = s(.notes); account = s(.account)
        colorIndex = (try? c.decodeIfPresent(Int.self, forKey: .colorIndex)) ?? 0
    }
    /// A brand-new vault item (own id) built from the shared data.
    var vaultItem: VaultItem? {
        guard let k = ItemKind(rawValue: kind) else { return nil }
        return VaultItem(kind: k, title: title, number: number, holder: holder, account: account, expiry: expiry, cvv: cvv, pin: pin, login: login,
                         secret: secret, website: website, notes: notes, colorIndex: colorIndex)
    }
}

enum ShareCrypto {
    static let info = Data("securecardwallet-share-v1".utf8)
    static func emailHash(_ email: String) -> String {
        SHA256.hash(data: Data(email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().utf8)).map { String(format: "%02x", $0) }.joined()
    }
    static func keyBoxKey(code: String, salt: Data) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: Data(RecoveryCode.normalize(code).utf8)), salt: salt,
                               info: Data("securecardwallet-share-key-v1".utf8), outputByteCount: 32)
    }
    private static func key(z: SharedSecret, salt: Data, epk: Data, rpk: Data) -> SymmetricKey {
        z.hkdfDerivedSymmetricKey(using: SHA256.self, salt: salt, sharedInfo: info + epk + rpk, outputByteCount: 32)
    }
    static func seal(_ plain: Data, to recipient: Data) throws -> (epk: Data, salt: Data, box: String) {
        let r = try P256.KeyAgreement.PublicKey(x963Representation: recipient)
        let e = P256.KeyAgreement.PrivateKey()
        let salt = SyncCrypto.randomSalt(); let epk = e.publicKey.x963Representation
        let k = key(z: try e.sharedSecretFromKeyAgreement(with: r), salt: salt, epk: epk, rpk: recipient)
        return (epk, salt, try SyncCrypto.seal(plain, k))
    }
    static func open(epk: Data, salt: Data, box: String, with priv: P256.KeyAgreement.PrivateKey) throws -> Data {
        let z = try priv.sharedSecretFromKeyAgreement(with: try P256.KeyAgreement.PublicKey(x963Representation: epk))
        return try SyncCrypto.open(box, key(z: z, salt: salt, epk: epk, rpk: priv.publicKey.x963Representation))
    }
}

enum ShareError: LocalizedError {
    case noUser, selfShare, notReady, unreadable, unconfirmed, otherCode, noEmail, notDeleted, tooLong
    var errorDescription: String? {
        switch self {
        case .noUser: "No Secure Card Wallet user with that email. Ask them to update the app, open Settings and confirm their email if asked."
        case .unconfirmed: "Confirm your email address first."
        case .selfShare: "That's your own account."
        case .notReady: "Sign in and set up your recovery code first."
        case .otherCode: "Enter the recovery code from your other device first, in Settings → Sync."
        case .noEmail: "Sharing needs an email address. Add one in Settings → Sign-in methods."
        case .unreadable: "This share couldn't be opened. Ask the sender to share it again."
        case .tooLong: "This item is too long to share."
        case .notDeleted: "Some shares couldn't be deleted. Try again."
        }
    }
}

extension FirestoreREST {
    /// POST to a collection (auto id).
    func create(_ collection: String, _ fields: [String: Any]) async throws {
        var r = URLRequest(url: URL(string: "\(Self.base)/\(collection)")!)
        r.httpMethod = "POST"; r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization"); r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try JSONSerialization.data(withJSONObject: ["fields": fields])
        let (data, resp) = try await URLSession.shared.data(for: r)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else { throw FSError.http(code, String(data: data, encoding: .utf8)?.prefix(200).description ?? "") }
    }
    /// The query for documents in `collection` where `field == value` and, if given, the number in `above.field` is greater than `above.value`.
    static func queryBody(_ collection: String, _ field: String, _ value: String, above: (field: String, value: Int64)? = nil) -> [String: Any] {
        func filter(_ field: String, _ op: String, _ value: [String: Any]) -> [String: Any] { ["fieldFilter": ["field": ["fieldPath": field], "op": op, "value": value]] }
        var condition = filter(field, "EQUAL", str(value))
        if let above { condition = ["compositeFilter": ["op": "AND", "filters": [condition, filter(above.field, "GREATER_THAN", int(above.value))]]] }
        return ["structuredQuery": ["from": [["collectionId": collection]], "where": condition]]
    }
    /// Documents in `collection` where `field == value` (see `queryBody`).
    func query(_ collection: String, _ field: String, _ value: String, above: (field: String, value: Int64)? = nil) async throws -> [(String, [String: Any])] {
        var r = URLRequest(url: URL(string: "\(Self.base):runQuery")!)
        r.httpMethod = "POST"; r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization"); r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try JSONSerialization.data(withJSONObject: Self.queryBody(collection, field, value, above: above))
        let (data, resp) = try await URLSession.shared.data(for: r)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else { throw FSError.http(code, String(data: data, encoding: .utf8)?.prefix(200).description ?? "") }
        let rows = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] ?? []
        return rows.compactMap { row in
            guard let d = row["document"] as? [String: Any], let name = d["name"] as? String else { return nil }
            return (String(name.split(separator: "/").last ?? ""), d["fields"] as? [String: Any] ?? [:])
        }
    }
    /// Shares sent to this account.
    func receivedShares(_ uid: String) async throws -> [(String, [String: Any])] {
        try await query("shares", "to", uid, above: Share.asksOnlyForUnexpired ? Share.unexpired(at: PortableItem.ms(Date())) : nil)
    }
}

struct Share: Identifiable, Equatable {
    var id: String
    var from: String, fromEmail: String, to: String, toEmail: String, mode: String, kind: String
    var epk: String, salt: String, box: String
    var createdAt: Int64, expiresAt: Int64
    var once: Bool { mode == "once" }
    var itemKind: ItemKind { ItemKind(rawValue: kind) ?? .note }

    /// Whether the inbox asks the server only for shares that haven't expired (see firebase/firestore.rules.expiry-draft).
    /// Keep this off until the index in firebase/firestore.indexes.json.expiry-draft has been created: without it that query fails and the inbox stays empty.
    static let asksOnlyForUnexpired = false
    /// The server compares with its own time when the request arrives, so ask for 5 minutes more than this device's time.
    static func unexpired(at now: Int64) -> (field: String, value: Int64) { ("expiresAt", now + 300_000) }

    init(id: String, f: [String: Any]) {
        self.id = id
        func s(_ k: String) -> String { FirestoreREST.str(f, k) ?? "" }
        from = s("from"); fromEmail = s("fromEmail"); to = s("to"); toEmail = s("toEmail"); mode = s("mode"); kind = s("kind")
        epk = s("epk"); salt = s("salt"); box = s("box")
        createdAt = FirestoreREST.int(f, "createdAt"); expiresAt = FirestoreREST.int(f, "expiresAt")
    }
}

/// Lets one piece of work in at a time. The rest wait for their turn.
final class OneAtATime {
    private var running = false, waiting: [CheckedContinuation<Void, Never>] = []
    @MainActor func run<T>(_ work: @MainActor () async throws -> T) async rethrows -> T {
        if running { await withCheckedContinuation { waiting.append($0) } }
        running = true
        defer { if waiting.isEmpty { running = false } else { waiting.removeFirst().resume() } }
        return try await work()
    }
}

@Observable final class ShareCenter {
    var inbox: [Share] = []
    var sent: [Share] = []
    var busy = false
    var message: String?
    /// Sharing needs a confirmed email, so nobody can pose as someone else's address.
    private(set) var needsConfirmation = false
    private let offForTests: Bool
    /// Off in UI tests, or for everyone when the remote "sharing" switch is off.
    var disabled: Bool { offForTests || !RemoteSwitches.sharing }
    private var keyCache: (uid: String, code: String, key: P256.KeyAgreement.PrivateKey)?
    private var published: String?
    /// Received shares this device is done with. They stay out of the inbox even if deleting them has to wait for a connection.
    private var finished: Set<String> = []

    init(disabled: Bool = false) { offForTests = disabled }

    /// A new key pair replaces the old one on every device, so only the account's own recovery code may make one.
    /// A device still holding a different code (sync asks for the right one) must leave the existing pair alone.
    static func mayCreateKey(code: String, vault: SyncManager.Meta?) -> Bool { vault.map { SyncManager.verify(code: code, meta: $0) } ?? true }

    /// Held while a key pair or share is being written, and during account deletion, so nothing is published again after it was deleted.
    private let writing = OneAtATime()
    @MainActor func paused<T>(_ work: @MainActor () async -> T) async -> T { await writing.run(work) }

    /// Loads (or creates) this account's sharing key pair and publishes the public key in the directory. Call it inside `writing`.
    @MainActor private func myKey(_ account: AccountStore, _ fs: FirestoreREST) async throws -> P256.KeyAgreement.PrivateKey {
        guard let uid = account.session?.uid, let code = account.recoveryCode, account.recoveryReady else { throw ShareError.notReady }
        let key: P256.KeyAgreement.PrivateKey
        if let c = keyCache, c.uid == uid, c.code == code { key = c.key }
        else if let f = try await fs.get("keys/\(uid)"), let salt = FirestoreREST.str(f, "salt").flatMap({ Data(base64Encoded: $0) }),
                let box = FirestoreREST.str(f, "box"), let raw = try? SyncCrypto.open(box, ShareCrypto.keyBoxKey(code: code, salt: salt)),
                let k = try? P256.KeyAgreement.PrivateKey(rawRepresentation: raw) {
            key = k
        } else {
            let vault = try await SyncManager.meta(uid: uid, fs: fs)
            guard Self.mayCreateKey(code: code, vault: vault) else { throw ShareError.otherCode }
            key = P256.KeyAgreement.PrivateKey(); let salt = SyncCrypto.randomSalt()
            try await fs.set("keys/\(uid)", ["pub": FirestoreREST.str(key.publicKey.x963Representation.base64EncodedString()),
                                            "salt": FirestoreREST.str(salt.base64EncodedString()),
                                            "box": FirestoreREST.str(try SyncCrypto.seal(key.rawRepresentation, ShareCrypto.keyBoxKey(code: code, salt: salt))),
                                            "updatedAt": FirestoreREST.int(PortableItem.ms(Date()))])
        }
        keyCache = (uid, code, key)
        let pub = key.publicKey.x963Representation.base64EncodedString()
        let email = account.session?.email ?? ""
        let confirmed = IDToken.emailConfirmed(fs.token)
        needsConfirmation = !email.isEmpty && !confirmed
        if !email.isEmpty, confirmed, published != uid + email + pub,
           (try? await fs.set("directory/\(ShareCrypto.emailHash(email))", ["uid": FirestoreREST.str(uid),
                "pub": FirestoreREST.str(pub), "updatedAt": FirestoreREST.int(PortableItem.ms(Date()))])) != nil {
            published = uid + email + pub
        }
        return key
    }

    @MainActor func send(_ item: VaultItem, to email: String, once: Bool, account: AccountStore) async -> Bool {
        busy = true; message = nil; defer { busy = false }
        guard !disabled else { message = "Sharing is paused for maintenance. Please try again later."; return false }
        do {
            if account.session?.email.isEmpty == true { await account.refreshProviders() }
            guard let me = account.session else { throw ShareError.notReady }
            guard !me.email.isEmpty else { throw ShareError.noEmail }
            let fs = FirestoreREST(token: try await account.freshToken())
            let target = email.trimmingCharacters(in: .whitespaces).lowercased()
            try await writing.run {
                _ = try await myKey(account, fs)
                guard !needsConfirmation else { throw ShareError.unconfirmed }
                guard let d = try await fs.get("directory/\(ShareCrypto.emailHash(target))"), let uid = FirestoreREST.str(d, "uid"),
                      let pub = FirestoreREST.str(d, "pub").flatMap({ Data(base64Encoded: $0) }) else { throw ShareError.noUser }
                guard uid != me.uid else { throw ShareError.selfShare }
                let sealed = try ShareCrypto.seal(try JSONEncoder().encode(SharePayload(item)), to: pub)
                guard sealed.box.count < 40_000 else { throw ShareError.tooLong }   // the server's limit
                let now = PortableItem.ms(Date())
                try await fs.create("shares", ["from": FirestoreREST.str(me.uid), "fromEmail": FirestoreREST.str(me.email), "to": FirestoreREST.str(uid),
                    "toEmail": FirestoreREST.str(target), "mode": FirestoreREST.str(once ? "once" : "keep"), "kind": FirestoreREST.str(item.kind.rawValue),
                    "epk": FirestoreREST.str(sealed.epk.base64EncodedString()), "salt": FirestoreREST.str(sealed.salt.base64EncodedString()),
                    "box": FirestoreREST.str(sealed.box), "createdAt": FirestoreREST.int(now),
                    "expiresAt": FirestoreREST.int(now + (once ? 24 : 24 * 30) * 3_600_000)])
            }
            message = once ? "Sent a one-time view to \(target)." : "Shared a copy with \(target)."
            await refresh(account: account)
            return true
        } catch { message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription; return false }
    }

    /// After the person opened the link: get a new token and publish this account so others can find it.
    @MainActor func recheckConfirmation(account: AccountStore) async {
        busy = true; message = nil; defer { busy = false }
        guard (try? await account.freshToken(renew: true)) != nil else { message = "Couldn't check. Try again."; return }
        await refresh(account: account)
        message = needsConfirmation ? "Not confirmed yet. Open the link in the email first." : "Email confirmed. You can share now."
    }

    @MainActor func refresh(account: AccountStore) async {
        guard !disabled, account.recoveryReady, let uid = account.session?.uid, let t = try? await account.freshToken() else { return }
        let fs = FirestoreREST(token: t)
        _ = try? await writing.run { try await myKey(account, fs) }   // make sure others can find us
        let now = PortableItem.ms(Date())
        if let rows = try? await fs.receivedShares(uid) {
            var keep: [Share] = []
            for (id, f) in rows { let s = Share(id: id, f: f); if s.expiresAt < now || finished.contains(id) { try? await fs.delete("shares/\(id)") } else { keep.append(s) } }
            inbox = keep.filter { !finished.contains($0.id) }.sorted { $0.createdAt > $1.createdAt }
        }
        if let rows = try? await fs.query("shares", "from", uid) {
            sent = rows.map { Share(id: $0.0, f: $0.1) }.filter { $0.expiresAt >= now }.sorted { $0.createdAt > $1.createdAt }
            // The recipient may not open the app again, so the sender deletes expired shares too.
            for (id, f) in rows where FirestoreREST.int(f, "expiresAt") < now { try? await fs.delete("shares/\(id)") }
        }
    }

    @MainActor func open(_ s: Share, account: AccountStore) async throws -> SharePayload {
        let fs = FirestoreREST(token: try await account.freshToken())
        let key = try await writing.run { try await myKey(account, fs) }
        guard let epk = Data(base64Encoded: s.epk), let salt = Data(base64Encoded: s.salt),
              let plain = try? ShareCrypto.open(epk: epk, salt: salt, box: s.box, with: key),
              let p = try? JSONDecoder().decode(SharePayload.self, from: plain) else { throw ShareError.unreadable }
        return p
    }

    /// Removes this account's directory entry, every share it sent or received, and its key pair. Throws when something couldn't be deleted.
    @MainActor func deleteAll(uid: String, email: String, token: String) async throws {
        guard !offForTests else { return }
        keyCache = nil; published = nil   // first, so a deletion that stops halfway is published again
        let fs = FirestoreREST(token: token)
        // The directory entry first, so nobody can send this account anything new. The server refuses to delete one that isn't there.
        let entry = "directory/\(ShareCrypto.emailHash(email))"
        if !email.isEmpty, let d = try await fs.get(entry), FirestoreREST.str(d, "uid") == uid { try await fs.delete(entry) }
        func shares() async throws -> [String] { try await (fs.query("shares", "from", uid) + fs.receivedShares(uid)).map { $0.0 } }
        for id in try await shares() { try? await fs.delete("shares/\(id)") }   // the other person may have just deleted it
        guard try await shares().isEmpty else { throw ShareError.notDeleted }
        try await fs.delete("keys/\(uid)")
        inbox = []; sent = []
    }

    @MainActor func remove(_ s: Share, account: AccountStore) async {
        // A received share leaves the inbox at once, so it can't be opened again meanwhile.
        if s.to == account.session?.uid { finished.insert(s.id); inbox.removeAll { $0.id == s.id } }
        guard let t = try? await account.freshToken(), (try? await FirestoreREST(token: t).delete("shares/\(s.id)")) != nil else { return }
        sent.removeAll { $0.id == s.id }
    }

    /// "Start fresh": the old key pair can't be opened without the lost code, so remove it and stop others from sending to it.
    @MainActor func removeKeys(account: AccountStore) async {
        guard !offForTests, let s = account.session, let t = try? await account.freshToken() else { return }
        let fs = FirestoreREST(token: t)
        if !s.email.isEmpty { try? await fs.delete("directory/\(ShareCrypto.emailHash(s.email))") }
        try? await fs.delete("keys/\(s.uid)")
        keyCache = nil; published = nil
    }
}

// MARK: - UI

struct ConfirmEmailNote: View {
    @Environment(ShareCenter.self) private var shares
    @Environment(AccountStore.self) private var account

    var body: some View {
        Text("Confirm that \(account.session?.email ?? "your email") is yours to share items and receive them.").font(.footnote)
        Button("Send link") { Task { shares.message = await account.sendConfirmation() } }
            .disabled(shares.busy).accessibilityIdentifier("sendConfirmation")
        Button("I've confirmed") { Task { await shares.recheckConfirmation(account: account) } }
            .disabled(shares.busy).accessibilityIdentifier("recheckConfirmation")
    }
}

struct ShareItemSheet: View {
    @Environment(ShareCenter.self) private var shares
    @Environment(AccountStore.self) private var account
    @Environment(\.dismiss) private var dismiss
    let item: VaultItem
    @State private var email = ""
    @State private var once = true

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Their email", text: $email).keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .accessibilityIdentifier("shareEmail")
                } footer: { Text("They need Secure Card Wallet and an account with this email.") }
                Section {
                    Picker("Access", selection: $once) {
                        Text("One-time view").tag(true)
                        Text("Permanent copy").tag(false)
                    }.pickerStyle(.segmented)
                } footer: {
                    Text(once ? "They can open it once and can't save it to their wallet. It disappears when they close it, or after 24 hours."
                              : "They can save their own copy to their wallet. Unopened shares expire after 30 days.")
                }
                if shares.needsConfirmation { Section { ConfirmEmailNote() } }
                if let m = shares.message { Text(m).foregroundStyle(.secondary) }
            }
            .navigationTitle("Share \(item.kind.title)").navigationBarTitleDisplayMode(.inline)
            .onAppear { shares.message = nil }
            .task { await shares.refresh(account: account) }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Send") { Task { if await shares.send(item, to: email, once: once, account: account) { dismiss() } } }
                        .disabled(!Validation.email(email.trimmingCharacters(in: .whitespaces)) || shares.busy || shares.needsConfirmation)
                }
            }
        }
    }
}

struct SharingSection: View {
    @Environment(ShareCenter.self) private var shares
    @Environment(AccountStore.self) private var account

    var body: some View {
        Section {
            if shares.needsConfirmation {
                ConfirmEmailNote()
                if let m = shares.message { Text(m).font(.footnote).foregroundStyle(.secondary) }
            }
            NavigationLink { InboxView() } label: {
                HStack { TileLabel("Shared with me", systemImage: "tray.and.arrow.down.fill"); Spacer()
                    if !shares.inbox.isEmpty { Text("\(shares.inbox.count)").font(.callout.bold()).foregroundStyle(.white).padding(.horizontal, 8).padding(.vertical, 2).background(.red, in: .capsule) } }
            }
            NavigationLink { SentView() } label: { TileLabel("Sent", systemImage: "paperplane.fill") }
        } header: { Text("Sharing") } footer: {
            Text("Share a card from its detail screen. Shares are end-to-end encrypted for the recipient only.")
        }
        .task { await shares.refresh(account: account) }
    }
}

struct InboxView: View {
    @Environment(ShareCenter.self) private var shares
    @Environment(AccountStore.self) private var account

    var body: some View {
        List {
            if shares.inbox.isEmpty { ContentUnavailableView("Nothing shared with you", systemImage: "tray") }
            ForEach(shares.inbox) { s in
                NavigationLink { ReceivedShareView(share: s) } label: {
                    HStack(spacing: 12) {
                        IconTile(symbol: s.itemKind.symbol, color: TileLabel.color(for: s.itemKind.symbol), size: 36)
                        VStack(alignment: .leading) {
                            Text("\(s.itemKind.title) from \(s.fromEmail.isEmpty ? "someone" : s.fromEmail)").lineLimit(1)
                            Text(s.once ? "One-time view" : "Permanent copy").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .themedRow()
            }
        }
        .scrollContentBackground(.hidden).background(AppBackground())
        .navigationTitle("Shared with me")
        .refreshable { await shares.refresh(account: account) }
        .task { await shares.refresh(account: account) }
    }
}

struct SentView: View {
    @Environment(ShareCenter.self) private var shares
    @Environment(AccountStore.self) private var account

    var body: some View {
        List {
            if shares.sent.isEmpty { ContentUnavailableView("No pending shares", systemImage: "paperplane") }
            ForEach(shares.sent) { s in
                HStack(spacing: 12) {
                    IconTile(symbol: s.itemKind.symbol, color: TileLabel.color(for: s.itemKind.symbol), size: 36)
                    VStack(alignment: .leading) {
                        Text("\(s.itemKind.title) to \(s.toEmail)").lineLimit(1)
                        Text((s.once ? "One-time view" : "Permanent copy") + " · not opened yet").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Revoke", role: .destructive) { Task { await shares.remove(s, account: account) } }.buttonStyle(.borderless)
                }
                .themedRow()
            }
        }
        .scrollContentBackground(.hidden).background(AppBackground())
        .navigationTitle("Sent")
        .refreshable { await shares.refresh(account: account) }
    }
}

struct ReceivedShareView: View {
    @Environment(LockManager.self) private var lock
    @Environment(ShareCenter.self) private var shares
    @Environment(AccountStore.self) private var account
    @Environment(VaultStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let share: Share
    @State private var payload: SharePayload?
    @State private var error: String?
    @State private var reveal = false
    @State private var flipped = false

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                if let p = payload, let item = p.vaultItem {
                    if item.kind == .bankCard || item.kind == .discountCard {
                        CardFace(item: item, flipped: flipped, reveal: reveal)
                            .onTapGesture { if item.kind == .bankCard { withAnimation(Animation.cardFlip) { flipped.toggle() } } }
                    } else { IconTile(symbol: item.kind.symbol, color: TileLabel.color(for: item.kind.symbol), size: 80) }
                    Text(item.title).font(.title2.bold())
                    if item.kind != .discountCard {   // a discount card hides nothing
                        Button { reveal.toggle() } label: { Label(reveal ? "Hide" : "Reveal", systemImage: reveal ? "eye.slash" : "eye") }.buttonStyle(.glass)
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(rows(item), id: \.0) { r in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(r.0).font(.caption).foregroundStyle(.secondary)
                                Text(r.2 && !reveal ? String(repeating: "•", count: min(max(r.1.count, 4), 16)) : r.1).font(.body.monospaced())
                            }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 10)
                        }
                    }.padding(.horizontal, 18).appGlass(in: .rect(cornerRadius: 22))
                    if share.once {
                        Label("One-time view — this disappears when you close it.", systemImage: "eye.trianglebadge.exclamationmark").font(.footnote).foregroundStyle(.secondary)
                    } else {
                        Button {
                            store.upsert(item); Task { await shares.remove(share, account: account) }; dismiss()
                        } label: { Label("Save to my wallet", systemImage: "square.and.arrow.down").frame(maxWidth: .infinity, minHeight: 36) }
                            .buttonStyle(.glassProminent).accessibilityIdentifier("saveShare")
                    }
                } else if let error {
                    ContentUnavailableView("Can't open", systemImage: "exclamationmark.lock", description: Text(error))
                } else { ProgressView().padding(40) }
                Text("From \(share.fromEmail)").font(.footnote).foregroundStyle(.secondary)
            }.padding()
        }
        .onChange(of: lock.timesLeft) { reveal = false }
        .background(AppBackground())
        .navigationTitle(share.once ? "One-time view" : "Shared with you").navigationBarTitleDisplayMode(.inline)
        .task {
            do { payload = try await shares.open(share, account: account) } catch { self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription }
        }
        // A one-time share that never opened stays, to try again.
        .onDisappear { if share.once, payload?.vaultItem != nil { Task { await shares.remove(share, account: account) } } }
    }

    private func rows(_ i: VaultItem) -> [(String, String, Bool)] {
        [("Card number", i.kind == .bankCard ? CardLogic.formatted(i.number) : i.number, false), ("Cardholder", i.holder, false), ("Account number", i.account, false), ("Expiry", i.expiry, false),
         ("CVV/CVC", i.cvv, true), ("PIN", i.pin, true), ("Login", i.login, false), ("Password", i.secret, true), ("Website", i.website, false),
         (i.kind == .note ? "Note" : "Notes", i.notes, i.kind == .note)].filter { !$0.1.isEmpty }
    }
}
