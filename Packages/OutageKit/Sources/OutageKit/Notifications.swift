import Foundation

/// Notification type. Used in identifiers and for grouping.
public enum NotificationKind: String, Codable, Sendable, CaseIterable {
    case dailySummary
    case scheduleChanged
    case dayAdded
    case upcomingOff
    case upcomingOn
    case cancelled
    case airAlert
    case emergency
}

/// A text that is ready to send. `fireDate == nil` means "send now".
public struct PlannedNotification: Hashable, Sendable {
    public let id: String
    public let kind: NotificationKind
    public let title: String
    public let body: String
    public let fireDate: Date?
    public let threadId: String

    public init(id: String, kind: NotificationKind, title: String, body: String, fireDate: Date?, threadId: String) {
        self.id = id
        self.kind = kind
        self.title = title
        self.body = body
        self.fireDate = fireDate
        self.threadId = threadId
    }

    /// The prefix of scheduled notifications. We schedule them again after each update.
    public static let plannedPrefix = "ow.plan."
}

// MARK: - Texts

public enum NotificationText {
    /// "Черга 3.1: відключення 08:00–10:30, 15:00–17:00; можливе 20:00–21:00"
    public static func summaryLine(day: DaySchedule, queueId: Int, queueName: String) -> String {
        let runs = day.runs(queue: queueId)
        let off = runs.filter { $0.state == .off }.map(\.label)
        let maybe = runs.filter { $0.state == .maybe }.map(\.label)
        guard !off.isEmpty || !maybe.isEmpty else {
            return tr("Черга \(queueName): відключень не заплановано", "Group \(queueName): no outages scheduled")
        }
        var parts: [String] = []
        if !off.isEmpty { parts.append(tr("відключення", "outages") + " \(off.joined(separator: ", "))") }
        if !maybe.isEmpty { parts.append(tr("можливе", "possible") + " \(maybe.joined(separator: ", "))") }
        return tr("Черга", "Group") + " \(queueName): \(parts.joined(separator: "; "))"
    }

    /// "нове відключення 14:00–15:30" ("new outage …") and similar
    public static func describe(_ change: SlotChange) -> String {
        switch (change.from, change.to) {
        case (.on, .off): tr("нове відключення \(change.label)", "new outage \(change.label)")
        case (.on, .maybe): tr("можливе відключення \(change.label)", "possible outage \(change.label)")
        case (_, .on): tr("скасовано \(change.label)", "cancelled \(change.label)")
        case (.maybe, .off): tr("\(change.label) тепер відключення", "\(change.label) is now an outage")
        case (.off, .maybe): tr("\(change.label) тепер можливе", "\(change.label) is now possible")
        default: "\(change.label): \(change.to.title.lowercased())"
        }
    }

    /// A short description of the changes for one queue. More than `limit` changes become "and N more".
    public static func changeLine(_ change: QueueChange, limit: Int = 3) -> String {
        var parts = change.changes.prefix(limit).map(describe)
        if change.changes.count > limit {
            parts.append(tr("і ще \(change.changes.count - limit)", "and \(change.changes.count - limit) more"))
        }
        return tr("Черга", "Group") + " \(change.queueName): \(parts.joined(separator: "; "))"
    }
}

// MARK: - Events → notifications

public enum NotificationComposer {
    /// Compares the snapshots for each queue separately. Gives the "now" notifications
    /// as the settings of this queue tell.
    public static func immediate(
        old: Snapshot?,
        new: Snapshot,
        watches: [QueueWatch],
        now: Date
    ) -> [PlannedNotification] {
        watches.flatMap { watch in
            let events = ScheduleDiff.events(old: old, new: new, queueIds: [watch.queueId], now: now)
            return immediate(for: events, snapshot: new, watch: watch, now: now)
        }
    }

    /// The "now" notifications for the events of one queue.
    public static func immediate(
        for events: [ScheduleEvent],
        snapshot: Snapshot,
        watch: QueueWatch,
        now: Date
    ) -> [PlannedNotification] {
        let n = watch.notifications
        let queue = watch.queueId
        let name = snapshot.queueName(queue)

        return events.compactMap { event in
            switch event {
            case .dayAdded(let day):
                guard n.dayAdded else { return nil }
                let isToday = day.dayStart == Kyiv.startOfDay(now)
                let title = (isToday ? tr("Опубліковано графік на", "Schedule published for") : tr("Додано графік на", "Schedule added for"))
                    + " \(Kyiv.relativeDayTitle(day.dayStart, now: now))"
                let body = NotificationText.summaryLine(day: day, queueId: queue, queueName: name)
                return make(.dayAdded, queue: queue, key: Kyiv.dayKey(day.dayStart), title: title, body: body, now: now)

            case .changed(let day, let changes):
                guard n.scheduleChanged else { return nil }
                let title = tr("Графік змінено", "Schedule changed") + ": \(Kyiv.relativeDayTitle(day.dayStart, now: now))"
                let body = changes.map { NotificationText.changeLine($0) }.joined(separator: "\n")
                return make(.scheduleChanged, queue: queue, key: Kyiv.dayKey(day.dayStart), title: title, body: body, now: now)

            case .cancelled(let dayStart):
                guard n.cancelled else { return nil }
                let title = tr("Відключення скасовано", "Outages cancelled") + ": \(Kyiv.relativeDayTitle(dayStart, now: now))"
                let body = tr("Черга \(name): відключень більше не заплановано.", "Group \(name): no more outages scheduled.")
                return make(.cancelled, queue: queue, key: Kyiv.dayKey(dayStart), title: title, body: body, now: now)
            }
        }
    }

