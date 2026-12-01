import Foundation

/// Air raid alert notifications for a location.
public struct AlertNotifications: Codable, Hashable, Sendable {
    /// The main switch: "Get air raid alert notifications". Off: no notifications, the other values stay.
    public var enabled = true
    /// Alert start and level increase (yellow → red).
    public var notifyAlert = true
    public var notifyAllClear = true
    /// An alert in the oblast when there is no alert in the location.
    public var notifyPotential = true

    public init(notifyAlert: Bool = true, notifyAllClear: Bool = true, notifyPotential: Bool = true) {
        self.notifyAlert = notifyAlert
        self.notifyAllClear = notifyAllClear
        self.notifyPotential = notifyPotential
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = (try? c.decode(Bool.self, forKey: .enabled)) ?? true
        notifyAlert = (try? c.decode(Bool.self, forKey: .notifyAlert)) ?? true
        notifyAllClear = (try? c.decode(Bool.self, forKey: .notifyAllClear)) ?? true
        notifyPotential = (try? c.decode(Bool.self, forKey: .notifyPotential)) ?? true
    }

    public var isSilent: Bool { !enabled || !(notifyAlert || notifyAllClear || notifyPotential) }

    /// The settings that apply: if the main switch is off, all notification types are off.
    public var effective: AlertNotifications {
        enabled ? self : AlertNotifications(notifyAlert: false, notifyAllClear: false, notifyPotential: false)
    }

    /// On if it is on in one or more locations.
    func union(_ other: AlertNotifications) -> AlertNotifications {
        let a = effective, b = other.effective
        return AlertNotifications(notifyAlert: a.notifyAlert || b.notifyAlert,
                                  notifyAllClear: a.notifyAllClear || b.notifyAllClear,
                                  notifyPotential: a.notifyPotential || b.notifyPotential)
    }
}

/// The color of a location in the app (the 12 colors of Reminders).
public enum PlaceColor: String, Codable, CaseIterable, Sendable {
    case red, orange, yellow, green, cyan, blue, indigo, pink, purple, brown, gray, rose
}

/// A user location: the city for alerts, the outage queues of the address and the notification settings.
/// You make it in the app window. The widget only selects the location to show.
public struct Place: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    /// The name that the user sees ("Home", "Office"). The default is the city name.
    public var name: String
    /// The SF Symbol of the location in the app.
    public var symbol: String
    public var color: PlaceColor
    /// The hromada / city from the alerts.in.ua table.
    public var alertUID: Int?
    /// Update the city from the Mac geolocation (after start and after wake).
    public var useCurrentLocation: Bool
    /// The GPV queue (outage group).
    public var queueId: Int?
    /// The GAV and SGAV queues of the address.
    public var gavQueueId: Int?
    public var sgavQueueId: Int?
    public var outageNotifications: NotificationSettings
    public var alertNotifications: AlertNotifications

    public static let defaultSymbol = "house.fill"

    public init(id: UUID = UUID(), name: String = "", symbol: String = Place.defaultSymbol, color: PlaceColor = .blue, alertUID: Int? = nil, useCurrentLocation: Bool = false,
                queueId: Int? = nil, gavQueueId: Int? = nil, sgavQueueId: Int? = nil,
                outageNotifications: NotificationSettings = NotificationSettings(),
                alertNotifications: AlertNotifications = AlertNotifications()) {
        self.id = id
        self.name = name
        self.symbol = symbol
        self.color = color
        self.alertUID = alertUID
        self.useCurrentLocation = useCurrentLocation
        self.queueId = queueId
        self.gavQueueId = gavQueueId
        self.sgavQueueId = sgavQueueId
        self.outageNotifications = outageNotifications
        self.alertNotifications = alertNotifications
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = (try? c.decode(String.self, forKey: .name)) ?? ""
        // Locations from version 0.1.0 have no symbol and color.
        symbol = (try? c.decode(String.self, forKey: .symbol)) ?? Place.defaultSymbol
        color = (try? c.decode(PlaceColor.self, forKey: .color)) ?? .blue
        alertUID = try? c.decode(Int.self, forKey: .alertUID)
        useCurrentLocation = (try? c.decode(Bool.self, forKey: .useCurrentLocation)) ?? false
        queueId = try? c.decode(Int.self, forKey: .queueId)
        gavQueueId = try? c.decode(Int.self, forKey: .gavQueueId)
        sgavQueueId = try? c.decode(Int.self, forKey: .sgavQueueId)
        outageNotifications = (try? c.decode(NotificationSettings.self, forKey: .outageNotifications)) ?? NotificationSettings()
        alertNotifications = (try? c.decode(AlertNotifications.self, forKey: .alertNotifications)) ?? AlertNotifications()
    }

    /// off.energy.mk.ua (Mykolaivoblenergo) has schedules only for the Mykolaiv oblast.
    public static let outageOblastUID = 17

    /// Are outage schedules available for the location: the city is in the Mykolaiv oblast or there is no city.
    public func supportsOutages(_ locations: AlertLocations) -> Bool {
        guard let alertUID else { return true }
        return locations.oblast(of: alertUID)?.uid == Self.outageOblastUID
    }

    /// The queue subscription for outage notifications (only if a group is selected).
    public var queueWatch: QueueWatch? {
        queueId.map { QueueWatch(queueId: $0, notifications: outageNotifications.effective, gavQueueId: gavQueueId, sgavQueueId: sgavQueueId) }
    }

    public var emergencyQueueIds: [Int] { [gavQueueId, sgavQueueId].compactMap { $0 } }
}

