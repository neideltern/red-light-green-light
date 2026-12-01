import AppKit
import Foundation
import OSLog
import OutageKit
import ServiceManagement
import WidgetKit

/// The bundle identifier of the app (`<BUNDLE_ID_PREFIX>.OutageWidgets` from .env).
let appBundleID = Bundle.main.bundleIdentifier ?? "OutageWidgets"
let log = Logger(subsystem: appBundleID, category: "app")

/// The background update loop for the schedules and the user locations (you set them in the app window).
@MainActor
final class AppModel: ObservableObject {
    /// Locations: city, outage queues and notifications. Widgets only select a location.
    @Published private(set) var places: [Place]
    @Published private(set) var locatingPlace: UUID?
    /// Language and time format (shared with the widget).
    @Published private(set) var preferences: Preferences
    /// Called after each change of the locations (the alerts model makes the city list again).
    var onPlacesChange: (([Place]) -> Void)?

    /// Queue subscriptions for outage notifications: from the locations that have a group.
    /// One subscription for each queue, so that locations with the same group do not get duplicate notifications.
    var watches: [QueueWatch] { QueueWatch.merge(places.compactMap(\.queueWatch)) }
    /// The subscriptions of all locations, not joined: for GAV / SGAV, because locations with the same
    /// group can have different emergency queues.
    private var placeWatches: [QueueWatch] { places.compactMap(\.queueWatch) }
    @Published private(set) var snapshot: Snapshot?
    @Published private(set) var lastError: String?
    @Published private(set) var isRefreshing = false
    @Published private(set) var launchAtLogin = false

    let store = SharedStore.shared()
    let api = OutageAPI()
    let notifications = NotificationService()

    /// The background update interval. The system can move the start time in the range of `tolerance`.
    static let refreshInterval: TimeInterval = 15 * 60

    private var scheduler: NSBackgroundActivityScheduler?
    /// GAV / SGAV start without a warning, 3–15 min in advance. Thus, we check their status each minute:
    /// two small requests (queue types 1 and 2, ~2.8 KB; the site caches the responses for ~22 s).
    static let emergencyInterval: TimeInterval = 60
    private var emergencyTimer: Timer?
    private var observers: [NSObjectProtocol] = []

    private let resolver = LocationResolver()

