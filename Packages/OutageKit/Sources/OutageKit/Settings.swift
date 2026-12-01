import Foundation

/// The notifications to send for one queue.
public struct NotificationSettings: Codable, Hashable, Sendable {
    /// The main switch: "Get outage schedule notifications". Off: no notifications, the other values stay.
    public var enabled = true
    public var dailySummary = true
    public var summaryHour = 7
    public var summaryMinute = 0
    public var scheduleChanged = true
    public var dayAdded = true
    public var upcomingOff = true
    public var upcomingOn = true
    public var cancelled = true
    /// The number of minutes before an outage / power on to send a warning.
    public var leadMinutes = 30
    /// Start and end of GAV / SGAV for the address queues.
    public var emergency = true

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = NotificationSettings()
        enabled = (try? c.decode(Bool.self, forKey: .enabled)) ?? d.enabled
        dailySummary = (try? c.decode(Bool.self, forKey: .dailySummary)) ?? d.dailySummary
        summaryHour = (try? c.decode(Int.self, forKey: .summaryHour)) ?? d.summaryHour
        summaryMinute = (try? c.decode(Int.self, forKey: .summaryMinute)) ?? d.summaryMinute
        scheduleChanged = (try? c.decode(Bool.self, forKey: .scheduleChanged)) ?? d.scheduleChanged
        dayAdded = (try? c.decode(Bool.self, forKey: .dayAdded)) ?? d.dayAdded
        upcomingOff = (try? c.decode(Bool.self, forKey: .upcomingOff)) ?? d.upcomingOff
        upcomingOn = (try? c.decode(Bool.self, forKey: .upcomingOn)) ?? d.upcomingOn
        cancelled = (try? c.decode(Bool.self, forKey: .cancelled)) ?? d.cancelled
        leadMinutes = (try? c.decode(Int.self, forKey: .leadMinutes)) ?? d.leadMinutes
        emergency = (try? c.decode(Bool.self, forKey: .emergency)) ?? d.emergency
    }

    /// Send nothing.
    public var isSilent: Bool {
        !enabled || !(dailySummary || scheduleChanged || dayAdded || upcomingOff || upcomingOn || cancelled || emergency)
    }

    /// The settings that apply: if the main switch is off, all notification types are off.
    public var effective: NotificationSettings {
        guard !enabled else { return self }
        var n = self
        n.dailySummary = false
        n.scheduleChanged = false
        n.dayAdded = false
        n.upcomingOff = false
        n.upcomingOn = false
        n.cancelled = false
        n.emergency = false
        n.enabled = true
        return n
    }
}

/// A queue subscription and its notifications. You set it in the app window.
public struct QueueWatch: Codable, Hashable, Sendable, Identifiable {
    public var queueId: Int
    public var notifications: NotificationSettings
    /// The GAV and SGAV queues of the address (they belong to the address, not to the GPV queue).
    public var gavQueueId: Int?
    public var sgavQueueId: Int?

    public var id: Int { queueId }

    public init(queueId: Int, notifications: NotificationSettings = NotificationSettings(),
                gavQueueId: Int? = nil, sgavQueueId: Int? = nil) {
        self.queueId = queueId
        self.notifications = notifications
        self.gavQueueId = gavQueueId
        self.sgavQueueId = sgavQueueId
    }

    public var emergencyQueueIds: [Int] { [gavQueueId, sgavQueueId].compactMap { $0 } }

    /// Subscriptions to the same queue join into one. This prevents duplicate notifications:
    /// a notification type is on if it is on in one or more subscriptions;
    /// the summary comes at the earliest time, the warning with the largest lead time.
    public static func merge(_ watches: [QueueWatch]) -> [QueueWatch] {
        var byQueue: [Int: QueueWatch] = [:]
        var order: [Int] = []
        for w in watches {
            guard var merged = byQueue[w.queueId] else {
                byQueue[w.queueId] = w
                order.append(w.queueId)
                continue
            }
            let a = merged.notifications.effective, b = w.notifications.effective
            var n = NotificationSettings()
            n.dailySummary = a.dailySummary || b.dailySummary
            let summaries = [a, b].filter(\.dailySummary)
            let earliest = summaries.min { ($0.summaryHour, $0.summaryMinute) < ($1.summaryHour, $1.summaryMinute) } ?? a
            n.summaryHour = earliest.summaryHour
            n.summaryMinute = earliest.summaryMinute
            n.scheduleChanged = a.scheduleChanged || b.scheduleChanged
            n.dayAdded = a.dayAdded || b.dayAdded
            n.upcomingOff = a.upcomingOff || b.upcomingOff
            n.upcomingOn = a.upcomingOn || b.upcomingOn
            n.cancelled = a.cancelled || b.cancelled
            n.leadMinutes = max(a.leadMinutes, b.leadMinutes)
            n.emergency = a.emergency || b.emergency
            merged.notifications = n
            merged.gavQueueId = merged.gavQueueId ?? w.gavQueueId
            merged.sgavQueueId = merged.sgavQueueId ?? w.sgavQueueId
            byQueue[w.queueId] = merged
        }
        return order.compactMap { byQueue[$0] }
    }
}
