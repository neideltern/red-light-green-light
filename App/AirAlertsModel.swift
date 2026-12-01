import AppKit
import Foundation
import OutageKit
import WidgetKit

/// Air raid alerts: the token and the alerts.in.ua polling for the cities of the user locations.
/// One `active.json` request gives the alerts for all of Ukraine. Thus, the number of cities has no effect on the limit.
@MainActor
final class AirAlertsModel: ObservableObject {
    static let widgetKind = "AirAlertWidget"
    /// Send a maximum of one request to alerts.in.ua each minute (all request types: timer, manual,
    /// after wake, token check). The API limit is 8–10 requests per minute from one IP.
    static let pollInterval: TimeInterval = 60

    @Published private(set) var tokenHint: String?
    /// The cities of the locations (no duplicates) and the notifications for each city.
    @Published private(set) var targets: [AlertTarget] = []
    /// The status for each city in `targets`.
    @Published private(set) var snapshots: [Int: AirAlertSnapshot] = [:]
    @Published private(set) var lastError: String?
    @Published private(set) var isBusy = false
    /// The time when the next request is permitted.
    @Published private(set) var nextRequestAt: Date?
    /// Test scenario (Debug): a simulated API response replaces the real one. Polling stops.
    @Published private(set) var simulation: String?

    let locations = AlertLocations.bundled
    private let store: SharedStore
    private let notifications = NotificationService()
    private var token: String?
    private var timer: Timer?
    private var lastModified: String?
    private var lastAlerts: [AirAlertDTO]?
    private var backoffUntil: Date?
    private var lastRequestAt: Date?
    private var suppressNextEvents = false
    /// We update the alert history (for statistics) each 15 min and after the all clear.
    /// The history request replaces one status check. Thus, we stay in the limit of one request each minute.
    /// One history request gives one oblast. Thus, we load more than one oblast in sequence.
    static let historyInterval: TimeInterval = 15 * 60
    private var lastHistoryAt: Date?
    private var historyDue = true
    private var pendingHistoryRegions: [Int] = []
    /// The alert history for each city (for the statistics in the window and the widget).
    @Published private(set) var histories: [Int: AirAlertHistory] = [:]
    private var simulatedStart: Date?
    /// The time of the last successful response (for "checked at …").
    private var lastSuccessAt: Date?
    private var wakeObserver: NSObjectProtocol?

    init(store: SharedStore, places: [Place]) {
        self.store = store
        targets = AlertTarget.from(places)
        snapshots = Dictionary(store.loadAirAlertSnapshots().map { ($0.locationUID, $0) }, uniquingKeysWith: { a, _ in a })
        histories = Dictionary(store.loadAirAlertHistories().map { ($0.locationUID, $0) }, uniquingKeysWith: { a, _ in a })
        token = TokenStore.load()
        tokenHint = token.map(Self.hint)
    }

