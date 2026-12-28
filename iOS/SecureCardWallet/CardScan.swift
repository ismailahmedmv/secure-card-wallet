import SwiftUI
import Vision
import VisionKit
import PhotosUI
import CoreNFC

// MARK: - Result

struct CardScanResult: Equatable {
    var number = ""
    var expiry = ""   // MM/YY
    var holder = ""
    var label = ""    // e.g. application label from the chip ("VISA DEBIT")
    var isEmpty: Bool { number.isEmpty && expiry.isEmpty && holder.isEmpty }
}

extension VaultItem {
    /// Fills the item from a scan without overwriting what the user already typed (except number/expiry, which the scan is authoritative for).
    mutating func apply(_ r: CardScanResult) {
        if !r.number.isEmpty { number = kind == .bankCard ? CardLogic.formatted(r.number) : r.number }
        if !r.expiry.isEmpty { expiry = r.expiry }
        if !r.holder.isEmpty && holder.trimmingCharacters(in: .whitespaces).isEmpty { holder = r.holder }
        if title.trimmingCharacters(in: .whitespaces).isEmpty {
            if !r.label.isEmpty { title = r.label.capitalized }
            else if kind == .bankCard, !r.number.isEmpty { title = CardTextParser.brandName(r.number) }
        }
    }
}

// MARK: - OCR text parsing (pure, unit-tested)

enum CardTextParser {
    static let holderStopWords: Set<String> = ["VALID", "THRU", "FROM", "UNTIL", "GOOD", "EXPIRES", "EXP", "END", "MONTH", "YEAR",
        "BANK", "VISA", "DEBIT", "CREDIT", "MASTERCARD", "MAESTRO", "PLATINUM", "GOLD", "CLASSIC", "ELECTRON", "MEMBER", "SINCE",
        "CARD", "INTERNATIONAL", "WORLD", "BUSINESS", "SIGNATURE", "INFINITE", "PREPAID", "ELITE", "PREMIER", "REWARDS", "AMERICAN",
        "EXPRESS", "DISCOVER", "UNIONPAY", "JCB", "CONTACTLESS", "AUTHORIZED", "NOT", "TRANSFERABLE", "CUSTOMER", "SERVICE", "PLC",
        "LTD", "LIMITED", "CORPORATE", "COMMERCIAL", "TITANIUM", "SELECT", "STANDARD", "PAYPASS", "PAYWAVE", "MILES", "CASHBACK"]

    static func brandName(_ number: String) -> String {
        switch CardLogic.brand(for: number) {
        case .visa: "Visa"; case .mastercard: "Mastercard"; case .amex: "American Express"
        case .discover: "Discover"; case .unionpay: "UnionPay"; case .generic: "Bank Card"
        }
    }

    /// Maps characters OCR commonly confuses with digits.
    static func digitize(_ s: String) -> String {
        let map: [Character: Character] = ["O": "0", "o": "0", "D": "0", "Q": "0", "I": "1", "l": "1", "|": "1", "S": "5", "B": "8", "Z": "2"]
        return String(s.map { map[$0] ?? $0 })
    }

    static func cardNumber(in lines: [String]) -> String? {
        var candidates: [String] = []
        for (i, line) in lines.enumerated() {
            let raw = line.filter(\.isNumber)
            guard raw.count >= 4 else { continue }
            let fixed = digitize(line)
            for m in fixed.matches(of: /(?:\d[ \-]?){12,19}/) { candidates.append(String(m.output).filter(\.isNumber)) }
            // numbers split over two OCR lines (e.g. "4111 1111" / "1111 1111")
            if i + 1 < lines.count {
                let joined = (fixed + " " + digitize(lines[i + 1]))
                for m in joined.matches(of: /(?:\d[ \-]?){12,19}/) { candidates.append(String(m.output).filter(\.isNumber)) }
            }
        }
        // Prefer the longest Luhn-valid run; also try trimming over-long runs.
        var valid: [String] = []
        for c in candidates {
            if CardLogic.luhnValid(c) { valid.append(c); continue }
            if c.count > 16 {
                for len in stride(from: min(19, c.count - 1), through: 13, by: -1) {
                    for start in 0...(c.count - len) {
                        let sub = String(c.dropFirst(start).prefix(len))
                        if CardLogic.luhnValid(sub) && CardLogic.brand(for: sub) != .generic { valid.append(sub) }
                    }
                }
            }
        }
        return valid.max { a, b in
            let sa = (CardLogic.brand(for: a) != .generic ? 100 : 0) + (a.count == 16 ? 10 : 0) + a.count
            let sb = (CardLogic.brand(for: b) != .generic ? 100 : 0) + (b.count == 16 ? 10 : 0) + b.count
            return sa < sb
        }
    }

