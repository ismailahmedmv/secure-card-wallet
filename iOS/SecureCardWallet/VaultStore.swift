import Foundation
import Observation

@Observable final class VaultStore {
    var items: [VaultItem] = []
    /// Deleted item ids (lowercased) → deletion time in ms, until the deletion has been synced.
    private(set) var tombstones: [String: Int64] = [:]
    /// Ids (lowercased) of items a restore brought back, until a sync has kept them.
    private(set) var restored: Set<String> = []
    /// The key or the vault file can't be read right now, for example because the device is locked. Nothing is saved until `retryLoad()` works.
    private(set) var unavailable = false
    /// The last change is only in memory, for example because the device is full. `retrySave()` tries again.
    private(set) var saveFailed = false
    static let saveFailedNote = "Your latest changes aren't saved yet. Free up some space on this device and keep the app open."
    private var crypto: VaultCrypto?
    private let fileURL: URL?
    private let loadKey: () -> VaultCrypto?

    /// `dir` and `loadKey` are only set by tests.
    init(inMemory: Bool = false, seed: Bool = false, dir: URL? = nil,
         loadKey: @escaping () -> VaultCrypto? = { VaultCrypto.loadOrCreateKey().map(VaultCrypto.init(key:)) }) {
        self.loadKey = loadKey
        if inMemory {
            fileURL = nil
        } else {
            let dir = dir ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            fileURL = dir.appendingPathComponent("vault.sealed")
        }
        load()
        if seed && items.isEmpty { items = Self.demoItems; save() }
    }

    func items(of kind: ItemKind) -> [VaultItem] {
        items.filter { $0.kind == kind }
            .sorted { ($0.favorite ? 0 : 1, $0.title.lowercased()) < ($1.favorite ? 0 : 1, $1.title.lowercased()) }
    }
    /// Bank cards that have expired or will soon, the oldest date first.
    var expiring: [VaultItem] {
        items.filter { $0.kind == .bankCard && [.soon, .expired].contains(CardLogic.expiryStatus($0.expiry)) }
            .sorted { (CardLogic.lastMonth($0.expiry) ?? .distantPast) < (CardLogic.lastMonth($1.expiry) ?? .distantPast) }
    }
    /// Everything that matches, by kind.
    func search(_ query: String) -> [(kind: ItemKind, items: [VaultItem])] {
        ItemKind.allCases.map { k in (kind: k, items: items(of: k).filter { $0.matches(query) }) }.filter { !$0.items.isEmpty }
    }

    func upsert(_ item: VaultItem) {
        var i = item; i.updated = Date()
        if let idx = items.firstIndex(where: { $0.id == i.id }) { items[idx] = i } else { items.append(i) }
        save()
    }
    func delete(_ item: VaultItem) {
        items.removeAll { $0.id == item.id }
        tombstones[item.id.uuidString.lowercased()] = PortableItem.ms(Date()); saveTombstones()
        save()
    }
    /// Local wipe only (sign-out / account deletion): nothing is deleted from the synced copy.
    func eraseAll() { items = []; tombstones = [:]; saveTombstones(); save() }
    /// "Erase all data" in Settings: deletes every item the way a single delete does, so the erase also
    /// reaches the synced copy. A local-only wipe was undone by the next sync, which pulled everything back.
    func deleteAll() {
        let now = PortableItem.ms(Date())
        for it in items { tombstones[it.id.uuidString.lowercased()] = now }
        items = []; saveTombstones(); save()
    }

    func applySync(upserts: [VaultItem], removing: Set<String>) {
        items.removeAll { removing.contains($0.id.uuidString.lowercased()) }
        for it in upserts {
            if let idx = items.firstIndex(where: { $0.id == it.id }) { items[idx] = it } else { items.append(it) }
            tombstones.removeValue(forKey: it.id.uuidString.lowercased())
        }
        saveTombstones(); save()
    }
    func clearTombstones(_ ids: [String]) { guard !ids.isEmpty else { return }; ids.forEach { tombstones.removeValue(forKey: $0) }; saveTombstones() }
    private func saveTombstones() {
        if unavailable { return }
        restored.formIntersection(items.map { $0.id.uuidString.lowercased() })   // only matters while the item is here
        if fileURL != nil { UserDefaults.standard.set(tombstones, forKey: "sync.tombstones"); UserDefaults.standard.set(Array(restored), forKey: "sync.restored") }
    }
    /// After a sync: the restored items it handled are ordinary again, with the time they were uploaded with.
    func clearRestored(_ ids: Set<String>, uploaded: [PortableItem]) {
        guard !ids.isEmpty else { return }
        for p in uploaded where ids.contains(p.id) {
            if let idx = items.firstIndex(where: { $0.id.uuidString.lowercased() == p.id }), PortableItem.ms(items[idx].updated) < p.updated {
                items[idx].updated = Date(timeIntervalSince1970: Double(p.updated) / 1000)
            }
        }
        restored.subtract(ids); saveTombstones(); save()
    }

