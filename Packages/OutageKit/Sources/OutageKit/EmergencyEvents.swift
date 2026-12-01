import Foundation

/// Start / end of GAV and SGAV for the address queues from the subscriptions.
/// Emergency schedules have no timetable: the API gives only the `enabled` flag of queue type 1 (GAV) and 2 (SGAV).
public enum EmergencyEvents {
    public enum Change: Hashable, Sendable {
        case started(OutageQueue)
        case ended(OutageQueue)
    }

    /// Changes of the `enabled` flag for the subscribed emergency queues. Without an old status, there are no events.
    public static func diff(old: [OutageQueue]?, new: [OutageQueue], watches: [QueueWatch]) -> [Change] {
        guard let old else { return [] }
        let wanted = Set(watches.filter(\.notifications.emergency).flatMap(\.emergencyQueueIds))
        let before = Dictionary(old.map { ($0.id, $0.enabled) }, uniquingKeysWith: { a, _ in a })
        return new.filter { wanted.contains($0.id) && $0.kind != .gpv }.compactMap { q in
            guard let was = before[q.id], was != q.enabled else { return nil }
            return q.enabled ? .started(q) : .ended(q)
        }
    }

    /// Notification texts: one for each change, with the name of the GPV group that the emergency queue belongs to.
    public static func notifications(for changes: [Change], watches: [QueueWatch], gpvNames: (Int) -> String, now: Date) -> [PlannedNotification] {
        changes.map { change in
            let q: OutageQueue
            let started: Bool
            switch change {
            case .started(let x): q = x; started = true
            case .ended(let x): q = x; started = false
            }
            // More than one location can have the same queue: show each group one time.
            var groups: [String] = []
            for w in watches where w.emergencyQueueIds.contains(q.id) {
                let name = gpvNames(w.queueId)
                if !groups.contains(name) { groups.append(name) }
            }
            let groupText = groups.isEmpty ? "" : tr(" (черга \(groups.joined(separator: ", ")))", " (group \(groups.joined(separator: ", ")))")
            let name = q.displayName   // "ГАВ 3", "СГАВ 1"
            let time = Kyiv.timeString(now)
            let title = started ? tr("Застосовано \(name)", "\(name) applied") : tr("\(name) скасовано", "\(name) lifted")
            let body = started
                ? tr("Аварійне відключення\(groupText). Без розкладу: діє до команди «Укренерго». З \(time).",
                     "Emergency outage\(groupText). No schedule: lasts until Ukrenergo lifts it. Since \(time).")
                : tr("Аварійне відключення\(groupText) завершено о \(time). Далі діє графік ГПВ.",
                     "Emergency outage\(groupText) ended at \(time). The regular schedule applies again.")
            return PlannedNotification(
                id: "ow.emergency.\(q.id).\(started ? "on" : "off").\(Int(now.timeIntervalSince1970))",
                kind: .emergency, title: title, body: body, fireDate: nil, threadId: "emergency")
        }
    }
}