    static func expiry(in lines: [String]) -> String? {
        var found: [(m: Int, y: Int)] = []
        for line in lines {
            let fixed = digitize(line)
            for m in fixed.matches(of: /(?:^|\D)(0[1-9]|1[0-2])\s?[\/\-]\s?(20\d{2}|\d{2})(?!\d)/) {
                guard let mm = Int(m.output.1), var yy = Int(m.output.2) else { continue }
                if yy > 2000 { yy -= 2000 }
                found.append((mm, yy))
            }
        }
        // "Valid from" and "Valid thru" may both be printed: the expiry is the latest date.
        guard let best = found.max(by: { ($0.y * 12 + $0.m) < ($1.y * 12 + $1.m) }) else { return nil }
        return String(format: "%02d/%02d", best.m, best.y)
    }

    static func holder(in lines: [String]) -> String? {
        for line in lines {
            let t = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard (5...28).contains(t.count), t.allSatisfy({ $0.isLetter || $0 == " " || $0 == "." || $0 == "-" || $0 == "'" }) else { continue }
            let upper = t.uppercased()
            guard t == upper else { continue }  // embossed names are upper case
            let words = upper.split(separator: " ").map(String.init)
            guard (2...4).contains(words.count), words.allSatisfy({ !holderStopWords.contains($0.trimmingCharacters(in: .punctuationCharacters)) }) else { continue }
            return words.joined(separator: " ")
        }
        return nil
    }

    static func parse(lines: [String]) -> CardScanResult {
        let all = lines.flatMap { $0.components(separatedBy: .newlines) }.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        return CardScanResult(number: cardNumber(in: all) ?? "", expiry: expiry(in: all) ?? "", holder: holder(in: all) ?? "")
    }
}

// MARK: - EMV contactless (pure logic, transport injected so it can be unit-tested)

struct TLV: Equatable {
    let tag: UInt32
    let value: [UInt8]
    let children: [TLV]

    static func parse(_ bytes: [UInt8]) -> [TLV] {
        var out: [TLV] = []
        var i = 0
        while i < bytes.count {
            if bytes[i] == 0x00 || bytes[i] == 0xFF { i += 1; continue }   // padding
            let first = bytes[i]
            var tag = UInt32(first); i += 1
            if first & 0x1F == 0x1F {
                while i < bytes.count { let b = bytes[i]; tag = (tag << 8) | UInt32(b); i += 1; if b & 0x80 == 0 { break } }
            }
            guard i < bytes.count else { break }
            var len = Int(bytes[i]); i += 1
            if len == 0x81 { guard i < bytes.count else { break }; len = Int(bytes[i]); i += 1 }
            else if len == 0x82 { guard i + 1 < bytes.count else { break }; len = Int(bytes[i]) << 8 | Int(bytes[i + 1]); i += 2 }
            else if len > 0x82 { break }
            guard i + len <= bytes.count else { break }
            let value = Array(bytes[i..<(i + len)]); i += len
            out.append(TLV(tag: tag, value: value, children: first & 0x20 != 0 ? parse(value) : []))
        }
        return out
    }

    static func findAll(_ tag: UInt32, in nodes: [TLV]) -> [[UInt8]] {
        nodes.flatMap { n in (n.tag == tag ? [n.value] : []) + findAll(tag, in: n.children) }
    }
    static func find(_ tag: UInt32, in nodes: [TLV]) -> [UInt8]? { findAll(tag, in: nodes).first }
}

enum EMVError: LocalizedError {
    case noCardData, transport
    var errorDescription: String? {
        switch self {
        case .noCardData: "Couldn't read a card number from this card. Try the camera instead."
        case .transport: "The card was moved too soon. Hold it still and try again."
        }
    }
}

