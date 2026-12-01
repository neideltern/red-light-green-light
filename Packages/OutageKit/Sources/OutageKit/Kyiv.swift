import Foundation

/// Kyiv time and calendar. Schedules use Europe/Kyiv, independently of the Mac time zone.
public enum Kyiv {
    public static let timeZone: TimeZone =
        TimeZone(identifier: "Europe/Kyiv") ?? TimeZone(identifier: "Europe/Kiev") ?? .current

    public static let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = timeZone
        c.locale = Locale(identifier: "uk_UA")
        return c
    }()

    /// The number of 30-minute slots in one day.
    public static let slotsPerDay = 48

    public static func startOfDay(_ date: Date) -> Date {
        calendar.startOfDay(for: date)
    }

    public static func addDays(_ days: Int, to date: Date) -> Date {
        calendar.date(byAdding: .day, value: days, to: date) ?? date.addingTimeInterval(Double(days) * 86_400)
    }

    /// The start of slot `slot` of day `day`. `slot == 48` is the start of the next day.
    public static func slotStart(day: Date, slot: Int) -> Date {
        if slot >= slotsPerDay { return addDays(1, to: day) }
        return calendar.date(bySettingHour: slot / 2, minute: (slot % 2) * 30, second: 0, of: day)
            ?? day.addingTimeInterval(Double(slot) * 1_800)
    }

    /// The day and the slot number that contain `date`.
    public static func slot(at date: Date) -> (day: Date, slot: Int) {
        let comps = calendar.dateComponents([.hour, .minute], from: date)
        let slot = (comps.hour ?? 0) * 2 + (comps.minute ?? 0) / 30
        return (startOfDay(date), min(max(slot, 0), slotsPerDay - 1))
    }

    /// The date at `hour:minute` of day `day`.
    public static func time(hour: Int, minute: Int, on day: Date) -> Date {
        calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day)
            ?? day.addingTimeInterval(Double(hour * 3_600 + minute * 60))
    }

    /// "08:30" for a slot; slot 48 gives "24:00". In the 12-hour format: "8:30 AM", slot 48 gives "12 AM".
    public static func slotLabel(_ slot: Int, h24: Bool = L10n.uses24h) -> String {
        if h24 { return String(format: "%02d:%02d", slot / 2, (slot % 2) * 30) }
        let c = WidgetText.clock(slot, h24: false)
        return "\(c.time) \(c.ampm)"
    }

    /// "20:30" or "8:30 PM", as the time format setting tells.
    public static func timeString(_ date: Date, h24: Bool = L10n.uses24h) -> String {
        let c = calendar.dateComponents([.hour, .minute], from: date)
        let h = c.hour ?? 0, m = c.minute ?? 0
        if h24 { return String(format: "%02d:%02d", h, m) }
        return String(format: "%d:%02d %@", h % 12 == 0 ? 12 : h % 12, m, h < 12 ? "AM" : "PM")
    }

    /// "29.11"
    public static func dayLabel(_ day: Date) -> String {
        let c = calendar.dateComponents([.day, .month], from: day)
        return String(format: "%02d.%02d", c.day ?? 0, c.month ?? 0)
    }

    /// "20261129" for identifiers.
    public static func dayKey(_ day: Date) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: day)
        return String(format: "%04d%02d%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// "сьогодні, 29.11" / "завтра, 30.11" / "29.11" ("today", "tomorrow" in English)
    public static func relativeDayTitle(_ day: Date, now: Date) -> String {
        let today = startOfDay(now)
        let label = dayLabel(day)
        if day == today { return tr("сьогодні, \(label)", "today, \(label)") }
        if day == addDays(1, to: today) { return tr("завтра, \(label)", "tomorrow, \(label)") }
        return label
    }
}