    init() {
        let store = SharedStore.shared()
        let prefs = store.loadPreferences()
        preferences = prefs
        L10n.preferences = prefs
        let snapshot = store.loadSnapshot()
        if let saved = store.loadPlaces() {
            places = saved
        } else {
            // First start of a new version: the queue subscriptions and the alert city become locations.
            places = PlaceMigration.migrate(
                subscriptions: store.loadSubscriptions(), alerts: store.loadAirAlertSettings(),
                locations: .bundled, queueName: { snapshot?.queueName($0) ?? "\($0)" })
            try? store.savePlaces(places)
        }
        self.snapshot = snapshot
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    func start() {
        updateLoginItemPath()
        enableLaunchAtLoginOnFirstRun()

        let s = NSBackgroundActivityScheduler(identifier: "\(appBundleID).refresh")
        s.repeats = true
        s.interval = Self.refreshInterval
        s.tolerance = 5 * 60
        s.qualityOfService = .utility
        s.schedule { [weak self] completion in
            Task { @MainActor in
                await self?.refresh()
                completion(.finished)
            }
        }
        scheduler = s

        let t = Timer(timeInterval: Self.emergencyInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.refreshEmergency() }
        }
        t.tolerance = 10
        RunLoop.main.add(t, forMode: .common)
        emergencyTimer = t

        // After the Mac wakes, update immediately: the schedule can change.
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                await self?.updateCurrentLocations()
                await self?.refresh()
            }
        })

        Task {
            await updateCurrentLocations()
            await notifications.requestAuthorization()
            await refresh()
        }
    }

    /// Updates only `enabled` of the GAV / SGAV queues in the snapshot. The widget draws again if the status changed.
    func refreshEmergency() async {
        guard var snap = snapshot, !isRefreshing else { return }
        do {
            async let gav = api.queues(kind: .gav)
            async let sgav = api.queues(kind: .sgav)
            let fresh = try await gav + sgav
            let before = Set(snap.queues.filter { $0.kind != .gpv && $0.enabled }.map(\.id))
            let byID = Dictionary(fresh.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            snap.queues = snap.queues.map { q in q.kind == .gpv ? q : (byID[q.id] ?? q) }
                + fresh.filter { f in !snap.queues.contains { $0.id == f.id } }
            let after = Set(snap.queues.filter { $0.kind != .gpv && $0.enabled }.map(\.id))
            guard before != after else { return }
            let old = snapshot?.queues
            snapshot = snap
            try store.saveSnapshot(snap)
            let names = snap.queues.filter { after.contains($0.id) }.map(\.displayName)
            log.info("Emergency queues active: \(names, privacy: .public)")
            await notifyEmergency(old: old, new: snap.queues)
            WidgetCenter.shared.reloadTimelines(ofKind: "OutageScheduleWidget")
        } catch {
            log.error("Emergency refresh failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    #if DEBUG
    /// Test: sets all GAV / SGAV queues to active. The next real check (in one minute or less) gives the real status.
    func simulateEmergency() {
        guard var snap = snapshot else { lastError = tr("Ще немає даних: оновіть графік.", "No data yet: refresh the schedule."); return }
        let old = snap.queues
        snap.queues = snap.queues.map { q in
            q.kind == .gpv ? q : OutageQueue(id: q.id, name: q.name, typeId: q.typeId, enabled: true, deleted: q.deleted)
        }
        snapshot = snap
        try? store.saveSnapshot(snap)
        log.info("Simulation: all GAV/SGAV queues active")
        Task { await notifyEmergency(old: old, new: snap.queues) }
        WidgetCenter.shared.reloadTimelines(ofKind: "OutageScheduleWidget")
    }
    #endif

    func refresh() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }

        do {
            let now = Date.now
            let result = try await OutageRefresher(api: api, store: store).refresh(now: now)
            snapshot = result.snapshot
            lastError = nil

            let immediate = NotificationComposer.immediate(
                old: result.previous, new: result.snapshot, watches: watches, now: now)
            await notifications.deliver(immediate)
            // GAV / SGAV can change between the checks each minute (for example, after the Mac wakes).
            await notifyEmergency(old: result.previous?.queues, new: result.snapshot.queues)
            await replan(now: now)
            WidgetCenter.shared.reloadAllTimelines()
            log.info("Refreshed: \(result.snapshot.days.count) day(s), \(self.watches.count) queue(s), \(immediate.count) notification(s)")
        } catch {
            lastError = error.localizedDescription
            log.error("Refresh failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Notifications about the start and the end of GAV / SGAV for the address queues from the subscriptions.
    private func notifyEmergency(old: [OutageQueue]?, new: [OutageQueue]) async {
        let changes = EmergencyEvents.diff(old: old, new: new, watches: placeWatches)
        guard !changes.isEmpty else { return }
        let names = snapshot.map { s in { (id: Int) in s.queueName(id) } } ?? { "\($0)" }
        let planned = EmergencyEvents.notifications(for: changes, watches: placeWatches, gpvNames: names, now: .now)
        log.info("Emergency notifications: \(planned.map(\.title), privacy: .public)")
        await notifications.deliver(planned)
    }

    // MARK: Locations

    /// Adds a new location or saves a changed location.
    func save(_ place: Place) {
        let old = places.first { $0.id == place.id }
        var place = place
        // Schedules exist only for the Mykolaiv oblast. For other cities, we do not save the queues.
        if !place.supportsOutages(.bundled) {
            place.queueId = nil
            place.gavQueueId = nil
            place.sgavQueueId = nil
        }
        updatePlaces { list in
            if let i = list.firstIndex(where: { $0.id == place.id }) { list[i] = place } else { list.append(place) }
        }
        // Find the city only for a new location or when geolocation is turned on.
        if place.useCurrentLocation, old?.useCurrentLocation != true { Task { await locate(place.id) } }
    }

    func delete(_ id: UUID) {
        updatePlaces { $0.removeAll { $0.id == id } }
    }

    /// Finds the city for the location from the Mac geolocation. Gives an error to show in the form.
    @discardableResult
    func locate(_ id: UUID) async -> String? {
        locatingPlace = id
        defer { locatingPlace = nil }
        do {
            let found = try await resolver.resolve()
            updatePlaces { list in
                guard let i = list.firstIndex(where: { $0.id == id }) else { return }
                list[i].alertUID = found.uid
            }
            return nil
        } catch {
            log.error("Locate failed: \(error.localizedDescription, privacy: .public)")
            return error.localizedDescription
        }
    }

    /// Finds the city only for the search in the form (does not save it).
    func resolveCurrentCity() async throws -> AlertLocation { try await resolver.resolve() }

    /// Updates the cities of the locations that use geolocation (after start and after the Mac wakes).
    private func updateCurrentLocations() async {
        for place in places where place.useCurrentLocation {
            await locate(place.id)
        }
    }

    private func updatePlaces(_ change: (inout [Place]) -> Void) {
        var list = places
        change(&list)
        guard list != places else { return }
        places = list
        do {
            try store.savePlaces(list)
        } catch {
            lastError = tr("Не вдалося зберегти локації: \(error.localizedDescription)", "Could not save locations: \(error.localizedDescription)")
        }
        onPlacesChange?(list)
        WidgetCenter.shared.reloadAllTimelines()
        Task { await replan(now: .now) }
    }

    private func replan(now: Date) async {
        guard let snapshot else { return }
        let planned = NotificationPlanner.plan(snapshot: snapshot, watches: watches, now: now)
        await notifications.replacePlanned(with: planned)
    }

    // MARK: Language and time format

    func setPreferences(_ change: (inout Preferences) -> Void) {
        var p = preferences
        change(&p)
        guard p != preferences else { return }
        preferences = p
        L10n.preferences = p
        try? store.savePreferences(p)
        WidgetCenter.shared.reloadAllTimelines()
        // Make the scheduled notifications again in the new language and time format.
        Task { await replan(now: .now) }
    }

    // MARK: Start at login

    private func enableLaunchAtLoginOnFirstRun() {
        let key = "didRegisterLoginItem"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        setLaunchAtLogin(true)
    }

    /// The login item keeps the path of the app. If the app moved (for example, the file name changed
    /// from OutageWidgets.app), register the login item again for the new path.
    private func updateLoginItemPath() {
        let key = "loginItemPath"
        let path = Bundle.main.bundlePath
        defer { UserDefaults.standard.set(path, forKey: key) }
        // No saved path: a version before this change. Register again one time.
        guard UserDefaults.standard.string(forKey: key) != path,
              SMAppService.mainApp.status == .enabled else { return }
        log.notice("App moved: register the login item again")
        try? SMAppService.mainApp.unregister()
        setLaunchAtLogin(true)
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            lastError = tr("Запуск при вході: \(error.localizedDescription)", "Launch at login: \(error.localizedDescription)")
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    // MARK: Outage test scenarios (Debug)

    /// Sends an outage notification of the selected type immediately. The same `NotificationComposer` /
    /// `NotificationPlanner` make the text from a simulated schedule for the first queue.
    func sendOutageTest(_ kind: NotificationKind) async {
        let queue = watches.first?.queueId ?? snapshot?.gpvQueues.first?.id ?? 19
        let queues = snapshot?.queues ?? [OutageQueue(id: queue, name: "\(queue)", typeId: 3)]
        let now = Date.now
        let today = Kyiv.startOfDay(now)
        let tomorrow = Kyiv.addDays(1, to: today)
        // An outage in one hour for 2 hours. This gives both "outage in N min" and "power on".
        let (_, nowSlot) = Kyiv.slot(at: now)
        func day(_ start: Date, offFrom: Int, count: Int) -> DaySchedule {
            var row = Array(repeating: SlotStatus.enable, count: Kyiv.slotsPerDay)
            for i in offFrom..<min(offFrom + count, Kyiv.slotsPerDay) { row[i] = .off }
            return DaySchedule(dayStart: start, cells: [queue: row])
        }
        let base = day(today, offFrom: min(nowSlot + 2, 44), count: 4)
        let changed = day(today, offFrom: min(nowSlot + 2, 44), count: 2)
        var watch = QueueWatch(queueId: queue)
        watch.notifications.summaryHour = Kyiv.calendar.component(.hour, from: now)
        watch.notifications.summaryMinute = min(Kyiv.calendar.component(.minute, from: now) + 1, 59)

        let old = Snapshot(fetchedAt: now, queues: queues, days: [base])
        let items: [PlannedNotification]
        switch kind {
        case .scheduleChanged:
            items = NotificationComposer.immediate(old: old, new: Snapshot(fetchedAt: now, queues: queues, days: [changed]), watches: [watch], now: now)
        case .dayAdded:
            items = NotificationComposer.immediate(old: old, new: Snapshot(fetchedAt: now, queues: queues, days: [base, day(tomorrow, offFrom: 16, count: 4)]), watches: [watch], now: now)
        case .cancelled:
            items = NotificationComposer.immediate(old: old, new: Snapshot(fetchedAt: now, queues: queues, days: []), watches: [watch], now: now)
        case .dailySummary, .upcomingOff, .upcomingOn:
            items = NotificationPlanner.plan(snapshot: old, watches: [watch], now: now).filter { $0.kind == kind }.prefix(1).map { $0 }
        case .airAlert, .emergency:
            items = []
        }
        // Send the scheduled notifications immediately, with a note about their real time.
        let immediate = items.map { n in
            PlannedNotification(
                id: "ow.test.\(n.id)", kind: n.kind, title: n.title,
                body: n.body + (n.fireDate.map { tr("\n(тест; насправді о \(Kyiv.timeString($0)))", "\n(test; really at \(Kyiv.timeString($0)))") } ?? ""),
                fireDate: nil, threadId: n.threadId)
        }
        if immediate.isEmpty { lastError = tr("Тест «\(kind.rawValue)»: нотифікацію не згенеровано.", "Test “\(kind.rawValue)”: no notification generated.") }
        await notifications.deliver(immediate)
    }

    func sendTestNotification() async {
        await notifications.deliver([PlannedNotification(
            id: "ow.test.\(UUID().uuidString)",
            kind: .scheduleChanged,
            title: tr("Тестове повідомлення", "Test notification"),
            body: tr("Нотифікації працюють.", "Notifications work."),
            fireDate: nil,
            threadId: "test"
        )])
    }
}