enum EMV {
    static let ppse: [UInt8] = Array("2PAY.SYS.DDF01".utf8)
    /// Used if the card has no PPSE directory. Keep in sync with Info.plist select-identifiers.
    static let knownAIDs: [[UInt8]] = [
        "A0000000031010", "A0000000032010", "A0000000041010", "A0000000043060", "A00000002501",
        "A0000001523010", "A0000000651010", "A000000333010101", "A000000333010102", "A0000000980840",
    ].map(hex)

    static func hex(_ s: String) -> [UInt8] {
        var out: [UInt8] = []; var it = s.makeIterator()
        while let a = it.next(), let b = it.next() { out.append(UInt8(String([a, b]), radix: 16) ?? 0) }
        return out
    }
    static func hexString(_ b: [UInt8]) -> String { b.map { String(format: "%02X", $0) }.joined() }

    static func select(_ aid: [UInt8]) -> [UInt8] { [0x00, 0xA4, 0x04, 0x00, UInt8(aid.count)] + aid + [0x00] }
    static func readRecord(sfi: UInt8, record: UInt8) -> [UInt8] { [0x00, 0xB2, record, (sfi << 3) | 0x04, 0x00] }

    /// Parses a PDOL (tag+length list) and returns terminal data filled with sensible defaults.
    static func pdolData(_ pdol: [UInt8], date: Date = Date()) -> [UInt8] {
        var out: [UInt8] = []; var i = 0
        let comps = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: date)
        func bcd(_ v: Int) -> UInt8 { UInt8(((v / 10) % 10) << 4 | (v % 10)) }
        while i < pdol.count {
            var tag = UInt32(pdol[i]); let first = pdol[i]; i += 1
            if first & 0x1F == 0x1F { while i < pdol.count { let b = pdol[i]; tag = (tag << 8) | UInt32(b); i += 1; if b & 0x80 == 0 { break } } }
            guard i < pdol.count else { break }
            let len = Int(pdol[i]); i += 1
            var v: [UInt8]
            switch tag {
            case 0x9F66: v = [0x36, 0x20, 0x40, 0x00]                     // TTQ: contactless EMV + MSD, online capable
            case 0x9F1A, 0x5F2A: v = [0x08, 0x40]                           // country / currency (USD)
            case 0x9A: v = [bcd(comps.year ?? 2026), bcd(comps.month ?? 1), bcd(comps.day ?? 1)]
            case 0x9C: v = [0x00]                                           // purchase
            case 0x9F37: v = (0..<4).map { _ in UInt8.random(in: 0...255) }  // unpredictable number
            case 0x9F35: v = [0x22]                                         // terminal type
            case 0x9F40: v = [0x60, 0x00, 0x00, 0x00, 0x00]
            case 0x9F33: v = [0xE0, 0x08, 0x08]
            default: v = []
            }
            if v.count < len { v += [UInt8](repeating: 0, count: len - v.count) }
            out += v.prefix(len)
        }
        return out
    }

    static func gpo(pdol: [UInt8]?) -> [UInt8] {
        let data = pdol.map { pdolData($0) } ?? []
        let body: [UInt8] = [0x83, UInt8(data.count)] + data
        return [0x80, 0xA8, 0x00, 0x00, UInt8(body.count)] + body + [0x00]
    }

    struct AFLEntry: Equatable { let sfi: UInt8; let first: UInt8; let last: UInt8 }

    static func afl(fromGPO data: [UInt8]) -> [AFLEntry] {
        let nodes = TLV.parse(data)
        var raw: [UInt8] = []
        if let a = TLV.find(0x94, in: nodes) { raw = a }
        else if let f1 = TLV.find(0x80, in: nodes), f1.count > 2 { raw = Array(f1.dropFirst(2)) }  // format 1: AIP(2) + AFL
        var out: [AFLEntry] = []
        var i = 0
        while i + 3 < raw.count {
            let sfi = raw[i] >> 3, first = raw[i + 1], last = raw[i + 2]
            if sfi > 0 && first > 0 && last >= first { out.append(AFLEntry(sfi: sfi, first: first, last: last)) }
            i += 4
        }
        return out
    }

    static func extract(from data: [UInt8], into r: inout CardScanResult) {
        let nodes = TLV.parse(data)
        if r.number.isEmpty, let pan = TLV.find(0x5A, in: nodes) {
            r.number = hexString(pan).replacingOccurrences(of: "F", with: "")
        }
        if r.expiry.isEmpty, let e = TLV.find(0x5F24, in: nodes), e.count >= 2 {
            let s = hexString(e); r.expiry = String(s.dropFirst(2).prefix(2)) + "/" + String(s.prefix(2))
        }
        for tag in [UInt32(0x57), 0x9F6B] {
            guard let t2 = TLV.find(tag, in: nodes) else { continue }
            let s = hexString(t2)
            guard let d = s.firstIndex(of: "D") else { continue }
            let pan = String(s[..<d]), rest = s[s.index(after: d)...]
            if r.number.isEmpty, (12...19).contains(pan.count) { r.number = pan }
            if r.expiry.isEmpty, rest.count >= 4 {
                let yymm = String(rest.prefix(4)); r.expiry = String(yymm.suffix(2)) + "/" + String(yymm.prefix(2))
            }
        }
        if r.holder.isEmpty, let n = TLV.find(0x5F20, in: nodes) { r.holder = cleanName(n) }
    }

    static func cleanName(_ bytes: [UInt8]) -> String {
        let s = String(decoding: bytes, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters))
        let parts = s.split(separator: "/").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let name = parts.count == 2 ? "\(parts[1]) \(parts[0])" : parts.joined(separator: " ")
        let up = name.uppercased()
        if up.isEmpty || up.contains("CARDHOLDER") || up.contains("CUSTOMER") || up == "VISA" { return "" }
        return up
    }
}