    private static func make(_ kind: NotificationKind, queue: Int, key: String, title: String, body: String, now: Date) -> PlannedNotification {
        PlannedNotification(
            id: "ow.event.\(kind.rawValue).\(queue).\(key).\(Int(now.timeIntervalSince1970))",
            kind: kind,
            title: title,
            body: body,
            fireDate: nil,
            threadId: "queue.\(queue)"
        )
    }
}

// MARK: - Notification schedule

public enum NotificationPlanner {
    /// macOS keeps a maximum of 64 scheduled notifications for each app.
    public static let maxPending = 60

    /// Scheduled notifications: a summary at the start of the day and a warning `leadMinutes` before
    /// the outage / power on. We make them again after each update.
    public static func plan(snapshot: Snapshot, watches: [QueueWatch], now: Date) -> [PlannedNotification] {
        let result = QueueWatch.merge(watches).flatMap { plan(snapshot: snapshot, watch: $0, now: now) }
        return Array(result.sorted { ($0.fireDate ?? now) < ($1.fireDate ?? now) }.prefix(maxPending))
    }

    static func plan(snapshot: Snapshot, watch: QueueWatch, now: Date) -> [PlannedNotification] {
        let n = watch.notifications
        let queue = watch.queueId
        let name = snapshot.queueName(queue)
        var result: [PlannedNotification] = []

        if n.dailySummary {
            for day in snapshot.days {
                let fire = Kyiv.time(hour: n.summaryHour, minute: n.summaryMinute, on: day.dayStart)
                guard fire > now else { continue }
                result.append(PlannedNotification(
                    id: "\(PlannedNotification.plannedPrefix)summary.\(queue).\(Kyiv.dayKey(day.dayStart))",
                    kind: .dailySummary,
                    title: tr("Графік на сьогодні", "Today's schedule") + ", \(Kyiv.dayLabel(day.dayStart))",
                    body: NotificationText.summaryLine(day: day, queueId: queue, queueName: name),
                    fireDate: fire,
                    threadId: "queue.\(queue)"
                ))
            }
        }

        let lead = TimeInterval(n.leadMinutes * 60)
        do {
            let segs = snapshot.segments(queue: queue)
            for i in segs.indices.dropFirst() {
                let prev = segs[i - 1], seg = segs[i]
                // We know the transition only if the days are next to each other.
                guard prev.end == seg.start, prev.state != seg.state else { continue }
                let fire = seg.start.addingTimeInterval(-lead)
                guard fire > now else { continue }
                let next = i + 1 < segs.count && segs[i + 1].start == seg.end ? segs[i + 1] : nil
                let range = "\(Kyiv.timeString(seg.start))–\(Kyiv.timeString(seg.end))"
                let group = tr("Черга", "Group")

                switch seg.state {
                case .off, .maybe:
                    guard n.upcomingOff, !(prev.state == .off && seg.state == .maybe) else { continue }
                    let what = seg.state == .off ? tr("відключення", "outage") : tr("можливе відключення", "possible outage")
                    result.append(PlannedNotification(
                        id: "\(PlannedNotification.plannedPrefix)off.\(queue).\(Int(seg.start.timeIntervalSince1970))",
                        kind: .upcomingOff,
                        title: tr("Через \(n.leadMinutes) хв \(what)", "\(what.prefix(1).uppercased() + what.dropFirst()) in \(n.leadMinutes) min"),
                        body: "\(group) \(name): \(range)",
                        fireDate: fire,
                        threadId: "queue.\(queue)"
                    ))
                case .on:
                    guard n.upcomingOn else { continue }
                    let until = next.map { tr(" до ", " until ") + Kyiv.timeString($0.start) } ?? ""
                    result.append(PlannedNotification(
                        id: "\(PlannedNotification.plannedPrefix)on.\(queue).\(Int(seg.start.timeIntervalSince1970))",
                        kind: .upcomingOn,
                        title: tr("Через \(n.leadMinutes) хв увімкнення", "Power back in \(n.leadMinutes) min"),
                        body: "\(group) \(name): " + tr("світло з ", "power from ") + Kyiv.timeString(seg.start) + until,
                        fireDate: fire,
                        threadId: "queue.\(queue)"
                    ))
                }
            }
        }

        return result
    }
}
