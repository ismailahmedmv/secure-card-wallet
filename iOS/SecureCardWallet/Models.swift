import Foundation

enum ItemKind: String, Codable, CaseIterable, Identifiable {
    case bankCard, discountCard, password, note
    var id: String { rawValue }
    var title: String {
        switch self { case .bankCard: "Bank Card"; case .discountCard: "Discount Card"; case .password: "Password"; case .note: "Secure Note" }
    }
    var symbol: String {
        switch self { case .bankCard: "creditcard.fill"; case .discountCard: "tag.fill"; case .password: "key.fill"; case .note: "note.text" }
    }
}

struct VaultItem: Codable, Identifiable, Hashable {
    var id = UUID()
    var kind: ItemKind
    var title: String = ""
    var number: String = ""
    var holder: String = ""
    var expiry: String = ""
    var cvv: String = ""
    var pin: String = ""
    var login: String = ""
    var secret: String = ""
    var website: String = ""
    var notes: String = ""
    var colorIndex: Int = 0
    var favorite: Bool = false
    var updated: Date = Date()
}

enum ExpiryStatus: Equatable { case valid, soon, expired, unknown }
enum CardBrand: String { case visa = "VISA", mastercard = "mastercard", amex = "AMEX", discover = "DISCOVER", unionpay = "UnionPay", generic = "CARD" }

enum CardLogic {
    static func digits(_ s: String) -> String { s.filter(\.isNumber) }

    static func luhnValid(_ s: String) -> Bool {
        let d = digits(s)
        guard (12...19).contains(d.count) else { return false }
        var sum = 0
        for (i, ch) in d.reversed().enumerated() {
            var v = ch.wholeNumberValue ?? 0
            if i % 2 == 1 { v *= 2; if v > 9 { v -= 9 } }
            sum += v
        }
        return sum % 10 == 0
    }

    static func brand(for s: String) -> CardBrand {
        let d = digits(s)
        if d.hasPrefix("34") || d.hasPrefix("37") { return .amex }
        if d.hasPrefix("4") { return .visa }
        if let p2 = Int(d.prefix(2)), d.count >= 2, (51...55).contains(p2) { return .mastercard }
        if let p4 = Int(d.prefix(4)), d.count >= 4, (2221...2720).contains(p4) { return .mastercard }
        if d.hasPrefix("6011") || d.hasPrefix("65") { return .discover }
        if d.hasPrefix("62") { return .unionpay }
        return .generic
    }

    static func formatted(_ s: String) -> String {
        var out = ""
        for (i, ch) in digits(s).enumerated() { if i > 0 && i % 4 == 0 { out += " " }; out.append(ch) }
        return out
    }

    static func masked(_ s: String) -> String {
        let d = digits(s)
        guard d.count >= 4 else { return d }
        return "•••• •••• •••• " + d.suffix(4)
    }

    static func expiryStatus(_ mmyy: String, now: Date = Date(), calendar: Calendar = .current) -> ExpiryStatus {
        let parts = mmyy.split(separator: "/")
        guard parts.count == 2, let m = Int(parts[0]), let y = Int(parts[1]), (1...12).contains(m) else { return .unknown }
        let year = y < 100 ? 2000 + y : y
        guard let start = calendar.date(from: DateComponents(year: year, month: m, day: 1)),
              let end = calendar.date(byAdding: .month, value: 1, to: start) else { return .unknown }
        if now >= end { return .expired }
        if let soon = calendar.date(byAdding: .day, value: 60, to: now), soon >= end { return .soon }
        return .valid
    }
}

enum PasswordGenerator {
    static let symbolSet = "!@#$%^&*-_=+?"
    /// Uses SystemRandomNumberGenerator (cryptographically secure) via randomElement/shuffled.
    static func generate(length: Int = 16, uppercase: Bool = true, digits: Bool = true, symbols: Bool = true) -> String {
        var pools = ["abcdefghijkmnopqrstuvwxyz"]
        if uppercase { pools.append("ABCDEFGHJKLMNPQRSTUVWXYZ") }
        if digits { pools.append("23456789") }
        if symbols { pools.append(symbolSet) }
        let len = max(length, pools.count)
        var chars: [Character] = pools.map { $0.randomElement()! }
        let all = pools.joined()
        while chars.count < len { chars.append(all.randomElement()!) }
        return String(chars.shuffled())
    }

    /// 0 (weak) ... 4 (very strong)
    static func strength(_ p: String) -> Int {
        let classes = [p.contains(where: \.isLowercase), p.contains(where: \.isUppercase),
                       p.contains(where: \.isNumber), p.contains { !$0.isLetter && !$0.isNumber }].filter { $0 }.count
        var s = 0
        if p.count >= 8 { s += 1 }
        if p.count >= 12 { s += 1 }
        if classes >= 3 && p.count >= 8 { s += 1 }
        if p.count >= 16 && classes == 4 { s += 1 }
        return s
    }
}