typealias APDUTransport = ([UInt8]) async throws -> [UInt8]   // returns response data + SW1 SW2

struct EMVReader {
    let transport: APDUTransport

    struct Response { let data: [UInt8]; let sw1: UInt8; let sw2: UInt8; var ok: Bool { sw1 == 0x90 && sw2 == 0x00 } }

    func send(_ apdu: [UInt8]) async throws -> Response {
        var raw = try await transport(apdu)
        guard raw.count >= 2 else { throw EMVError.transport }
        var r = Response(data: Array(raw.dropLast(2)), sw1: raw[raw.count - 2], sw2: raw[raw.count - 1])
        if r.sw1 == 0x6C {   // wrong Le: resend with the exact length
            var fixed = apdu; fixed[fixed.count - 1] = r.sw2
            raw = try await transport(fixed)
            guard raw.count >= 2 else { throw EMVError.transport }
            r = Response(data: Array(raw.dropLast(2)), sw1: raw[raw.count - 2], sw2: raw[raw.count - 1])
        }
        var data = r.data
        while r.sw1 == 0x61 {   // more data available: GET RESPONSE
            raw = try await transport([0x00, 0xC0, 0x00, 0x00, r.sw2])
            guard raw.count >= 2 else { throw EMVError.transport }
            r = Response(data: Array(raw.dropLast(2)), sw1: raw[raw.count - 2], sw2: raw[raw.count - 1])
            data += r.data
        }
        return Response(data: data, sw1: r.sw1, sw2: r.sw2)
    }

