import XCTest

/// Apple's automated accessibility audit (the same checks as Accessibility Inspector)
/// on the main screens. A release check: scripts/check.sh runs it with
/// TEST_RUNNER_SCW_A11Y_AUDIT=1; the normal test run skips it.
final class AccessibilityAuditTests: XCTestCase {
    private let screens: [(String, [String])] = [
        ("welcome", ["-signedOut"]),
        ("cards", ["-skipLock", "-tab", "0"]),
        ("card detail", ["-skipLock", "-tab", "0", "-openFirst"]),
        ("passwords", ["-skipLock", "-tab", "1"]),
        ("settings", ["-skipLock", "-tab", "3"]),
        ("lock", ["-resetPIN"]),
    ]

    func testMainScreensPassAccessibilityAudit() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SCW_A11Y_AUDIT"] == "1", "Release check only (scripts/check.sh)")
        for (name, args) in screens {
            let app = XCUIApplication()
            app.launchArguments = ["-uitest"] + args
            app.launch()
            sleep(3)
            try XCTContext.runActivity(named: "Audit \(name)") { _ in
                try app.performAccessibilityAudit { issue in
                    // Text clipped by the system's largest accessibility sizes in decorative
                    // card art is a known, accepted limit; everything else fails the check.
                    issue.auditType == .textClipped && issue.element?.elementType == .image
                }
            }
            app.terminate()
        }
    }
}
