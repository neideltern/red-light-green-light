import Foundation

// MARK: - Locations

/// The level of an administrative unit in alerts.in.ua.
public enum AlertLocationType: String, Codable, Sendable {
    case oblast, raion, hromada, city
}

/// A location from the alerts.in.ua UID table (bundled: `Resources/alert-locations.json`).
/// Hierarchy: hromada → raion → oblast. Cities with special status (Kyiv, Sevastopol) have no parent.
public struct AlertLocation: Codable, Hashable, Sendable, Identifiable {
    public let uid: Int
    public let name: String
    public let type: AlertLocationType
    public let parent: Int?
    /// The note from the table (for example, "alerts in the city are declared separately from the oblast or raion").
    public let note: String?

    public var id: Int { uid }

    /// Alerts for this city are declared separately from the oblast and raion (the table marks Kharkiv and Zaporizhzhia).
    public var declaredSeparately: Bool { note?.contains("окремо") == true }

    /// "м. Миколаїв" instead of "м. Миколаїв та Миколаївська територіальна громада".
    public var shortName: String {
        if name.hasPrefix("м. "), let range = name.range(of: " та ") {
            return String(name[..<range.lowerBound])
        }
        return name
    }
}

/// The location directory with hierarchy.
public struct AlertLocations: Sendable {
    public let all: [AlertLocation]
    private let byUID: [Int: AlertLocation]

    public init(_ locations: [AlertLocation]) {
        all = locations
        byUID = Dictionary(locations.map { ($0.uid, $0) }, uniquingKeysWith: { a, _ in a })
    }

