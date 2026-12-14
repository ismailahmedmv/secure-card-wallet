import Foundation
import Observation

@Observable final class VaultStore {
    var items: [VaultItem] = []
    /// Deleted item ids (lowercased) → deletion time in ms, until the deletion has been synced.
    private(set) var tombstones: [String: Int64] = (UserDefaults.standard.dictionary(forKey: "sync.tombstones") as? [String: Int64]) ?? [:]
    private let crypto: VaultCrypto?
    private let fileURL: URL?

    init(inMemory: Bool = false, seed: Bool = false) {
        if inMemory {
            crypto = nil; fileURL = nil
        } else {
            crypto = VaultCrypto(key: VaultCrypto.loadOrCreateKey())
            let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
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
    var expiringCount: Int { items.filter { $0.kind == .bankCard && [.soon, .expired].contains(CardLogic.expiryStatus($0.expiry)) }.count }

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
    private func saveTombstones() { if fileURL != nil { UserDefaults.standard.set(tombstones, forKey: "sync.tombstones") } }

    /// Merge restored items by id; the newest `updated` wins. Returns (added, updated).
    @discardableResult func merge(_ incoming: [VaultItem]) -> (Int, Int) {
        var added = 0, updated = 0
        for it in incoming {
            if let idx = items.firstIndex(where: { $0.id == it.id }) {
                if it.updated > items[idx].updated { items[idx] = it; updated += 1 }
            } else { items.append(it); added += 1 }
        }
        save()
        return (added, updated)
    }

    private func load() {
        guard let fileURL, let crypto, let data = try? Data(contentsOf: fileURL),
              let plain = try? crypto.open(data),
              let decoded = try? JSONDecoder().decode([VaultItem].self, from: plain) else { return }
        items = decoded
    }
    private func save() {
        guard let fileURL, let crypto else { return }
        do {
            let plain = try JSONEncoder().encode(items)
            try crypto.seal(plain).write(to: fileURL, options: [.atomic, .completeFileProtection])
        } catch { print("Vault save failed: \(error)") }
    }

    static let demoItems: [VaultItem] = [
        VaultItem(kind: .bankCard, title: "Everyday Visa", number: "4111 1111 1111 1111", holder: "ALEX MORGAN", expiry: "09/29", cvv: "123", pin: "4821", colorIndex: 0, favorite: true),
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
