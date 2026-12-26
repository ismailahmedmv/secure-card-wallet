import XCTest
@testable import SecureCardWallet

/// Same cases as Android's CrashScrubberTest, so both apps scrub crash reports alike.
final class CrashScrubberTests: XCTestCase {
    private func s(_ t: String) -> String { CrashScrubber.scrub(t) }

    func testRemovesCardNumbersInAnyFormat() {
        for n in ["4111111111111111", "4111 1111 1111 1111", "4111-1111-1111-1111", "3782 822463 10005"] {
            XCTAssertEqual(s("Bad card \(n) here"), "Bad card [number] here")
        }
    }
    func testRemovesPinsCvvAndCodes() {
        XCTAssertEqual(s("PIN 482913 wrong, CVV 123"), "PIN [number] wrong, CVV [number]")
    }
    func testRemovesEmailsUrlsAndTokens() {
        XCTAssertEqual(s("user jane.doe@example.com failed"), "user [email] failed")
        XCTAssertEqual(s("GET https://firestore.googleapis.com/v1/projects/x/docs?key=AIzaSyAbc"), "GET [url]")
        XCTAssertEqual(s("token eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0In0.abc bad"), "token [redacted] bad")
        XCTAssertEqual(s("key 3q2+7wABAgMEBQYHCAkKCwwNDg8Q"), "key [redacted]")
    }
    func testKeepsUsefulCrashText() {
        XCTAssertEqual(s("Index 5 out of bounds for length 2"), "Index 5 out of bounds for length 2")
        XCTAssertEqual(s("Fatal error: Unexpectedly found nil while unwrapping an Optional value"), "Fatal error: Unexpectedly found nil while unwrapping an Optional value")
    }
    func testCapsLength() {
        XCTAssertEqual(s(String(repeating: "a ", count: 400)).count, 501)
    }
}