    /// The bundled directory.
    public static let bundled: AlertLocations = {
        guard let url = Bundle.module.url(forResource: "alert-locations", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let list = try? JSONDecoder().decode([AlertLocation].self, from: data)
        else { return AlertLocations([]) }
        return AlertLocations(list)
    }()

    public subscript(uid: Int) -> AlertLocation? { byUID[uid] }

    /// The areas whose alerts apply to this location: the location, its raion and its oblast.
    /// For cities with separate alerts (Kharkiv, Zaporizhzhia): only the city.
    public func alertScope(_ uid: Int) -> [AlertLocation] {
        guard let location = byUID[uid] else { return [] }
        return location.declaredSeparately ? [location] : chain(uid)
    }

    /// The location and all its parents: [hromada, raion, oblast].
    public func chain(_ uid: Int) -> [AlertLocation] {
        var result: [AlertLocation] = []
        var current = byUID[uid]
        while let location = current, !result.contains(where: { $0.uid == location.uid }) {
            result.append(location)
            current = location.parent.flatMap { byUID[$0] }
        }
        return result
    }

    /// The UID in our table for an alert from the API.
    ///
    /// The real API (checked on 29.11.2026 with the Mykolaiv oblast history) declares separate
    /// alerts for cities with `location_type: "city"` and UIDs that are not in the documentation table:
    /// "м. Миколаїв" = 5926, "м. Очаків" = 5931, thus 5000 + the UID of the hromada "м. X та … громада".
    /// Thus: a city with UID 5000+N → hromada N, if N is a city hromada. If not, the city hromada
    /// with the same name in the same oblast.
    public func tableUID(for alert: AirAlertDTO) -> Int? {
        guard let uid = alert.uid else { return nil }
        if self[uid] != nil, alert.locationType != "city" || self[uid]?.type == .city { return uid }
        guard alert.locationType == "city" else { return self[uid] != nil ? uid : nil }
        if uid > 5_000, let h = self[uid - 5_000], h.type == .hromada, h.name.hasPrefix("м. ") {
            return h.uid
        }
        if let title = alert.locationTitle {
            let n = Self.normalize(title)
            let oblast = alert.locationOblastUID.flatMap { Int($0) }
            if let h = all.first(where: { $0.type == .hromada && Self.normalize($0.shortName) == n
                && (oblast == nil || self.oblast(of: $0.uid)?.uid == oblast) }) {
                return h.uid
            }
        }
        return self[uid] != nil ? uid : nil
    }

    /// Oblasts and cities with special status (Kyiv, Sevastopol) in alphabetical order.
    public var oblasts: [AlertLocation] {
        all.filter { $0.type == .oblast || $0.type == .city }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// The hromadas of an oblast in alphabetical order of the city / hromada name ("м. Баштанка", "Березнегуватська ТГ", …).
    public func hromadas(inOblast oblastUID: Int) -> [AlertLocation] {
        all.filter { $0.type == .hromada && chain($0.uid).last?.uid == oblastUID }
            .sorted { $0.shortName.replacingOccurrences(of: "м. ", with: "")
                .localizedStandardCompare($1.shortName.replacingOccurrences(of: "м. ", with: "")) == .orderedAscending }
    }

    /// The oblast (or the city with special status) that contains the location.
    public func oblast(of uid: Int) -> AlertLocation? { chain(uid).last }

    /// The oblast where we look for a "possible" alert. Kyiv is a separate administrative unit,
    /// but the Kyiv oblast is around it. Thus, for Kyiv this is the Kyiv oblast (14).
    public func region(of uid: Int) -> Int? {
        guard let top = oblast(of: uid) else { return nil }
        if top.uid == 31 { return 14 }
        return top.type == .oblast ? top.uid : nil
    }

    /// "Миколаївський район, Миколаївська область".
    public func context(of uid: Int) -> String {
        chain(uid).dropFirst().map(\.name).joined(separator: ", ")
    }

    /// Search for the city selection: first the city hromadas ("м. …"), then the others.
    public func search(_ query: String, limit: Int = 50) -> [AlertLocation] {
        let q = Self.normalize(query)
        guard !q.isEmpty else { return [] }
        let matches = all.filter { Self.normalize($0.name).contains(q) }
        return Array(matches.sorted { rank($0, q) < rank($1, q) }.prefix(limit))
    }

    private func rank(_ l: AlertLocation, _ q: String) -> Int {
        let n = Self.normalize(l.shortName)
        var r = 0
        if !(l.name.hasPrefix("м. ") || l.type == .city) { r += 2 }
        if !(n == q || n == "м. \(q)") { r += 1 }
        return r
    }

    /// The most accurate location for a geocoding result (names in Ukrainian).
    /// - oblast: `administrativeArea` ("Миколаївська область")
    /// - city hromada: `locality` ("Миколаїв") → "м. Миколаїв та …"
    /// - raion: `subAdministrativeArea` ("Миколаївський район")
    public func match(oblast: String?, locality: String?, raion: String?) -> AlertLocation? {
        let n = Self.normalize
        // Kyiv and Sevastopol: the geocoder gives them as a city without an oblast.
        if let locality, let city = all.first(where: { $0.type == .city && n($0.shortName) == n("м. \(locality)") }) {
            return city
        }
        guard let oblastName = oblast,
              let oblastLoc = all.first(where: { $0.type == .oblast && n($0.name) == n(oblastName) })
        else { return nil }
        let inOblast = { (l: AlertLocation) in self.chain(l.uid).last?.uid == oblastLoc.uid }

        if let locality {
            let prefix = n("м. \(locality) та ")
            if let city = all.first(where: { $0.type == .hromada && n($0.name).hasPrefix(prefix) && inOblast($0) }) {
                return city
            }
        }
        if let raion, let r = all.first(where: { $0.type == .raion && n($0.name) == n(raion) && inOblast($0) }) {
            return r
        }
        return oblastLoc
    }

    static func normalize(_ s: String) -> String {
        s.lowercased()
            .replacingOccurrences(of: "’", with: "'")
            .replacingOccurrences(of: "ʼ", with: "'")
            .trimmingCharacters(in: .whitespaces)
    }
}

// MARK: - API models

public struct AirAlertThreat: Codable, Hashable, Sendable {
    public let threatType: String
    public let level: String?
    public let startedAt: Date?
    public let sourceMessage: String?

    public init(threatType: String, level: String?, startedAt: Date?, sourceMessage: String? = nil) {
        self.threatType = threatType
        self.level = level
        self.startedAt = startedAt
        self.sourceMessage = sourceMessage
    }

    enum CodingKeys: String, CodingKey {
        case level
        case threatType = "threat_type"
        case startedAt = "started_at"
        case sourceMessage = "source_message"
    }

    /// The name of the threat type in the current language.
    public var title: String {
        switch threatType {
        case "tactic_aircraft_activity": tr("Активність тактичної авіації", "Tactical aviation activity")
        case "strategic_aircraft_activity": tr("Активність стратегічної авіації", "Strategic aviation activity")
        case "mig31k_departure": tr("Зліт МіГ-31К", "MiG-31K takeoff")
        case "ballistic_missiles": tr("Балістичні ракети", "Ballistic missiles")
        case "cruise_missiles": tr("Крилаті ракети", "Cruise missiles")
        case "unspecified_missiles": tr("Ракети", "Missiles")
        case "drones": tr("Дрони", "Drones")
        case "guided_aerial_bombs": tr("КАБи", "Guided bombs")
        case "air_defense": tr("Робота ППО", "Air defense active")
        default: tr("Загроза", "Threat")
        }
    }
}

/// An alert from `/v1/alerts/active.json`.
public struct AirAlertDTO: Codable, Hashable, Sendable {
    public let id: Int
    public let locationTitle: String?
    public let locationType: String?
    public let locationUID: String?
    public let locationOblastUID: String?
    public let startedAt: Date?
    public let finishedAt: Date?
    public let alertType: String?
    public let alertLevel: String?
    public let threats: [AirAlertThreat]?
    /// Only in the history: the level periods (yellow / red) in the alert.
    public let alertLevelHistory: [LevelPeriod]?

    public struct LevelPeriod: Codable, Hashable, Sendable {
        public let level: String?
        public let startedAt: Date?
        public let finishedAt: Date?
        enum CodingKeys: String, CodingKey {
            case level
            case startedAt = "started_at"
            case finishedAt = "finished_at"
        }
    }

    enum CodingKeys: String, CodingKey {
        case id, threats
        case locationTitle = "location_title"
        case locationType = "location_type"
        case locationUID = "location_uid"
        case locationOblastUID = "location_oblast_uid"
        case startedAt = "started_at"
        case finishedAt = "finished_at"
        case alertType = "alert_type"
        case alertLevel = "alert_level"
        case alertLevelHistory = "alert_level_history"
    }

    public var uid: Int? { locationUID.flatMap { Int($0) } }

    /// The real API gives some identifiers as numbers, but the documentation shows strings
    /// (`location_oblast_uid`: `"16"` in the example, `16` in reality). We accept the two formats.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        locationTitle = try c.decodeIfPresent(String.self, forKey: .locationTitle)
        locationType = try c.decodeIfPresent(String.self, forKey: .locationType)
        locationUID = c.decodeFlexibleString(forKey: .locationUID)
        locationOblastUID = c.decodeFlexibleString(forKey: .locationOblastUID)
        startedAt = try c.decodeIfPresent(Date.self, forKey: .startedAt)
        finishedAt = try c.decodeIfPresent(Date.self, forKey: .finishedAt)
        alertType = try c.decodeIfPresent(String.self, forKey: .alertType)
        alertLevel = try c.decodeIfPresent(String.self, forKey: .alertLevel)
        threats = try? c.decodeIfPresent([AirAlertThreat].self, forKey: .threats)
        alertLevelHistory = try? c.decodeIfPresent([LevelPeriod].self, forKey: .alertLevelHistory)
    }

    public init(id: Int, locationTitle: String?, locationType: String? = nil, locationUID: String?,
                locationOblastUID: String? = nil, startedAt: Date?, finishedAt: Date? = nil,
                alertType: String? = "air_raid", alertLevel: String?, threats: [AirAlertThreat]? = nil) {
        self.id = id
        self.locationTitle = locationTitle
        self.locationType = locationType
        self.locationUID = locationUID
        self.locationOblastUID = locationOblastUID
        self.startedAt = startedAt
        self.finishedAt = finishedAt
        self.alertType = alertType
        self.alertLevel = alertLevel
        self.threats = threats
        self.alertLevelHistory = nil
    }
}

struct ActiveAlertsResponse: Decodable {
    let alerts: [AirAlertDTO]
}

// MARK: - Status for the selected location

public enum AirAlertLevel: String, Codable, Hashable, Sendable, Comparable {
    case none, yellow, red

