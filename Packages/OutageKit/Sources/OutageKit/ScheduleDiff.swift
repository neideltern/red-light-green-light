import Foundation

/// A status change on the slot interval [start, end).
public struct SlotChange: Hashable, Sendable {
    public let start: Int
    public let end: Int
    public let from: PowerState
    public let to: PowerState

    public var label: String { "\(Kyiv.slotLabel(start))–\(Kyiv.slotLabel(end))" }
}

public struct QueueChange: Hashable, Sendable {
    public let queueId: Int
    public let queueName: String
    public let changes: [SlotChange]
}

/// An event from the comparison of two snapshots.
public enum ScheduleEvent: Hashable, Sendable {
    /// A new day is available (usually the schedule for tomorrow).
    case dayAdded(DaySchedule)
    /// The day schedule changed for the selected queues.
    case changed(DaySchedule, [QueueChange])
    /// The day outages for the selected queues are removed (the schedule is removed or all slots are "power on").
    case cancelled(dayStart: Date)
}

public enum ScheduleDiff {
    /// Compares the snapshots only for `queueIds` and only for the slots that did not pass.
    /// The first start (`old == nil`) gives no events.
    public static func events(old: Snapshot?, new: Snapshot, queueIds: [Int], now: Date) -> [ScheduleEvent] {
        guard let old, !queueIds.isEmpty else { return [] }

        let oldDays = relevantDays(old, now: now)
        let newDays = relevantDays(new, now: now)
        var events: [ScheduleEvent] = []

        for (start, newDay) in newDays.sorted(by: { $0.key < $1.key }) {
            guard let oldDay = oldDays[start] else {
                events.append(.dayAdded(newDay))
                continue
            }
            let changes = queueIds.compactMap { id -> QueueChange? in
                let c = slotChanges(old: oldDay, new: newDay, queue: id, now: now)
                return c.isEmpty ? nil : QueueChange(queueId: id, queueName: new.queueName(id), changes: c)
            }
            guard !changes.isEmpty else { continue }

            let hadOutages = queueIds.contains { hasFutureOutages(oldDay, queue: $0, now: now) }
            let hasOutages = queueIds.contains { hasFutureOutages(newDay, queue: $0, now: now) }
            events.append(hadOutages && !hasOutages ? .cancelled(dayStart: start) : .changed(newDay, changes))
        }

        for (start, oldDay) in oldDays.sorted(by: { $0.key < $1.key }) where newDays[start] == nil {
            if queueIds.contains(where: { hasFutureOutages(oldDay, queue: $0, now: now) }) {
                events.append(.cancelled(dayStart: start))
            }
        }

        return events
    }

    static func relevantDays(_ snapshot: Snapshot, now: Date) -> [Date: DaySchedule] {
        Dictionary(snapshot.days.filter { $0.dayEnd > now }.map { ($0.dayStart, $0) }, uniquingKeysWith: { a, _ in a })
    }

    /// The first slot that did not end.
    static func firstLiveSlot(_ day: DaySchedule, now: Date) -> Int {
        (0..<Kyiv.slotsPerDay).first { day.slotStart($0 + 1) > now } ?? Kyiv.slotsPerDay
    }

    static func hasFutureOutages(_ day: DaySchedule, queue: Int, now: Date) -> Bool {
        let from = firstLiveSlot(day, now: now)
        return (from..<Kyiv.slotsPerDay).contains { day.power(queue: queue, slot: $0) != .on }
    }

    static func slotChanges(old: DaySchedule, new: DaySchedule, queue: Int, now: Date) -> [SlotChange] {
        let from = firstLiveSlot(new, now: now)
        var result: [SlotChange] = []
        var slot = from
        while slot < Kyiv.slotsPerDay {
            let a = old.power(queue: queue, slot: slot)
            let b = new.power(queue: queue, slot: slot)
            guard a != b else { slot += 1; continue }
            var end = slot + 1
            while end < Kyiv.slotsPerDay,
                  old.power(queue: queue, slot: end) == a,
                  new.power(queue: queue, slot: end) == b {
                end += 1
            }
            result.append(SlotChange(start: slot, end: end, from: a, to: b))
            slot = end
        }
        return result
    }
}
