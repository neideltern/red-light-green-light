import Foundation
import OutageKit
import UserNotifications

/// A wrapper for UNUserNotificationCenter: immediate events and scheduled notifications.
struct NotificationService: Sendable {
    private var center: UNUserNotificationCenter { .current() }

    func requestAuthorization() async {
        do {
            _ = try await center.requestAuthorization(options: [.alert, .sound, .badge])
        } catch {
            log.error("Notification authorization failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    func deliver(_ items: [PlannedNotification]) async {
        for item in items {
            await add(item)
        }
    }

    /// Removes all scheduled notifications of the app and adds new ones.
    func replacePlanned(with items: [PlannedNotification]) async {
        let pending = await center.pendingNotificationRequests()
        let ours = pending.map(\.identifier).filter { $0.hasPrefix(PlannedNotification.plannedPrefix) }
        center.removePendingNotificationRequests(withIdentifiers: ours)
        for item in items {
            await add(item)
        }
    }

    private func add(_ item: PlannedNotification) async {
        let content = UNMutableNotificationContent()
        content.title = item.title
        content.body = item.body
        content.threadIdentifier = item.threadId
        content.sound = .default

        var trigger: UNNotificationTrigger?
        if let date = item.fireDate {
            // A calendar trigger works better than an interval trigger after the Mac sleeps.
            let comps = Kyiv.calendar.dateComponents([.timeZone, .year, .month, .day, .hour, .minute], from: date)
            trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
        }

        do {
            try await center.add(UNNotificationRequest(identifier: item.id, content: content, trigger: trigger))
        } catch {
            log.error("Failed to add notification \(item.id, privacy: .public): \(error.localizedDescription, privacy: .public)")
        }
    }
}