    init(api: String?) {
        // Red only if the API gives "red". No level or an unknown value gives yellow.
        self = api == "red" ? .red : .yellow
    }

    private var rank: Int { self == .none ? 0 : self == .yellow ? 1 : 2 }
    public static func < (a: Self, b: Self) -> Bool { a.rank < b.rank }

    public var title: String {
        switch self {
        case .none: tr("Тривоги немає", "No alert")
        case .yellow: tr("Повітряна тривога · жовтий рівень", "Air raid alert · yellow level")
        case .red: tr("Повітряна тривога · червоний рівень", "Air raid alert · red level")
        }
    }

    /// The meaning of the level (Cabinet of Ministers resolution No. 1092 of 04.09.2026).
    public var meaning: String? {
        switch self {
        case .none: nil
        case .yellow: tr("дронова загроза", "drone threat")
        case .red: tr("ракетна, ракетно-дронова або масована дронова загроза", "missile, missile-and-drone or massive drone threat")
        }
    }
}

/// The air raid alert status for the selected location.
public struct AirAlertStatus: Codable, Hashable, Sendable {
    public var level: AirAlertLevel
    /// The start of the earliest active alert in the chain.
    public var startedAt: Date?
    /// The areas with the declared alert (hromada / raion / oblast).
    public var declaredFor: [String]
    public var threats: [AirAlertThreat]
    /// "Possible" alert: there is no alert in the location, but there is an alert in a different part of its oblast
    /// (raion, hromada or city with separate alerts). The alert can come to the location.
    public var nearbyLevel: AirAlertLevel
    /// The areas in the oblast with the declared alert.
    public var nearbyFor: [String]