    func start() {
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in await self?.poll() }
        }
        restartPolling()
    }

    /// The locations changed: we calculate the status of new cities from the last response, without a new request.
    func update(places: [Place]) {
        let new = AlertTarget.from(places)
        guard new != targets else { return }
        if Set(new.map(\.uid)) != Set(targets.map(\.uid)) { historyDue = true }
        targets = new
        restartPolling()
        if new.isEmpty { publishStatus() }
    }

    // MARK: Token

    /// Checks the token with an API request. Saves the token in the Keychain only if the check is successful.
    func saveToken(_ raw: String) async {
        let candidate = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !candidate.isEmpty else { return }
        guard canRequest else {
            lastError = tr("Перевірити токен можна не частіше разу на хвилину. Спробуйте о \(Kyiv.timeString(nextAllowed)), за київським часом.", "The token can be checked at most once a minute. Try at \(Kyiv.timeString(nextAllowed)), Kyiv time.")
            return
        }
        isBusy = true
        defer { isBusy = false }
        markRequest()
        do {
            let result = try await AirAlertsAPI(token: candidate).activeAlerts()
            lastSuccessAt = .now
            try TokenStore.save(candidate)
            token = candidate
            tokenHint = Self.hint(candidate)
            lastError = nil
            if case .alerts(let alerts, let modified) = result {
                lastAlerts = alerts
                lastModified = modified
                publishStatus()
            }
            restartPolling()
        } catch {
            lastError = tr("Токен не збережено: \(error.localizedDescription)", "Token not saved: \(error.localizedDescription)")
        }
    }

    func removeToken() {
        TokenStore.delete()
        token = nil
        tokenHint = nil
        stopPolling()
        lastAlerts = nil
        lastModified = nil
        lastSuccessAt = nil
        snapshots = [:]
        try? store.saveAirAlertSnapshots([])
        WidgetCenter.shared.reloadTimelines(ofKind: Self.widgetKind)
    }

    private static func hint(_ token: String) -> String { "••••••••" + token.suffix(4) }

    // MARK: Polling

    private var nextAllowed: Date {
        let byRate = lastRequestAt.map { $0.addingTimeInterval(Self.pollInterval) } ?? .distantPast
        return max(byRate, backoffUntil ?? .distantPast)
    }

    var canRequest: Bool { nextAllowed <= .now }

    private func markRequest() {
        lastRequestAt = .now
        nextRequestAt = nextAllowed
        log.info("Air alerts request; next allowed in \(Int(Self.pollInterval)) s")
    }

    /// Schedules the next request at the earliest permitted time. A city change calculates the status again
    /// from the last response, without a new request.
    private func restartPolling() {
        stopPolling()
        guard token != nil, !targets.isEmpty else { return }
        publishStatus()
        scheduleNext()
    }

    private func scheduleNext() {
        stopPolling()
        guard simulation == nil, token != nil, !targets.isEmpty else { return }
        let fire = max(nextAllowed, .now)
        nextRequestAt = fire
        let t = Timer(fire: fire, interval: 0, repeats: false) { [weak self] _ in
            Task { @MainActor in await self?.poll() }
        }
        t.tolerance = 5
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func stopPolling() {
        timer?.invalidate()
        timer = nil
    }

    /// Sends one API request if one minute passed after the last request. If not, it only schedules the next request.
    func poll() async {
        guard simulation == nil, let token, !targets.isEmpty, !isBusy else { return }
        guard canRequest else { scheduleNext(); return }
        isBusy = true
        markRequest()
        defer {
            isBusy = false
            if self.token != nil { scheduleNext() }
        }
        if lastAlerts != nil, historyDue || lastHistoryAt.map({ Date.now.timeIntervalSince($0) > Self.historyInterval }) ?? true {
            historyDue = false
            lastHistoryAt = .now
            pendingHistoryRegions = Array(Set(targets.compactMap { historyRegion(for: $0.uid) })).sorted()
        }
        if lastAlerts != nil, !pendingHistoryRegions.isEmpty {
            await fetchHistory(region: pendingHistoryRegions.removeFirst(), token: token)
            return
        }
        do {
            switch try await AirAlertsAPI(token: token).activeAlerts(ifModifiedSince: lastAlerts == nil ? nil : lastModified) {
            case .notModified:
                break
            case .alerts(let alerts, let modified):
                lastAlerts = alerts
                lastModified = modified
            }
            lastSuccessAt = .now
            lastError = nil
            backoffUntil = nil
            publishStatus()
        } catch AirAlertsAPIError.rateLimited {
            log.error("Active alerts: 429")
            backoffUntil = .now.addingTimeInterval(5 * 60)
            lastError = AirAlertsAPIError.rateLimited.localizedDescription + tr(". Пауза 5 хв.", ". Pausing for 5 min.")
        } catch AirAlertsAPIError.unauthorized {
            log.error("Active alerts: 401")
            lastError = AirAlertsAPIError.unauthorized.localizedDescription + tr(". Введіть токен заново.", ". Enter the token again.")
            self.token = nil
            tokenHint = nil
            stopPolling()
        } catch {
            lastError = error.localizedDescription
            log.error("Active alerts failed: \(String(describing: error), privacy: .public)")
        }
    }

    // MARK: Test scenarios

    enum Scenario: String, CaseIterable, Identifiable {
        case yellow = "Жовта тривога в місті"
        case red = "Червона тривога в місті (з жовтої — підвищення рівня)"
        case allClear = "Відбій"
        case potentialYellow = "Можлива тривога: жовта в області"
        case potentialRed = "Можлива тривога: червона в області"
        var id: String { rawValue }

        var title: String {
            switch self {
            case .yellow: tr(rawValue, "Yellow alert in the city")
            case .red: tr(rawValue, "Red alert in the city (from yellow: level raised)")
            case .allClear: tr(rawValue, "All clear")
            case .potentialYellow: tr(rawValue, "Possible alert: yellow in the region")
            case .potentialRed: tr(rawValue, "Possible alert: red in the region")
            }
        }
    }

    /// Puts a simulated API response for the city of the first location. The response goes through the same path
    /// as a real response: status → events → notifications → widget.
    func simulate(_ scenario: Scenario) {
        guard let uid = targets.first?.uid, let loc = locations[uid] else {
            lastError = tr("Спершу додайте локацію з містом.", "Add a location with a city first.")
            return
        }
        if simulation == nil {
            // Start from the real status. If there is no real status, start from "no alert".
            if lastAlerts == nil { lastAlerts = [] }
        }
        stopPolling()
        simulation = scenario.title
        let now = Date.now
        switch scenario {
        case .yellow, .red:
            let start = simulatedStart ?? now.addingTimeInterval(-5 * 60)
            simulatedStart = start
            let target = locations.alertScope(uid).first { $0.type == .raion } ?? loc
            lastAlerts = [AirAlertDTO(
                id: -1, locationTitle: target.name, locationUID: String(target.uid), startedAt: start,
                alertLevel: scenario == .red ? "red" : "yellow",
                threats: [AirAlertThreat(threatType: scenario == .red ? "ballistic_missiles" : "drones",
                                         level: scenario == .red ? "red" : "yellow", startedAt: start)])]
        case .allClear:
            simulatedStart = nil
            lastAlerts = []
        case .potentialYellow, .potentialRed:
            simulatedStart = nil
            lastAlerts = nearbyTestLocation(for: uid).map { other in
                [AirAlertDTO(id: -2, locationTitle: other.name, locationUID: String(other.uid),
                             startedAt: now.addingTimeInterval(-60),
                             alertLevel: scenario == .potentialRed ? "red" : "yellow")]
            } ?? []
        }
        lastSuccessAt = now
        log.info("Simulation: \(scenario.id, privacy: .public)")
        publishStatus()
    }

    /// Goes back to real data. The first real response gives no events (this prevents a false "all clear").
    func stopSimulation() {
        guard simulation != nil else { return }
        simulation = nil
        simulatedStart = nil
        suppressNextEvents = true
        lastAlerts = nil
        lastModified = nil
        restartPolling()
    }

    /// A different part of the same oblast, for a "possible" alert.
    private func nearbyTestLocation(for uid: Int) -> AlertLocation? {
        guard let region = locations.region(of: uid) else { return nil }
        let scope = Set(locations.alertScope(uid).map(\.uid))
        return locations.all.first { $0.type == .raion && $0.parent == region && !scope.contains($0.uid) }
            ?? locations.hromadas(inOblast: region).first { !scope.contains($0.uid) }
            ?? (scope.contains(region) ? nil : locations[region])
    }

    // MARK: History for statistics

    /// The region for the history request: the oblast of the location (for Kyiv, Kyiv itself).
    private func historyRegion(for uid: Int) -> Int? { locations.oblast(of: uid)?.uid }

    private func fetchHistory(region: Int, token: String) async {
        log.info("History request: region \(region)")
        do {
            guard case .alerts(let alerts, _) = try await AirAlertsAPI(token: token).history(regionUID: region) else {
                log.info("History: not modified")
                return
            }
            let weekAgo = Date.now.addingTimeInterval(-8 * 86_400)
            for target in targets where historyRegion(for: target.uid) == region {
                let segments = AirAlertHistory.segments(from: alerts, locationUID: target.uid, locations: locations)
                    .filter { ($0.end ?? .now) > weekAgo }
                histories[target.uid] = AirAlertHistory(locationUID: target.uid, fetchedAt: .now, segments: segments)
                log.info("History for \(target.uid): \(segments.count) segments in 8 days")
            }
            let wanted = Set(targets.map(\.uid))
            histories = histories.filter { wanted.contains($0.key) }
            try? store.saveAirAlertHistories(Array(histories.values))
            WidgetCenter.shared.reloadTimelines(ofKind: Self.widgetKind)
        } catch {
            lastError = tr("Історія тривог: \(error.localizedDescription)", "Alert history: \(error.localizedDescription)")
            log.error("History failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Calculates the status of each city from the last response. Sends notifications about changes
    /// (alert, level increase, all clear, "possible" alert) and updates the widget.
    private func publishStatus() {
        guard let alerts = lastAlerts else {
            if targets.isEmpty, !snapshots.isEmpty { snapshots = [:]; try? store.saveAirAlertSnapshots([]) }
            return
        }
        let now = Date.now
        let suppress = suppressNextEvents
        suppressNextEvents = false
        var result: [Int: AirAlertSnapshot] = [:]
        var planned: [PlannedNotification] = []
        for target in targets {
            guard let loc = locations[target.uid] else { continue }
            let status = AirAlertStatus.compute(alerts: alerts, locationUID: target.uid, locations: locations)
            // A new city is not an alert and not an all clear. After a test scenario, the first real response also gives no events.
            let previous = suppress ? nil : snapshots[target.uid]
            let events = AirAlertEvents.diff(old: previous?.status, new: status, now: now)
            var new = AirAlertSnapshot(locationUID: target.uid, locationName: loc.displayShortName, status: status,
                                       fetchedAt: lastSuccessAt ?? now,
                                       lastEndedAt: snapshots[target.uid]?.lastEndedAt,
                                       lastStartedAt: snapshots[target.uid]?.lastStartedAt)
            if events.contains(where: { if case .ended = $0 { true } else { false } }) {
                historyDue = true
                // The all-clear time is the time when the app found that there is no alert (accuracy: one minute).
                new.lastEndedAt = now
                new.lastStartedAt = previous?.status.startedAt
            }
            result[target.uid] = new
            if !events.isEmpty {
                log.info("Air alert events for \(target.uid): \(String(describing: events), privacy: .public)")
                planned += AirAlertEvents.notifications(for: events, status: status, locationName: target.name,
                                                        settings: target.notifications, now: now)
            }
        }
        let changed = result.mapValues { [$0.status as AnyHashable, $0.lastEndedAt as AnyHashable] }
            != snapshots.mapValues { [$0.status as AnyHashable, $0.lastEndedAt as AnyHashable] }
        snapshots = result
        try? store.saveAirAlertSnapshots(Array(result.values))
        if !planned.isEmpty { Task { await notifications.deliver(planned) } }
        if changed {
            log.info("Air alert status: \(result.mapValues { $0.status.level.rawValue }, privacy: .public)")
            WidgetCenter.shared.reloadTimelines(ofKind: Self.widgetKind)
        }
    }
}