    func read() async throws -> CardScanResult {
        var aids: [[UInt8]] = []
        if let ppse = try? await send(EMV.select(EMV.ppse)), ppse.ok {
            aids = TLV.findAll(0x4F, in: TLV.parse(ppse.data))
        }
        if aids.isEmpty { aids = EMV.knownAIDs }
        for aid in aids {
            guard let sel = try? await send(EMV.select(aid)), sel.ok else { continue }
            let fci = TLV.parse(sel.data)
            var result = CardScanResult()
            if let l = TLV.find(0x50, in: fci) { result.label = String(decoding: l, as: UTF8.self).trimmingCharacters(in: .whitespaces) }
            let gpo = try await send(EMV.gpo(pdol: TLV.find(0x9F38, in: fci)))
            if gpo.ok {
                EMV.extract(from: gpo.data, into: &result)
                for e in EMV.afl(fromGPO: gpo.data) where result.number.isEmpty || result.expiry.isEmpty || result.holder.isEmpty {
                    for rec in e.first...e.last {
                        let r = try await send(EMV.readRecord(sfi: e.sfi, record: rec))
                        if r.ok { EMV.extract(from: r.data, into: &result) }
                    }
                }
            }
            if result.number.isEmpty {   // some cards refuse GPO without a full terminal: brute-force common records
                outer: for sfi in UInt8(1)...4 {
                    for rec in UInt8(1)...4 {
                        let r = try await send(EMV.readRecord(sfi: sfi, record: rec))
                        if r.ok { EMV.extract(from: r.data, into: &result) }
                        if !result.number.isEmpty && !result.expiry.isEmpty { break outer }
                    }
                }
            }
            if !result.number.isEmpty { return result }
        }
        throw EMVError.noCardData
    }
}

// MARK: - NFC (iPhone only)

final class NFCCardReader: NSObject, NFCTagReaderSessionDelegate {
    static var isAvailable: Bool { DeviceCapabilities.canReadNFC }
    private static var current: NFCCardReader?
    private var session: NFCTagReaderSession?
    private var completion: ((Result<CardScanResult, Error>?) -> Void)?

    /// Completion is called on the main queue; `nil` means the user cancelled.
    static func read(_ completion: @escaping (Result<CardScanResult, Error>?) -> Void) {
        let r = NFCCardReader()
        r.completion = completion
        current = r
        r.session = NFCTagReaderSession(pollingOption: [.iso14443], delegate: r, queue: nil)
        r.session?.alertMessage = "Hold your card flat against the top of your iPhone."
        r.session?.begin()
    }

    private func finish(_ result: Result<CardScanResult, Error>?) {
        guard let c = completion else { return }
        completion = nil
        DispatchQueue.main.async { c(result); NFCCardReader.current = nil }
    }

    func tagReaderSessionDidBecomeActive(_ session: NFCTagReaderSession) {}

    func tagReaderSession(_ session: NFCTagReaderSession, didInvalidateWithError error: Error) {
        if let e = error as? NFCReaderError, e.code == .readerSessionInvalidationErrorUserCanceled { finish(nil) }
        else { finish(.failure(error)) }
    }

    func tagReaderSession(_ session: NFCTagReaderSession, didDetect tags: [NFCTag]) {
        guard let tag = tags.first, case let .iso7816(card) = tag else {
            session.invalidate(errorMessage: "This card isn't supported. Try the camera instead."); return
        }
        session.connect(to: tag) { [weak self] error in
            guard let self else { return }
            if error != nil { session.invalidate(errorMessage: "Couldn't connect. Hold the card still and try again."); return }
            Task {
                do {
                    let result = try await EMVReader { apdu in
                        guard let cmd = NFCISO7816APDU(data: Data(apdu)) else { throw EMVError.transport }
                        let (data, sw1, sw2) = try await card.sendCommand(apdu: cmd)
                        return [UInt8](data) + [sw1, sw2]
                    }.read()
                    session.alertMessage = "Card read ✓"
                    self.finish(.success(result))
                    session.invalidate()
                } catch {
                    self.finish(.failure(error))
                    session.invalidate(errorMessage: (error as? LocalizedError)?.errorDescription ?? "Couldn't read this card.")
                }
            }
        }
    }
}

// MARK: - Live camera scanner (VisionKit)

struct LiveCardScanner: UIViewControllerRepresentable {
    enum Mode { case card, barcode }
    let mode: Mode
    let onResult: (CardScanResult) -> Void