    public init(level: AirAlertLevel, startedAt: Date?, declaredFor: [String], threats: [AirAlertThreat],
                nearbyLevel: AirAlertLevel = .none, nearbyFor: [String] = []) {
        self.level = level
        self.startedAt = startedAt
        self.declaredFor = declaredFor
        self.threats = threats
        self.nearbyLevel = nearbyLevel
        self.nearbyFor = nearbyFor
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        level = try c.decode(AirAlertLevel.self, forKey: .level)
        startedAt = try c.decodeIfPresent(Date.self, forKey: .startedAt)
        declaredFor = try c.decodeIfPresent([String].self, forKey: .declaredFor) ?? []
        threats = try c.decodeIfPresent([AirAlertThreat].self, forKey: .threats) ?? []
        nearbyLevel = try c.decodeIfPresent(AirAlertLevel.self, forKey: .nearbyLevel) ?? .none
        nearbyFor = try c.decodeIfPresent([String].self, forKey: .nearbyFor) ?? []
    }

    public static let clear = AirAlertStatus(level: .none, startedAt: nil, declaredFor: [], threats: [])

    public var isPotential: Bool { level == .none && nearbyLevel != .none }

    /// An alert applies to the location if it is declared for the location, its raion or its oblast
    /// (alerts are declared for an oblast, raion or hromada). Exception: cities with separate alerts.
    /// Alerts in other parts of the same oblast give a "possible" alert.
    /// The area name of an alert in the current language. If the area is not in the table: the API title.
    static func title(_ alert: AirAlertDTO, _ locations: AlertLocations) -> String? {
        locations.tableUID(for: alert).flatMap { locations[$0]?.displayShortName } ?? alert.locationTitle
    }

    public static func compute(alerts: [AirAlertDTO], locationUID: Int, locations: AlertLocations) -> AirAlertStatus {
        let scope = Set(locations.alertScope(locationUID).map(\.uid))
        let active = alerts.filter { $0.finishedAt == nil && ($0.alertType ?? "air_raid") == "air_raid" }
        let relevant = active.filter { a in locations.tableUID(for: a).map(scope.contains) == true }

        var status = AirAlertStatus.clear
        if !relevant.isEmpty {
            status = AirAlertStatus(
                level: relevant.map { AirAlertLevel(api: $0.alertLevel) }.max() ?? .yellow,
                startedAt: relevant.compactMap(\.startedAt).min(),
                declaredFor: relevant.compactMap { Self.title($0, locations) },
                threats: relevant.flatMap { $0.threats ?? [] }
            )
        }

        if let region = locations.region(of: locationUID) {
            let nearby = active.filter { a in
                guard let uid = locations.tableUID(for: a) ?? a.uid, !scope.contains(uid) else { return false }
                let oblast = locations.oblast(of: uid)?.uid ?? a.locationOblastUID.flatMap { Int($0) }
                return oblast == region
            }
            status.nearbyLevel = nearby.map { AirAlertLevel(api: $0.alertLevel) }.max() ?? .none
            status.nearbyFor = nearby.compactMap { Self.title($0, locations) }
        }
        return status
    }
}

/// The data that we save in the App Group for the widget.
public struct AirAlertSnapshot: Codable, Hashable, Sendable {
    public var locationUID: Int
    public var locationName: String
    public var status: AirAlertStatus
    public var fetchedAt: Date
    /// The last all clear for the location (the time when the app found that the alert ended).
    public var lastEndedAt: Date?
    /// The start of the alert that ended with the all clear at `lastEndedAt`.
    public var lastStartedAt: Date?

    public init(locationUID: Int, locationName: String, status: AirAlertStatus, fetchedAt: Date,
                lastEndedAt: Date? = nil, lastStartedAt: Date? = nil) {
        self.locationUID = locationUID
        self.locationName = locationName
        self.status = status
        self.fetchedAt = fetchedAt
        self.lastEndedAt = lastEndedAt
        self.lastStartedAt = lastStartedAt
    }

