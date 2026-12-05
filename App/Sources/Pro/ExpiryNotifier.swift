import Foundation
import Observation
import UserNotifications

enum ExpiryReminderPolicy {
    static let daysBefore = 14

    /// 9:00 local time, 14 days before expiry; if that has passed, 1 day before; nil if both passed.
    static func reminderDate(notAfter: Date, now: Date = Date(), calendar: Calendar = .current) -> Date? {
        for days in [daysBefore, 1] {
            guard let day = calendar.date(byAdding: .day, value: -days, to: notAfter),
                  let date = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: day) else { continue }
            if date > now && date < notAfter { return date }
        }
        return nil
    }
}

/// Pro: local notifications before client certificates expire.
@MainActor
@Observable
final class ExpiryNotifier {
    private(set) var isEnabled: Bool
    private static let enabledKey = "expiryRemindersEnabled"
    private static let prefix = "cert-expiry-"
    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        isEnabled = defaults.bool(forKey: Self.enabledKey)
    }

    /// Returns false if the user declined notifications.
    func setEnabled(_ enabled: Bool) async -> Bool {
        if enabled {
            let granted = (try? await UNUserNotificationCenter.current()
                .requestAuthorization(options: [.alert, .sound])) ?? false
            guard granted else {
                isEnabled = false
                defaults.set(false, forKey: Self.enabledKey)
                return false
            }
        }
        isEnabled = enabled
        defaults.set(enabled, forKey: Self.enabledKey)
        return true
    }

    func update(identities: [ClientIdentity], isPro: Bool) async {
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests()
        center.removePendingNotificationRequests(withIdentifiers: pending.map(\.identifier).filter { $0.hasPrefix(Self.prefix) })
        guard isEnabled, isPro else { return }
        let settings = await center.notificationSettings()
        guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else { return }

        for identity in identities {
            guard let date = ExpiryReminderPolicy.reminderDate(notAfter: identity.certificate.notAfter) else { continue }
            let content = UNMutableNotificationContent()
            content.title = String(localized: "Certificate expires soon")
            let expiry = identity.certificate.notAfter.formatted(date: .abbreviated, time: .omitted)
            content.body = String(localized: "“\(identity.displayName)” expires on \(expiry). Request a new certificate in time.")
            content.sound = .default
            let components = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: date)
            let request = UNNotificationRequest(identifier: Self.prefix + identity.id, content: content,
                                                trigger: UNCalendarNotificationTrigger(dateMatching: components, repeats: false))
            try? await center.add(request)
        }
    }
}
