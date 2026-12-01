import Foundation

/// A change of the alert status for a location between two checks.
public enum AirAlertEvent: Hashable, Sendable {
    /// An alert started (yellow or red level).
    case started(AirAlertLevel)
    /// The level increased from yellow to red.
    case escalated
    /// All clear. `duration` is the length of the alert.
    case ended(duration: TimeInterval?)
    /// There is no alert in the location, but an alert started in the oblast.
    case potential(AirAlertLevel)
}

public enum AirAlertEvents {
    /// Compares the old and the new status. The first check (`old == nil`) gives no events.
    /// This prevents notifications about a known status after the app starts.
    public static func diff(old: AirAlertStatus?, new: AirAlertStatus, now: Date) -> [AirAlertEvent] {
        guard let old else { return [] }
        switch (old.level, new.level) {
        case (.none, .yellow), (.none, .red):
            return [.started(new.level)]
        case (.yellow, .red):
            return [.escalated]
        case (.yellow, .none), (.red, .none):
            return [.ended(duration: old.startedAt.map { now.timeIntervalSince($0) })]
        case (.none, .none):
            return !old.isPotential && new.isPotential ? [.potential(new.nearbyLevel)] : []
        default:
            // Red → yellow: the alert continues. We do not send a notification.
            return []
        }
    }

    /// Notifications for the events, as the settings tell.
    public static func notifications(
        for events: [AirAlertEvent],
        status: AirAlertStatus,
        locationName: String,
        settings: AlertNotifications,
        now: Date
    ) -> [PlannedNotification] {
        events.compactMap { event in
            switch event {
            case .started(let level):
                guard settings.notifyAlert else { return nil }
                return make("started.\(level.rawValue)",
                            title: level.title,
                            body: alertBody(status, locationName: locationName, level: level))
            case .escalated:
                guard settings.notifyAlert else { return nil }
                return make("escalated",
                            title: tr("Рівень тривоги підвищено до червоного", "Alert level raised to red"),
                            body: alertBody(status, locationName: locationName, level: .red))
            case .ended(let duration):
                guard settings.notifyAllClear else { return nil }
                var body = tr("\(locationName): відбій о \(Kyiv.timeString(now)).", "\(locationName): all clear at \(Kyiv.timeString(now)).")
                if let duration { body += tr(" Тривога тривала \(formatDuration(duration)).", " The alert lasted \(formatDuration(duration)).") }
                return make("ended", title: tr("Відбій повітряної тривоги", "Air raid all clear"), body: body)
            case .potential(let level):
                guard settings.notifyPotential else { return nil }
                let places = status.nearbyFor.prefix(3).joined(separator: ", ")
                return make("potential",
                            title: tr("Можлива тривога", "Possible alert"),
                            body: tr("\(locationName): тривоги немає, але в області оголошено тривогу \(level == .red ? "червоного" : "жовтого") рівня (\(places)).",
                                     "\(locationName): no alert here, but a \(level == .red ? "red" : "yellow") level alert is active in the region (\(places))."))
            }
        }
    }

    private static func alertBody(_ status: AirAlertStatus, locationName: String, level: AirAlertLevel) -> String {
        // Do not write the threat type ("drone", "ballistic"): the alert level already shows it.
        var parts = ["\(locationName)"]
        if let start = status.startedAt { parts.append(tr("з \(Kyiv.timeString(start))", "since \(Kyiv.timeString(start))")) }
        return parts.joined(separator: " · ")
    }

    private static func make(_ kind: String, title: String, body: String) -> PlannedNotification {
        PlannedNotification(
            id: "ow.alert.\(kind).\(UUID().uuidString)",
            kind: .airAlert,
            title: title,
            body: body,
            fireDate: nil,
            threadId: "air-alert"
        )
    }

    /// "1 год 15 хв", "25 хв", "менше хвилини" (Ukrainian) or "1h 15m", "25m", "under a minute" (English).
    public static func formatDuration(_ seconds: TimeInterval) -> String {
        let minutes = Int(seconds / 60)
        guard minutes > 0 else { return tr("менше хвилини", "under a minute") }
        let h = minutes / 60, m = minutes % 60
        let (hu, mu) = L10n.lang == .en ? ("h", "m") : (" год", " хв")
        switch (h, m) {
        case (0, _): return "\(m)\(mu)"
        case (_, 0): return "\(h)\(hu)"
        default: return "\(h)\(hu) \(m)\(mu)"
        }
    }
}