    /// The length of the last alert that ended.
    public var lastDuration: TimeInterval? {
        guard let start = lastStartedAt, let end = lastEndedAt else { return nil }
        return end.timeIntervalSince(start)
    }
}

/// Alert settings (without the token: the token is only in the app Keychain).
public struct AirAlertSettings: Codable, Hashable, Sendable {
    public var locationUID: Int?
    /// Find the location from geolocation.
    public var useCurrentLocation = false
    /// Notification about the alert start and a level increase (yellow → red).
    public var notifyAlert = true
    public var notifyAllClear = true
    /// Notification about an alert in the oblast when there is no alert in the location.
    public var notifyPotential = true

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        locationUID = try? c.decode(Int.self, forKey: .locationUID)
        useCurrentLocation = (try? c.decode(Bool.self, forKey: .useCurrentLocation)) ?? false
        notifyAlert = (try? c.decode(Bool.self, forKey: .notifyAlert)) ?? true
        notifyAllClear = (try? c.decode(Bool.self, forKey: .notifyAllClear)) ?? true
        notifyPotential = (try? c.decode(Bool.self, forKey: .notifyPotential)) ?? true
    }
}

// MARK: - Client

public enum AirAlertsAPIError: Error, LocalizedError, Sendable {
    case unauthorized
    case forbidden
    case rateLimited
    case http(Int)
    case notJSON
    case decoding(String)

    public var errorDescription: String? {
        switch self {
        case .unauthorized: tr("Токен відсутній, неправильний або відкликаний (401)", "Token missing, invalid or revoked (401)")
        case .forbidden: tr("Доступ заборонено: IP заблоковано або API недоступне в країні (403)", "Access denied: IP blocked or API unavailable in this country (403)")
        case .rateLimited: tr("Перевищено ліміт запитів (429)", "Rate limit exceeded (429)")
        case .http(let code): tr("Сервер відповів кодом \(code)", "Server responded with code \(code)")
        case .notJSON: tr("Сервер повернув не JSON", "Server returned non-JSON")
        case .decoding(let m): tr("Не вдалося розібрати відповідь: \(m)", "Could not parse the response: \(m)")
        }
    }
}

/// The alerts.in.ua client. It uses `If-Modified-Since`, as the documentation recommends.
public struct AirAlertsAPI: Sendable {
    public enum Result: Sendable {
        case notModified
        case alerts([AirAlertDTO], lastModified: String?)
    }

    public static let baseURL = URL(string: "https://api.alerts.in.ua/")!

    private let token: String
    private let session: URLSession

    public init(token: String, session: URLSession = .shared) {
        self.token = token
        self.session = session
    }

    public func activeAlerts(ifModifiedSince: String? = nil) async throws -> Result {
        try await request("v1/alerts/active.json", ifModifiedSince: ifModifiedSince)
    }

    /// The alert history of a region for one month. Documentation: a separate limit of 2 requests per minute,
    /// not for real time. The documentation gives only one period: `month_ago`.
    public func history(regionUID: Int, ifModifiedSince: String? = nil) async throws -> Result {
        try await request("v1/regions/\(regionUID)/alerts/month_ago.json", ifModifiedSince: ifModifiedSince)
    }

    private func request(_ path: String, ifModifiedSince: String?) async throws -> Result {
        var request = URLRequest(url: Self.baseURL.appending(path: path))
        request.timeoutInterval = 15
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("OutageWidgets/0.1 (macOS)", forHTTPHeaderField: "User-Agent")
        if let ifModifiedSince { request.setValue(ifModifiedSince, forHTTPHeaderField: "If-Modified-Since") }

        let (data, response) = try await session.data(for: request)
        let http = response as? HTTPURLResponse
        switch http?.statusCode ?? 200 {
        case 304: return .notModified
        case 200..<300: break
        case 401: throw AirAlertsAPIError.unauthorized
        case 403: throw AirAlertsAPIError.forbidden
        case 429: throw AirAlertsAPIError.rateLimited
        case let code: throw AirAlertsAPIError.http(code)
        }
        guard http?.value(forHTTPHeaderField: "Content-Type")?.contains("json") ?? true else {
            throw AirAlertsAPIError.notJSON
        }
        do {
            let decoded = try APIDate.decoder.decode(ActiveAlertsResponse.self, from: data)
            return .alerts(decoded.alerts, lastModified: http?.value(forHTTPHeaderField: "Last-Modified"))
        } catch {
            throw AirAlertsAPIError.decoding(String(describing: error))
        }
    }
}
