import Foundation

// MARK: - Outages

/// Day statistics from the GPV schedule (the planned schedule, not the real outages).
public struct OutageDayStats: Hashable, Sendable {
    /// Outages (OFF, SURE_OFF): red slots.
    public let offMinutes: Int
    /// Power on or "power supply possible": green and yellow slots.
    public let onMinutes: Int
    /// The longest continuous outage.
    public let longestOffMinutes: Int

    public init(day: DaySchedule, queue: Int) {
        let powers = day.powers(queue: queue)
        offMinutes = powers.filter { $0 == .off }.count * 30
        onMinutes = powers.filter { $0 != .off }.count * 30
        var longest = 0, run = 0
        for p in powers {
            run = p == .off ? run + 1 : 0
            longest = max(longest, run)
        }
        longestOffMinutes = longest * 30
    }
}

// MARK: - Alerts

/// The period of one alert with one level (an alert can change its level: `alert_level_history`).
public struct AlertSegment: Codable, Hashable, Sendable {
    public let start: Date
    /// `nil`: the alert continues.
    public let end: Date?
    public let level: AirAlertLevel
    /// The API alert identifier (to count the alerts).
    public let alertID: Int

    public init(start: Date, end: Date?, level: AirAlertLevel, alertID: Int) {
        self.start = start
        self.end = end
        self.level = level
        self.alertID = alertID
    }
}

/// The alert history for a location, saved in the App Group (the app writes, the widget reads).
public struct AirAlertHistory: Codable, Hashable, Sendable {
    public var locationUID: Int
    public var fetchedAt: Date
    public var segments: [AlertSegment]

    public init(locationUID: Int, fetchedAt: Date, segments: [AlertSegment]) {
        self.locationUID = locationUID
        self.fetchedAt = fetchedAt
        self.segments = segments
    }

    /// Segments from the API history for the alert area of the location (only `air_raid`).
    public static func segments(from alerts: [AirAlertDTO], locationUID: Int, locations: AlertLocations) -> [AlertSegment] {
        let scope = Set(locations.alertScope(locationUID).map(\.uid))
        return alerts
            .filter { ($0.alertType ?? "air_raid") == "air_raid" && locations.tableUID(for: $0).map(scope.contains) == true }
            .flatMap { a -> [AlertSegment] in
                if let history = a.alertLevelHistory, !history.isEmpty {
                    return history.compactMap { h in
                        guard let start = h.startedAt else { return nil }
                        return AlertSegment(start: start, end: h.finishedAt ?? a.finishedAt,
                                            level: AirAlertLevel(api: h.level), alertID: a.id)
                    }
                }
                guard let start = a.startedAt else { return [] }
                return [AlertSegment(start: start, end: a.finishedAt, level: AirAlertLevel(api: a.alertLevel), alertID: a.id)]
            }
    }
}

/// Alert statistics for a period.
public struct AirAlertStats: Hashable, Sendable {
    /// Time under alert (the union of all alerts in the alert area, without double counting).
    public let totalSeconds: TimeInterval
    public let redSeconds: TimeInterval
    /// Yellow level when there was no red level.
    public let yellowSeconds: TimeInterval
    /// The number of alerts: alerts that overlap in time (oblast + raion at the same time) are one alert.
    /// The color is the highest level that the alert had.
    public let redCount: Int
    public let yellowCount: Int
    /// The longest alert (episode) in the period.
    public let longestSeconds: TimeInterval

    public static func compute(segments: [AlertSegment], from: Date, to: Date) -> AirAlertStats {
        // Cut the segments to the period. Current alerts end at `to`.
        let clipped: [(start: Date, end: Date, level: AirAlertLevel)] = segments.compactMap { s in
            let start = max(s.start, from), end = min(s.end ?? to, to)
            return end > start ? (start, end, s.level) : nil
        }
        let all = union(clipped.map { ($0.start, $0.end) })
        let red = union(clipped.filter { $0.level == .red }.map { ($0.start, $0.end) })
        let total = all.reduce(0) { $0 + $1.1.timeIntervalSince($1.0) }
        let redTotal = red.reduce(0) { $0 + $1.1.timeIntervalSince($1.0) }

        // Episodes are joined intervals. The level of an episode is the highest level of its segments.
        var redCount = 0, yellowCount = 0
        for episode in all {
            let isRed = clipped.contains { $0.level == .red && $0.start < episode.1 && $0.end > episode.0 }
            if isRed { redCount += 1 } else { yellowCount += 1 }
        }
        return AirAlertStats(
            totalSeconds: total,
            redSeconds: redTotal,
            yellowSeconds: total - redTotal,
            redCount: redCount,
            yellowCount: yellowCount,
            longestSeconds: all.map { $0.1.timeIntervalSince($0.0) }.max() ?? 0
        )
    }

    private static func union(_ intervals: [(Date, Date)]) -> [(Date, Date)] {
        var result: [(Date, Date)] = []
        for i in intervals.sorted(by: { $0.0 < $1.0 }) {
            if let last = result.last, i.0 <= last.1 {
                result[result.count - 1].1 = max(last.1, i.1)
            } else {
                result.append(i)
            }
        }
        return result
    }
}

/// "6 год", "1 год 30 хв", "0 хв" (Ukrainian) or "6h", "1h 30m", "0m" (English).
public func formatMinutes(_ minutes: Int) -> String {
    minutes == 0 ? tr("0 хв", "0m") : AirAlertEvents.formatDuration(TimeInterval(minutes * 60))
}
