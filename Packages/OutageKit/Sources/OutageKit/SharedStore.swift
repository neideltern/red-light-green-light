import Foundation

/// JSON files in the shared App Group container: the app writes them, the widget reads them.
public final class SharedStore: Sendable {
    /// The App Group from the `AppGroupID` key in Info.plist. project.yml sets it from .env
    /// (`<DEVELOPMENT_TEAM>.<BUNDLE_ID_PREFIX>.outagewidgets`), the same value as in the entitlements.
    public static var appGroupId: String? { Bundle.main.object(forInfoDictionaryKey: "AppGroupID") as? String }

    public let directory: URL

    public init(directory: URL) {
        self.directory = directory
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    /// The App Group container, or Application Support if the group is not available.
    public static func shared() -> SharedStore {
        if let appGroupId, let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupId) {
            return SharedStore(directory: url.appending(path: "Library/Application Support/OutageWidgets"))
        }
        let fallback = URL.applicationSupportDirectory.appending(path: "OutageWidgets")
        return SharedStore(directory: fallback)
    }

    private var snapshotURL: URL { directory.appending(path: "snapshot.json") }
    private var subscriptionsURL: URL { directory.appending(path: "subscriptions.json") }
    private var alertSettingsURL: URL { directory.appending(path: "air-alert-settings.json") }
    private var alertSnapshotURL: URL { directory.appending(path: "air-alert-snapshot.json") }
    private var alertHistoryURL: URL { directory.appending(path: "air-alert-history.json") }

    public func loadSnapshot() -> Snapshot? { load(Snapshot.self, from: snapshotURL) }
    public func saveSnapshot(_ snapshot: Snapshot) throws { try save(snapshot, to: snapshotURL) }

    /// The queues that the user subscribed to in the app window, with the notification settings for each queue.
    public func loadSubscriptions() -> [QueueWatch] { load([QueueWatch].self, from: subscriptionsURL) ?? [] }
    public func saveSubscriptions(_ subscriptions: [QueueWatch]) throws { try save(subscriptions, to: subscriptionsURL) }

    public func loadAirAlertSettings() -> AirAlertSettings { load(AirAlertSettings.self, from: alertSettingsURL) ?? AirAlertSettings() }
    public func saveAirAlertSettings(_ settings: AirAlertSettings) throws { try save(settings, to: alertSettingsURL) }

    /// The alert status for the selected location (the app writes, the widget reads).
    public func loadAirAlertSnapshot() -> AirAlertSnapshot? { load(AirAlertSnapshot.self, from: alertSnapshotURL) }
    public func saveAirAlertSnapshot(_ snapshot: AirAlertSnapshot?) throws {
        if let snapshot { try save(snapshot, to: alertSnapshotURL) } else { try? FileManager.default.removeItem(at: alertSnapshotURL) }
    }

    public func loadAirAlertHistory() -> AirAlertHistory? { load(AirAlertHistory.self, from: alertHistoryURL) }
    public func saveAirAlertHistory(_ history: AirAlertHistory?) throws {
        if let history { try save(history, to: alertHistoryURL) } else { try? FileManager.default.removeItem(at: alertHistoryURL) }
    }

    // MARK: Locations (new model)

    private var placesURL: URL { directory.appending(path: "places.json") }
    private var alertSnapshotsURL: URL { directory.appending(path: "air-alert-snapshots.json") }
    private var alertHistoriesURL: URL { directory.appending(path: "air-alert-histories.json") }

    /// `nil` if no locations were made yet (a migration from the old settings is necessary).
    public func loadPlaces() -> [Place]? { load([Place].self, from: placesURL) }
    public func savePlaces(_ places: [Place]) throws { try save(places, to: placesURL) }

    /// The alert status for each city of the locations (the app writes, the widget reads).
    public func loadAirAlertSnapshots() -> [AirAlertSnapshot] { load([AirAlertSnapshot].self, from: alertSnapshotsURL) ?? [] }
    public func saveAirAlertSnapshots(_ snapshots: [AirAlertSnapshot]) throws { try save(snapshots, to: alertSnapshotsURL) }

    public func loadAirAlertHistories() -> [AirAlertHistory] { load([AirAlertHistory].self, from: alertHistoriesURL) ?? [] }
    public func saveAirAlertHistories(_ histories: [AirAlertHistory]) throws { try save(histories, to: alertHistoriesURL) }

    private var preferencesURL: URL { directory.appending(path: "preferences.json") }

    /// Language and time format.
    public func loadPreferences() -> Preferences { load(Preferences.self, from: preferencesURL) ?? Preferences() }
    public func savePreferences(_ preferences: Preferences) throws { try save(preferences, to: preferencesURL) }

    private func load<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    private func save<T: Encodable>(_ value: T, to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(value).write(to: url, options: .atomic)
    }
}
