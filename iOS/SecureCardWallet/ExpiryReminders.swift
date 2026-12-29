import Foundation
import Observation
import UserNotifications

/// Reminding someone, on their device only, that a bank card is about to expire.
@MainActor @Observable final class ExpiryReminders {
    static let shared = ExpiryReminders()
    private(set) var on = UserDefaults.standard.bool(forKey: "expiry.remind")
    /// The question is on the screen. The app asks it once, when the first card with a date is saved. After that it's a setting.
    var offering = false

    static let title = "A card expires soon"
    /// On the lock screen for anyone to see, so it doesn't name the card.
    static let text = "A card in your wallet expires at the end of this month. Open the app to see which one."

    /// The first of the last month each card is valid, so about a month before it stops working. Only months that aren't over.
    nonisolated static func days(_ items: [VaultItem], now: Date = Date(), calendar: Calendar = .current) -> [Date] {
        let this = calendar.dateInterval(of: .month, for: now)?.start ?? now
        return Set(items.filter { $0.kind == .bankCard }.compactMap { CardLogic.lastMonth($0.expiry, calendar: calendar) }.filter { $0 >= this }).sorted()
    }

    func offerAfterSaving(_ item: VaultItem) {
        guard !on, !LaunchArgs.uiTest, !UserDefaults.standard.bool(forKey: "expiry.offered"), !Self.days([item]).isEmpty else { return }
        UserDefaults.standard.set(true, forKey: "expiry.offered")
        Task { try? await Task.sleep(for: .seconds(0.8)); offering = true }   // once the form has closed
    }

    /// Asks iOS for permission when turning on. Returns false when the person or a setting doesn't allow notifications.
    func turn(_ on: Bool, items: [VaultItem]) async -> Bool {
        var allowed = true
        if on { allowed = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false }
        self.on = on && allowed
        UserDefaults.standard.set(self.on, forKey: "expiry.remind")
        schedule(items)
        return allowed
    }

    /// Replaces all earlier reminders. iOS keeps at most 64 of them.
    func schedule(_ items: [VaultItem]) {
        guard !LaunchArgs.uiTest else { return }
        let center = UNUserNotificationCenter.current(), calendar = Calendar(identifier: .gregorian)
        center.removeAllPendingNotificationRequests()
        guard on else { return }
        for day in Self.days(items, calendar: calendar).prefix(60) {
            var at = calendar.dateComponents([.year, .month, .day], from: day); at.hour = 10
            guard let date = calendar.date(from: at), date > Date() else { continue }
            let content = UNMutableNotificationContent()
            content.title = Self.title; content.body = Self.text; content.sound = .default
            center.add(UNNotificationRequest(identifier: "expiry-\(at.year ?? 0)-\(at.month ?? 0)", content: content, trigger: UNCalendarNotificationTrigger(dateMatching: at, repeats: false)))
        }
    }
}