    @MainActor static var isAvailable: Bool { DeviceCapabilities.canScanLive }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let types: Set<DataScannerViewController.RecognizedDataType> = mode == .card ? [.text()] : [.barcode()]
        let vc = DataScannerViewController(recognizedDataTypes: types, qualityLevel: .accurate, recognizesMultipleItems: true,
                                           isHighFrameRateTrackingEnabled: false, isPinchToZoomEnabled: true, isGuidanceEnabled: true,
                                           isHighlightingEnabled: true)
        vc.delegate = context.coordinator
        DispatchQueue.main.async { try? vc.startScanning() }
        return vc
    }

    func updateUIViewController(_ vc: DataScannerViewController, context: Context) {}
    static func dismantleUIViewController(_ vc: DataScannerViewController, coordinator: Coordinator) { vc.stopScanning() }
    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let parent: LiveCardScanner
        private var seen: [String] = []
        private var numberFoundAt: Date?
        private var done = false
        init(_ p: LiveCardScanner) { parent = p }

        func dataScanner(_ s: DataScannerViewController, didAdd added: [RecognizedItem], allItems: [RecognizedItem]) { process(allItems) }
        func dataScanner(_ s: DataScannerViewController, didUpdate updated: [RecognizedItem], allItems: [RecognizedItem]) { process(allItems) }
        func dataScanner(_ s: DataScannerViewController, didTapOn item: RecognizedItem) { process([item], force: true) }

        private func process(_ items: [RecognizedItem], force: Bool = false) {
            guard !done else { return }
            switch parent.mode {
            case .barcode:
                for case let .barcode(b) in items {
                    if let p = b.payloadStringValue, !p.isEmpty { finish(CardScanResult(number: p)); return }
                }
            case .card:
                for case let .text(t) in items {
                    for l in t.transcript.components(separatedBy: .newlines) where !seen.contains(l) { seen.append(l) }
                }
                if seen.count > 80 { seen.removeFirst(seen.count - 80) }
                let r = CardTextParser.parse(lines: seen)
                guard !r.number.isEmpty else { return }
                if numberFoundAt == nil { numberFoundAt = Date() }
                // give the camera a moment to also pick up expiry & name
                if force || (!r.expiry.isEmpty && !r.holder.isEmpty) || Date().timeIntervalSince(numberFoundAt!) > 1.5 { finish(r) }
            }
        }

        private func finish(_ r: CardScanResult) {
            done = true
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            DispatchQueue.main.async { self.parent.onResult(r) }
        }
    }
}

struct LiveScanSheet: View {
    let mode: LiveCardScanner.Mode
    let onResult: (CardScanResult) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ZStack(alignment: .bottom) {
                LiveCardScanner(mode: mode) { r in onResult(r); dismiss() }.ignoresSafeArea()
                Text(mode == .card ? "Hold the front of your card inside the frame.\nNumbers are read on this device only."
                                   : "Point the camera at the card's barcode or QR code.")
                    .font(.callout).multilineTextAlignment(.center).padding(14)
                    .appGlass(in: .rect(cornerRadius: 18)).padding(.bottom, 30).padding(.horizontal)
            }
            .navigationTitle(mode == .card ? "Scan Card" : "Scan Barcode").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }
}

// MARK: - Still photo recognition (Vision)

enum PhotoCardReader {
    static func read(_ image: CGImage, mode: LiveCardScanner.Mode) async -> CardScanResult {
        await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                let handler = VNImageRequestHandler(cgImage: image, options: [:])
                if mode == .barcode {
                    let req = VNDetectBarcodesRequest()
                    try? handler.perform([req])
                    if let p = req.results?.compactMap(\.payloadStringValue).first(where: { !$0.isEmpty }) {
                        cont.resume(returning: CardScanResult(number: p)); return
                    }
                }
                let text = VNRecognizeTextRequest()
                text.recognitionLevel = .accurate
                text.usesLanguageCorrection = false
                try? handler.perform([text])
                let lines = (text.results ?? []).compactMap { $0.topCandidates(1).first?.string }
                var r = CardTextParser.parse(lines: lines)
                if mode == .barcode, r.number.isEmpty {   // loyalty card without barcode: take the longest digit run
                    r.number = lines.map { $0.filter { $0.isNumber || $0.isLetter } }.filter { $0.filter(\.isNumber).count >= 6 }
                        .max { $0.count < $1.count } ?? ""
                }
                cont.resume(returning: r)
            }
        }
    }
}

// MARK: - Editor controls

struct ScanControls: View {
    @Binding var item: VaultItem
    @State private var live = false
    @State private var photo: PhotosPickerItem?
    @State private var message: String?
    @State private var busy = false