    /// Merge restored items by id; the newest `updated` wins. Returns (added, updated).
    /// Backups store dates as milliseconds (a Double), so a restored date can differ from the original
    /// by a rounding error. Compare at millisecond precision so an unchanged item never counts as newer.
    static func millis(_ d: Date) -> Int64 { Int64((d.timeIntervalSince1970 * 1000).rounded()) }

    @discardableResult func merge(_ incoming: [VaultItem]) -> (Int, Int) {
        // Items that aren't here are being brought back: forget that they were deleted, and have the next sync keep them.
        let back = Set(incoming.map { $0.id.uuidString.lowercased() }).subtracting(items.map { $0.id.uuidString.lowercased() })
        back.forEach { tombstones.removeValue(forKey: $0) }; restored.formUnion(back)
        var added = 0, updated = 0
        for it in incoming {
            if let idx = items.firstIndex(where: { $0.id == it.id }) {
                if Self.millis(it.updated) > Self.millis(items[idx].updated) {
                    let ours = items[idx].account; items[idx] = it; updated += 1
                    if it.account.isEmpty { items[idx].account = ours }   // a backup from an older version has no account numbers
                }
            } else { items.append(it); added += 1 }
        }
        saveTombstones(); save()
        return (added, updated)
    }

    /// Tries again to read a vault that was unavailable.
    func retryLoad() { if unavailable { load() } }

    /// Only "no key yet" and "no file yet" mean an empty vault. After any other failure nothing may be saved over what is there.
    private func load() {
        guard let fileURL else { return }
        unavailable = true
        if crypto == nil { crypto = loadKey() }
        guard let crypto else { return }
        do {
            let data = try Data(contentsOf: fileURL)
            if let plain = try? crypto.open(data), let decoded = try? JSONDecoder().decode([VaultItem].self, from: plain) { items = decoded }
            else { try FileManager.default.moveItem(at: fileURL, to: Self.unusedName(for: fileURL)) }   // not readable with this key: keep it
        }
        catch CocoaError.fileReadNoSuchFile {}   // nothing saved yet
        catch { return }
        tombstones = (UserDefaults.standard.dictionary(forKey: "sync.tombstones") as? [String: Int64]) ?? [:]
        restored = Set(UserDefaults.standard.stringArray(forKey: "sync.restored") ?? [])
        unavailable = false
    }
    /// vault.sealed.unreadable, or vault.sealed.unreadable-2 and so on if an earlier one is still there.
    private static func unusedName(for url: URL) -> URL {
        var to = url.appendingPathExtension("unreadable"), n = 1
        while FileManager.default.fileExists(atPath: to.path) { n += 1; to = url.appendingPathExtension("unreadable-\(n)") }
        return to
    }
    private func save() {
        guard let fileURL, let crypto, !unavailable else { return }
        do {
            let plain = try JSONEncoder().encode(items)
            try crypto.seal(plain).write(to: fileURL, options: [.atomic, .completeFileProtection])
            saveFailed = false
        } catch { saveFailed = true }
    }
    func retrySave() { if saveFailed { save() } }

    static let demoItems: [VaultItem] = [
        VaultItem(kind: .bankCard, title: "Everyday Visa", number: "4111 1111 1111 1111", holder: "ALEX MORGAN", account: "7730 0001 2345", expiry: "09/29", cvv: "123", pin: "4821", colorIndex: 0, favorite: true),
        VaultItem(kind: .bankCard, title: "Travel Card", number: "5555 5555 5555 4444", holder: "ALEX MORGAN", expiry: "12/26", cvv: "456", colorIndex: 2),
        VaultItem(kind: .bankCard, title: "Gold Amex", number: "3782 822463 10005", holder: "ALEX MORGAN", expiry: "08/28", cvv: "7890", colorIndex: 3),
        VaultItem(kind: .discountCard, title: "Coffee Club", number: "2938471029", holder: "Alex", colorIndex: 5),
        VaultItem(kind: .discountCard, title: "City Gym", number: "GYM-004512", holder: "Alex Morgan", colorIndex: 4),
        VaultItem(kind: .password, title: "GitHub", login: "alex@example.com", secret: "t7#Vq9!mZp2&Lx4R", website: "github.com", colorIndex: 5),
        VaultItem(kind: .password, title: "Netflix", login: "alex@example.com", secret: "Popcorn-2026!", website: "netflix.com", colorIndex: 6),
        VaultItem(kind: .password, title: "Gmail", login: "alex.morgan@example.com", secret: "Kf8@wN3e$Ty6", website: "mail.google.com", colorIndex: 1),
        VaultItem(kind: .note, title: "Home Wi-Fi", notes: "Network: Home-5G\nPassword: sunset-palm-42", colorIndex: 7),
        VaultItem(kind: .note, title: "Passport", notes: "No. A1234567 · Expires 2031-04-30", colorIndex: 0)
    ]
}
