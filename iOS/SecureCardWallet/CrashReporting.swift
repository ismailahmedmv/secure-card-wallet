import Foundation
import Sentry

/// Crash and error reporting (Sentry).
///
/// What a report holds: the crash type, the stack trace (file, function and line),
/// app version, iOS version and device model. Nothing else.
/// What a report never holds: vault contents, card numbers, passwords, notes, PINs,
/// recovery codes, email addresses, account ids, keys or tokens, screenshots,
/// the view hierarchy, network URLs, or the user's IP address.
///
/// It is off in Debug builds, UI tests, when no DSN is set, and when the user turns
/// off "Send crash reports" in Settings.
enum CrashReporting {
    /// UserDefaults key for the Settings switch. Missing means on.
    static let enabledKey = "crashReports"

    static var userEnabled: Bool {
        get { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }
        set {
            UserDefaults.standard.set(newValue, forKey: enabledKey)
            if newValue { start() } else { SentrySDK.close() }
        }
    }

    /// The project's DSN, set in Info.plist (SentryDSN). A DSN only lets the app
    /// send reports, not read them, so it is safe to ship in the app and commit.
    static var dsn: String? {
        let s = (Bundle.main.object(forInfoDictionaryKey: "SentryDSN") as? String)?.trimmingCharacters(in: .whitespaces) ?? ""
        return s.hasPrefix("https://") ? s : nil
    }

    static func start() {
        #if DEBUG
        return
        #else
        guard userEnabled, !LaunchArgs.uiTest, !SentrySDK.isEnabled, let dsn else { return }
        SentrySDK.start { o in
            o.dsn = dsn
            o.environment = isTestFlight ? "testflight" : "production"
            // Privacy: no personal data, no pictures of the screen, no UI or network trails.
            o.sendDefaultPii = false
            o.attachScreenshot = false
            o.attachViewHierarchy = false
            o.enableAutoBreadcrumbTracking = false
            o.enableNetworkBreadcrumbs = false
            o.enableCaptureFailedRequests = false
            o.enableNetworkTracking = false
            o.enableUserInteractionTracing = false
            o.enableAutoPerformanceTracing = false
            o.enableFileIOTracing = false
            o.enableCoreDataTracing = false
            // What we do want: crashes, app hangs, and out-of-memory / watchdog kills.
            o.enableAppHangTracking = true
            o.enableWatchdogTerminationTracking = true
            o.enableAutoSessionTracking = true   // crash-free rate per release; anonymous
            o.swiftAsyncStacktraces = true
            o.beforeBreadcrumb = { _ in nil }   // keep no trail at all
            o.beforeSend = { scrub($0) }
        }
        #endif
    }

    private static var isTestFlight: Bool {
        Bundle.main.appStoreReceiptURL?.lastPathComponent == "sandboxReceipt"
    }

    /// Last line of defence before anything leaves the device.
    static func scrub(_ e: Event) -> Event? {
        e.user = nil
        e.request = nil
        e.serverName = nil
        e.extra = nil
        e.breadcrumbs = nil
        if let m = e.message { e.message = SentryMessage(formatted: CrashScrubber.scrub(m.formatted)) }
        e.exceptions?.forEach { ex in ex.value = ex.value.map(CrashScrubber.scrub) }
        e.context?.removeValue(forKey: "culture")
        return e
    }
}

/// Removes anything that could be secret or personal from free text in a report
/// (exception messages). Pure, so it is unit tested.
enum CrashScrubber {
    private static let rules: [(NSRegularExpression, String)] = [
        // email addresses
        (#"[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}"#, "[email]"),
        // URLs (may carry tokens, ids or file names)
        (#"[a-z][a-z0-9+.-]*://\S+"#, "[url]"),
        // long base64 / hex / JWT-like strings: keys, tokens, ciphertext, ids
        (#"[A-Za-z0-9_\-+/=.]{24,}"#, "[redacted]"),
        // any run of 3+ digits, also with spaces or dashes: card numbers, CVV, PINs, dates
        (#"\d(?:[ -]?\d){2,}"#, "[number]"),
    ].compactMap { p, sub in (try? NSRegularExpression(pattern: p, options: [.caseInsensitive])).map { ($0, sub) } }

    static func scrub(_ text: String) -> String {
        var s = text
        for (re, sub) in rules {
            s = re.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: sub)
        }
        return s.count > 500 ? String(s.prefix(500)) + "…" : s
    }
}