    private var mode: LiveCardScanner.Mode { item.kind == .bankCard ? .card : .barcode }

    var body: some View {
        Section {
            HStack(spacing: 10) {
                if LiveCardScanner.isAvailable {
                    scanButton(mode == .card ? "Camera" : "Barcode", mode == .card ? "camera.viewfinder" : "barcode.viewfinder") { live = true }
                        .accessibilityIdentifier("scan.camera")
                        .sheet(isPresented: $live) { LiveScanSheet(mode: mode) { apply($0) } }
                }
                PhotosPicker(selection: $photo, matching: .images) {
                    tile("Photo", "photo.on.rectangle")
                }.buttonStyle(.plain).accessibilityIdentifier("scan.photo")
                if item.kind == .bankCard && NFCCardReader.isAvailable {
                    scanButton("Tap card", "wave.3.right") { readNFC() }.accessibilityIdentifier("scan.nfc")
                }
            }
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets())
            if busy { HStack { ProgressView(); Text("Reading…").foregroundStyle(.secondary) } }
            if let message { Label(message, systemImage: "info.circle").font(.footnote).foregroundStyle(.secondary) }
            if let hint = ScanControls.hardwareHint(kind: item.kind) {
                Label(hint, systemImage: "info.circle").font(.footnote).foregroundStyle(.secondary).accessibilityIdentifier("scan.hint")
            }
        } header: {
            Text(item.kind == .bankCard ? "Add faster" : "Scan")
        } footer: {
            Text(item.kind == .bankCard ? "Scanning happens on this device. CVV and PIN are never read — add them yourself if you want them stored."
                                        : "Scan the barcode or take a photo of the card.")
        }
        .onChange(of: photo) { _, new in
            guard let new else { return }
            busy = true; message = nil
            Task {
                defer { busy = false; photo = nil }
                guard let data = try? await new.loadTransferable(type: Data.self), let ui = UIImage(data: data), let cg = ui.cgImage else {
                    message = "Couldn't open that photo."; return
                }
                apply(await PhotoCardReader.read(cg, mode: mode))
            }
        }
    }

    /// Explains a missing scan option, so iPad and Mac users know why there is only "Photo".
    @MainActor static func hardwareHint(kind: ItemKind, isMac: Bool? = nil, canScanLive: Bool? = nil, cameraBlocked: Bool? = nil) -> String? {
        // Defaults are resolved here: default-argument expressions can't read main-actor state.
        let isMac = isMac ?? DeviceCapabilities.isMac
        let canScanLive = canScanLive ?? DeviceCapabilities.canScanLive
        let cameraBlocked = cameraBlocked ?? DeviceCapabilities.cameraBlocked
        if isMac { return "Live camera scanning and contactless reading need an iPhone. Choose a photo of the card instead." }
        if cameraBlocked { return "Camera access is off. Turn it on in Settings › Secure Card Wallet to scan live, or choose a photo." }
        if !canScanLive { return "This device can't scan live. Choose a photo of the card instead." }
        return nil
    }

    private func apply(_ r: CardScanResult) {
        if r.isEmpty { message = "Nothing readable found. Try better light or another angle."; return }
        withAnimation { item.apply(r) }
        var got: [String] = []
        if !r.number.isEmpty { got.append(item.kind == .bankCard ? "number" : "code") }
        if !r.expiry.isEmpty { got.append("expiry") }
        if !r.holder.isEmpty { got.append("name") }
        message = "Filled in " + ListFormatter.localizedString(byJoining: got) + ". Please check before saving."
    }

    private func readNFC() {
        message = nil
        NFCCardReader.read { result in
            switch result {
            case .success(let r)?: apply(r)
            case .failure(let e)?: message = (e as? LocalizedError)?.errorDescription ?? e.localizedDescription
            case nil: break
            }
        }
    }

    private func scanButton(_ title: String, _ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { tile(title, icon) }.buttonStyle(.plain)
    }

    private func tile(_ title: String, _ icon: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: icon).font(.title2)
            Text(title).font(.caption.weight(.semibold))
        }
        .frame(maxWidth: .infinity, minHeight: 72)
        .appGlass(in: .rect(cornerRadius: 18), interactive: true)
    }
}