/// A city that the app checks for alerts: more than one location in one city gives one check and one notification.
public struct AlertTarget: Hashable, Sendable {
    public let uid: Int
    /// The name of the first location with this city.
    public let name: String
    public let notifications: AlertNotifications

    public static func from(_ places: [Place]) -> [AlertTarget] {
        var order: [Int] = []
        var byUID: [Int: AlertTarget] = [:]
        for p in places {
            guard let uid = p.alertUID else { continue }
            if let t = byUID[uid] {
                byUID[uid] = AlertTarget(uid: uid, name: t.name, notifications: t.notifications.union(p.alertNotifications))
            } else {
                order.append(uid)
                byUID[uid] = AlertTarget(uid: uid, name: p.name, notifications: p.alertNotifications.effective)
            }
        }
        return order.compactMap { byUID[$0] }
    }
}

public enum PlaceMigration {
    /// Moves the old settings (queue subscriptions + one alert city) into locations:
    /// each subscription becomes a location. The alert city goes into the first location or into a new location.
    public static func migrate(subscriptions: [QueueWatch], alerts: AirAlertSettings?, locations: AlertLocations,
                               queueName: (Int) -> String) -> [Place] {
        var places = subscriptions.map { w in
            Place(name: tr("Група \(queueName(w.queueId))", "Group \(queueName(w.queueId))"), queueId: w.queueId,
                  gavQueueId: w.gavQueueId, sgavQueueId: w.sgavQueueId, outageNotifications: w.notifications)
        }
        guard let alerts, let uid = alerts.locationUID else { return places }
        let note = AlertNotifications(notifyAlert: alerts.notifyAlert, notifyAllClear: alerts.notifyAllClear,
                                      notifyPotential: alerts.notifyPotential)
        let cityName = locations[uid]?.displayShortName ?? tr("Місто", "City")
        if !places.isEmpty, locations.oblast(of: uid)?.uid == Place.outageOblastUID {
            places[0].alertUID = uid
            places[0].useCurrentLocation = alerts.useCurrentLocation
            places[0].alertNotifications = note
            places[0].name = cityName
        } else {
            places.append(Place(name: cityName, alertUID: uid, useCurrentLocation: alerts.useCurrentLocation,
                                alertNotifications: note))
        }
        return places
    }
}
