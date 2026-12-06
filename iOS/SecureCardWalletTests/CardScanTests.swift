import XCTest
@testable import SecureCardWallet

final class CardScanTests: XCTestCase {
    func testParsesTypicalCardText() {
        let lines = ["BANK OF MALDIVES", "VISA", "4111 1111 1111 1111", "VALID FROM 01/22", "VALID THRU 08/29", "ISMAIL AHMED", "DEBIT"]
        let r = CardTextParser.parse(lines: lines)
        XCTAssertEqual(r.number, "4111111111111111")
        XCTAssertEqual(r.expiry, "08/29")
        XCTAssertEqual(r.holder, "ISMAIL AHMED")
    }

    func testOCRConfusionsAndSplitLines() {
        let r = CardTextParser.parse(lines: ["5555 5555", "5555 4444", "GOOD THRU O9/2O3O"])
        XCTAssertEqual(r.number, "5555555555554444")
        XCTAssertEqual(r.expiry, "09/30")
        let amex = CardTextParser.parse(lines: ["3782 822463 10005", "12/27", "AMERICAN EXPRESS"])
        XCTAssertEqual(amex.number, "378282246310005")
        XCTAssertEqual(amex.holder, "")
    }

    func testRejectsNonCardNumbers() {
        XCTAssertEqual(CardTextParser.parse(lines: ["Call 1800 123 4567 8901", "13/40"]).number, "")
        XCTAssertEqual(CardTextParser.parse(lines: ["13/40"]).expiry, "")
    }

    func testTLVParsing() {
        let data = EMV.hex("6F1A840E325041592E5359532E4444463031A508BF0C05610300FF00")
        let nodes = TLV.parse(data)
        XCTAssertEqual(nodes.first?.tag, 0x6F)
        XCTAssertEqual(TLV.find(0x84, in: nodes), Array("2PAY.SYS.DDF01".utf8))
        XCTAssertNotNil(TLV.find(0xBF0C, in: nodes))
    }

    func testPDOLAndGPO() {
        let pdol = EMV.hex("9F66049F02069F37045F2A02")
        let d = EMV.pdolData(pdol)
        XCTAssertEqual(d.count, 4 + 6 + 4 + 2)
        XCTAssertEqual(Array(d.prefix(4)), [0x36, 0x20, 0x40, 0x00])
        XCTAssertEqual(Array(d.suffix(2)), [0x08, 0x40])
        let gpo = EMV.gpo(pdol: nil)
        XCTAssertEqual(gpo, [0x80, 0xA8, 0x00, 0x00, 0x02, 0x83, 0x00, 0x00])
    }

    func testAFLFormats() {
        XCTAssertEqual(EMV.afl(fromGPO: EMV.hex("770E82021980940808010100100102 00".replacingOccurrences(of: " ", with: ""))),
                       [.init(sfi: 1, first: 1, last: 1), .init(sfi: 2, first: 1, last: 2)])
        XCTAssertEqual(EMV.afl(fromGPO: EMV.hex("800A1980080101001001020000")).count, 2)
    }

    func testExtractTrack2AndName() {
        var r = CardScanResult()
        EMV.extract(from: EMV.hex("703057114111111111111111D2908201123456789F5F201A41484D45442F49534D41494C2020202020202020202020202020"), into: &r)
        XCTAssertEqual(r.number, "4111111111111111")
        XCTAssertEqual(r.expiry, "08/29")
        XCTAssertEqual(r.holder, "ISMAIL AHMED")
    }

    /// Simulates a Visa card answering PPSE → SELECT → GPO → READ RECORD.
    func testEMVReaderAgainstMockCard() async throws {
        let ppseResp = EMV.hex("6F23840E325041592E5359532E4444463031A511BF0C0E610C4F07A00000000310108701019000")
        let selResp = EMV.hex("6F208407A0000000031010A515500A564953412044454249549F38069F66049F37049000")
        let gpoResp = EMV.hex("770A8202200094040801010090 00".replacingOccurrences(of: " ", with: ""))
        let recResp = EMV.hex("70155A0841111111111111115F24032908315F2002202F9000")
        var log: [String] = []
        let reader = EMVReader { apdu in
            let h = EMV.hexString(apdu); log.append(h)
            if h.hasPrefix("00A404000E") { return ppseResp }
            if h.hasPrefix("00A4040007A0000000031010") { return selResp }
            if h.hasPrefix("80A8") { return gpoResp }
            if h == "00B2010C00" { return recResp }
            return [0x6A, 0x82]
        }
        let r = try await reader.read()
        XCTAssertEqual(r.number, "4111111111111111")
        XCTAssertEqual(r.expiry, "08/29")
        XCTAssertEqual(r.label, "VISA DEBIT")
        XCTAssertEqual(r.holder, "")
        XCTAssertTrue(log.contains("00B2010C00"))
    }

    func testEMVReaderHandles6CAnd61() async throws {
        var calls = 0
        let reader = EMVReader { apdu in
            calls += 1
            let h = EMV.hexString(apdu)
            if h.hasPrefix("00A404000E") { return [0x6A, 0x82] }                          // no PPSE
            if h.hasPrefix("00A4040007A0000000041010") { return [0x61, 0x05] }            // Mastercard, more data
            if h == "00C0000005" { return EMV.hex("6F03500100") + [0x90, 0x00] }
            if h.hasPrefix("00A404") { return [0x6A, 0x82] }
            if h.hasPrefix("80A8") { return [0x69, 0x85] }                               // GPO refused → brute force
            if h == "00B2010C00" { return [0x6C, 0x15] }
            if h == "00B2010C15" { return EMV.hex("70139F6B105555555555554444D30122010000000F") + [0x90, 0x00] }
            return [0x6A, 0x83]
        }
        let r = try await reader.read()
        XCTAssertEqual(r.number, "5555555555554444")
        XCTAssertEqual(r.expiry, "12/30")
        XCTAssertGreaterThan(calls, 3)
    }

    func testApplyDoesNotOverwriteUserText() {
        var item = VaultItem(kind: .bankCard)
        item.holder = "MY NAME"
        item.apply(CardScanResult(number: "4111111111111111", expiry: "01/30", holder: "OTHER"))
        XCTAssertEqual(item.number, "4111 1111 1111 1111")
        XCTAssertEqual(item.holder, "MY NAME")
        XCTAssertEqual(item.title, "Visa")
    }
}
