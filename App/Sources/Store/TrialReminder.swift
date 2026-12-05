import Foundation
import UserNotifications

/// Local notification one day before the Pro trial ends.
@MainActor
final class TrialReminder {
    private static let identifier = "pro-trial-ending"
    private let center = UNUserNotificationCenter.current()

    /// Asks for permission. Only called right after the user started the trial.
    func requestPermission() async {
        _ = try? await center.requestAuthorization(options: [.alert, .sound])
    }

    /// Schedules, replaces or removes the reminder to match the current state.
    func update(trialStartedAt: Date?, isTrialActive: Bool, now: Date = Date()) async {
        guard isTrialActive,
              let start = trialStartedAt,
              let fireDate = FreeTierPolicy.reminderDate(startedAt: start, now: now) else {
            cancel()
            return
        }
        let settings = await center.notificationSettings()
        guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else {
            return
        }
        let content = UNMutableNotificationContent()
        content.title = String(localized: "Your Pro trial ends tomorrow")
        content.body = String(localized: "Buy Pro once to keep using all your certificates. Otherwise only one client certificate and one CA stay active.")
        content.sound = .default
        let components = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: fireDate)
        let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
        // Same identifier: re-adding replaces the pending request.
        try? await center.add(UNNotificationRequest(identifier: Self.identifier, content: content, trigger: trigger))
    }

    func cancel() {
        center.removePendingNotificationRequests(withIdentifiers: [Self.identifier])
    }
}
