import Foundation

// MARK: - Widget texts (design "Medium · states")

/// Compact time format for the widget in Kyiv time, as in Calendar: 12-hour or 24-hour format.
public enum WidgetText {
    /// 12 h: slot 0…48 → ("7", "PM"), ("9:30", "PM"); 48 = 12 AM of the next day.
    /// 24 h: ("19:00", ""), ("21:30", ""); 48 = "24:00".
    static func clock(_ slot: Int, h24: Bool = L10n.uses24h) -> (time: String, ampm: String) {
        if h24 { return (String(format: "%02d:%02d", slot / 2, (slot % 2) * 30), "") }
        let s = slot % 48
        let h = s / 2, half = s % 2 == 1
        let h12 = h % 12 == 0 ? 12 : h % 12
        return (half ? "\(h12):30" : "\(h12)", h < 12 ? "AM" : "PM")
    }

    /// "7–11 PM", "11 PM–12 AM", "9:30–10 PM"; in the 24-hour format "19:00–23:00".
    public static func range(_ start: Int, _ end: Int, h24: Bool = L10n.uses24h) -> String {
        let a = clock(start, h24: h24), b = clock(end, h24: h24)
        if h24 { return "\(a.time)–\(b.time)" }
        return a.ampm == b.ampm ? "\(a.time)–\(b.time) \(b.ampm)" : "\(a.time) \(a.ampm)–\(b.time) \(b.ampm)"
    }

    /// "Until 7 PM", "До 19:00".
    public static func until(_ slot: Int, h24: Bool = L10n.uses24h) -> String {
        let c = clock(slot, h24: h24)
        return tr("До", "Until") + " " + (h24 ? c.time : "\(c.time) \(c.ampm)")
    }

    /// "4h", "2h 30m", "30m" / "4 год", "2 год 30 хв".
    public static func duration(slots: Int) -> String {
        let minutes = slots * 30
        let h = minutes / 60, m = minutes % 60
        let (hu, mu) = L10n.lang == .en ? ("h", "m") : (" год", " хв")
        switch (h, m) {
        case (0, _): return "\(m)\(mu)"
        case (_, 0): return "\(h)\(hu)"
        default: return "\(h)\(hu) \(m)\(mu)"
        }
    }

    /// Day scale labels: "12AM 6AM 12PM 6PM 12AM" or "00:00 06:00 12:00 18:00 24:00".
    public static func hourMarks(h24: Bool = L10n.uses24h) -> [String] {
        h24 ? ["00:00", "06:00", "12:00", "18:00", "24:00"] : ["12AM", "6AM", "12PM", "6PM", "12AM"]
    }
}

// MARK: - UP NEXT

/// An outage or possible outage interval in one day (slots 0…48).
public struct UpNextEvent: Hashable, Sendable {
    public let start: Int
    public let end: Int
    public let state: PowerState

    public var title: String {
        (state == .off ? tr("Відключення", "Power Outage") : tr("Можливе", "Possible Outage")) + " · " + WidgetText.duration(slots: end - start)
    }

    public var time: String { WidgetText.range(start, end) }
}

/// The content of the UP NEXT column (seven cases from the design).
public enum UpNext: Hashable, Sendable {
    /// Case 1: no more outages today. `tomorrowPublished`: the schedule for tomorrow (without outages) is available.
    case nothingLeft(tomorrowPublished: Bool)
    /// Cases 2, 3, 4, 6, 7: the next outages today (maximum two). `more`: the number of other outages today.
    /// `tomorrow`: the number of outages tomorrow, if the schedule is published.
    case today([UpNextEvent], more: Int, tomorrow: Int?)
    /// Case 5: nothing more today, the schedule for tomorrow is available.
    case tomorrow([UpNextEvent], more: Int)

    /// One-line events, when a summary line is necessary below them.
    public var compact: Bool {
        switch self {
        case .nothingLeft: false
        case .today(_, let more, let tomorrow): more > 0 || tomorrow != nil
        case .tomorrow(_, let more): more > 0
        }
    }

    /// The summary line text: "1 more event", "3 tomorrow", "2 more · 3 tomorrow" / "ще 1", "завтра 3", "ще 2 · завтра 3".
    public var summary: String? {
        func more(_ n: Int) -> String { tr("ще \(n)", "\(n) more event\(n == 1 ? "" : "s")") }
        func tomorrow(_ n: Int) -> String { tr("завтра \(n)", "\(n) tomorrow") }
        switch self {
        case .nothingLeft: return nil
        case .today(_, let m, let t):
            switch (m, t) {
            case (0, nil): return nil
            case (0, let t?): return tomorrow(t)
            case (let m, nil): return more(m)
            case (let m, let t?): return tr("ще \(m)", "\(m) more") + " · " + tomorrow(t)
            }
        case .tomorrow(_, let m): return m > 0 ? more(m) : nil
        }
    }

    public var events: [UpNextEvent] {
        switch self {
        case .nothingLeft: []
        case .today(let e, _, _), .tomorrow(let e, _): e
        }
    }

    /// The next events today (after the current interval) and the schedule for tomorrow.
    public static func build(snapshot: Snapshot, queue: Int, now: Date) -> UpNext? {
        guard let today = snapshot.day(containing: now) else { return nil }
        let slot = Kyiv.slot(at: now).slot
        let runs = today.runs(queue: queue)
        guard let current = runs.firstIndex(where: { slot >= $0.start && slot < $0.end }) else { return nil }
        let next = runs[(current + 1)...].filter { $0.state != .on }.map { UpNextEvent(start: $0.start, end: $0.end, state: $0.state) }

        let tomorrowDay = snapshot.day(start: Kyiv.addDays(1, to: today.dayStart))
        let tomorrowEvents = tomorrowDay?.runs(queue: queue).filter { $0.state != .on }
            .map { UpNextEvent(start: $0.start, end: $0.end, state: $0.state) }

        if next.isEmpty {
            if let tom = tomorrowEvents, !tom.isEmpty {
                return .tomorrow(Array(tom.prefix(2)), more: max(0, tom.count - 2))
            }
            return .nothingLeft(tomorrowPublished: tomorrowDay != nil)
        }
        return .today(Array(next.prefix(2)), more: max(0, next.count - 2), tomorrow: tomorrowEvents?.count)
    }

    /// The status color for the summary line: the first hidden event today. If there is none, the first event tomorrow.
    public static func summaryState(snapshot: Snapshot, queue: Int, now: Date, upNext: UpNext) -> PowerState? {
        guard let today = snapshot.day(containing: now) else { return nil }
        let slot = Kyiv.slot(at: now).slot
        let runs = today.runs(queue: queue)
        guard let current = runs.firstIndex(where: { slot >= $0.start && slot < $0.end }) else { return nil }
        let next = runs[(current + 1)...].filter { $0.state != .on }
        let tomorrow = snapshot.day(start: Kyiv.addDays(1, to: today.dayStart))?.runs(queue: queue).filter { $0.state != .on } ?? []
        switch upNext {
        case .today(_, let more, _) where more > 0: return next.dropFirst(2).first?.state
        case .today: return tomorrow.first?.state
        case .tomorrow: return tomorrow.dropFirst(2).first?.state
        case .nothingLeft: return nil
        }
    }
}
