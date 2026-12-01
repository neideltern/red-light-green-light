import Foundation

/// Schedule cell type, as in the API.
public enum SlotStatus: String, Codable, Hashable, Sendable {
    case enable = "ENABLE"            // power on
    case off = "OFF"                  // scheduled outage
    case sureOff = "SURE_OFF"         // current outage
    case probablyOff = "PROBABLY_OFF" // possible outage

    /// We read unknown values as "possible outage". This makes sure that we do not miss an outage.
    public init(apiValue: String) {
        self = SlotStatus(rawValue: apiValue) ?? .probablyOff
    }

    public var power: PowerState {
        switch self {
        case .enable: .on
        case .off, .sureOff: .off
        case .probablyOff: .maybe
        }
    }
}

/// A simplified status for the widget and the notifications.
public enum PowerState: String, Codable, Hashable, Sendable {
    case on, off, maybe

    public var title: String {
        switch self {
        case .on: tr("Є світло", "Power on")
        case .off: tr("Відключення", "Outage")
        case .maybe: tr("Можливе відключення", "Possible outage")
        }
    }
}

/// A sequence of slots with the same status in one day. `end` is not included.
public struct SlotRun: Hashable, Sendable {
    public let start: Int
    public let end: Int
    public let state: PowerState

    public var label: String { "\(Kyiv.slotLabel(start))–\(Kyiv.slotLabel(end))" }
}

/// A time interval with the same status. It can go past midnight.
public struct PowerSegment: Hashable, Sendable {
    public let start: Date
    public let end: Date
    public let state: PowerState

    public func contains(_ date: Date) -> Bool { start <= date && date < end }
}

/// The normalized GPV schedule for one day (Kyiv).
public struct DaySchedule: Codable, Hashable, Sendable {
    public let dayStart: Date
    /// queueId → 48 statuses. Queues without outages are not included.
    public var cells: [Int: [SlotStatus]]

    public init(dayStart: Date, cells: [Int: [SlotStatus]]) {
        self.dayStart = dayStart
        self.cells = cells
    }

    public var dayEnd: Date { Kyiv.slotStart(day: dayStart, slot: Kyiv.slotsPerDay) }

    public func status(queue: Int, slot: Int) -> SlotStatus {
        cells[queue]?[slot] ?? .enable
    }

    public func power(queue: Int, slot: Int) -> PowerState {
        status(queue: queue, slot: slot).power
    }

    public func powers(queue: Int) -> [PowerState] {
        (0..<Kyiv.slotsPerDay).map { power(queue: queue, slot: $0) }
    }

    public func hasOutages(queue: Int) -> Bool {
        powers(queue: queue).contains { $0 != .on }
    }

    /// Intervals with the same status.
    public func runs(queue: Int) -> [SlotRun] {
        let p = powers(queue: queue)
        var result: [SlotRun] = []
        var start = 0
        for i in 1...p.count where i == p.count || p[i] != p[start] {
            result.append(SlotRun(start: start, end: i, state: p[start]))
            start = i
        }
        return result
    }

    public func slotStart(_ slot: Int) -> Date { Kyiv.slotStart(day: dayStart, slot: slot) }
}

/// The status that we keep between updates and show in the widget.
public struct Snapshot: Codable, Sendable, Equatable {
    public var fetchedAt: Date
    public var queues: [OutageQueue]
    public var days: [DaySchedule]

    public init(fetchedAt: Date, queues: [OutageQueue], days: [DaySchedule]) {
        self.fetchedAt = fetchedAt
        self.queues = queues
        self.days = days.sorted { $0.dayStart < $1.dayStart }
    }

    public func queue(id: Int) -> OutageQueue? { queues.first { $0.id == id } }

    public func queueName(_ id: Int) -> String { queue(id: id)?.name ?? "#\(id)" }

    public var gpvQueues: [OutageQueue] {
        queues.filter { $0.kind == .gpv && !$0.deleted }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    public func day(start: Date) -> DaySchedule? { days.first { $0.dayStart == start } }

    public func day(containing date: Date) -> DaySchedule? { day(start: Kyiv.startOfDay(date)) }

    /// Continuous status intervals for all known days. Adjacent days join if the status is the same.
    public func segments(queue: Int) -> [PowerSegment] {
        var result: [PowerSegment] = []
        for day in days {
            for run in day.runs(queue: queue) {
                let seg = PowerSegment(start: day.slotStart(run.start), end: day.slotStart(run.end), state: run.state)
                if let last = result.last, last.end == seg.start, last.state == seg.state {
                    result[result.count - 1] = PowerSegment(start: last.start, end: seg.end, state: last.state)
                } else {
                    result.append(seg)
                }
            }
        }
        return result
    }

    /// The current interval and the next one (if it is known and starts immediately after).
    public func currentAndNext(queue: Int, at date: Date) -> (current: PowerSegment, next: PowerSegment?)? {
        let segs = segments(queue: queue)
        guard let i = segs.firstIndex(where: { $0.contains(date) }) else { return nil }
        let next = i + 1 < segs.count && segs[i + 1].start == segs[i].end ? segs[i + 1] : nil
        return (segs[i], next)
    }
}

/// Changes the API response into `DaySchedule`.
public enum ScheduleNormalizer {
    public static func normalize(_ days: [ScheduleDayDTO], timeSlots: [TimeSlotDTO]) -> [DaySchedule] {
        var slotIndex: [Int: Int] = [:]
        for slot in timeSlots {
            if let i = slot.slotIndex { slotIndex[slot.id] = i }
        }

        var byDay: [Date: [Int: [SlotStatus]]] = [:]
        for dto in days {
            // `from` is Kyiv midnight in UTC (for example, 22:00Z). One minute of margin for inaccuracies.
            let key = Kyiv.startOfDay(dto.from.addingTimeInterval(60))
            var cells = byDay[key] ?? [:]
            for cell in dto.series ?? [] {
                let index = slotIndex[cell.timeSeriesId]
                    ?? ((1...Kyiv.slotsPerDay).contains(cell.timeSeriesId) ? cell.timeSeriesId - 1 : nil)
                guard let index else { continue }
                var row = cells[cell.outageQueueId] ?? Array(repeating: .enable, count: Kyiv.slotsPerDay)
                // As on the site: SURE_OFF has priority. If not, use the last value.
                if row[index] != .sureOff {
                    row[index] = SlotStatus(apiValue: cell.type)
                }
                cells[cell.outageQueueId] = row
            }
            byDay[key] = cells
        }

        return byDay.map { DaySchedule(dayStart: $0.key, cells: $0.value) }
            .sorted { $0.dayStart < $1.dayStart }
    }
}
