import AppIntents
import Foundation
import OutageKit

enum WidgetIDs {
    static let scheduleKind = "OutageScheduleWidget"
}

// MARK: - Location

/// A location from the app window, as a widget parameter.
struct PlaceEntity: AppEntity {
    let id: String
    let name: String

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Локація"
    static let defaultQuery = PlaceQuery()

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }

    init(_ place: Place) {
        id = place.id.uuidString
        name = place.name
    }
}

struct PlaceQuery: EntityQuery {
    private func all() -> [PlaceEntity] { (SharedStore.shared().loadPlaces() ?? []).map(PlaceEntity.init) }

    func entities(for identifiers: [PlaceEntity.ID]) async throws -> [PlaceEntity] {
        all().filter { identifiers.contains($0.id) }
    }

    func suggestedEntities() async throws -> [PlaceEntity] { all() }

    /// A new widget copy shows the first location immediately.
    func defaultResult() async -> PlaceEntity? { all().first }
}

/// The location from the widget settings. `place == nil` and `missing == true`: the location is deleted in the app.
struct ResolvedPlace {
    var place: Place?
    var missing = false

    static func resolve(_ entity: PlaceEntity?, needsQueue: Bool = false) -> ResolvedPlace {
        let places = SharedStore.shared().loadPlaces() ?? []
        if let id = entity?.id {
            if let p = places.first(where: { $0.id.uuidString == id }) { return ResolvedPlace(place: p) }
            return ResolvedPlace(missing: true)
        }
        // No location is selected yet (a new widget, or a widget set before locations existed): use the first applicable one.
        return ResolvedPlace(place: places.first { needsQueue ? $0.queueId != nil : $0.alertUID != nil } ?? places.first)
    }
}

// MARK: - Widget settings

/// "Edit Widget" for the schedule: only the location. You set the groups and notifications in the location, in the app window:
/// WidgetKit cannot reliably tell which widgets are on the desktop (see docs/notifications.md).
///
/// DO NOT RENAME the type and the `place` parameter: they identify the settings of the widgets that are already on the desktop.
/// After a type rename, macOS cannot find the metadata, and "Edit Widget" does not open.
/// The old parameters `queue`, `gavQueue`, `sgavQueue` are removed: macOS ignores their values in the saved settings.
struct SelectQueueIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Графік відключень"
    static let description = IntentDescription("Локація з групою відключень. Локації створюються у застосунку.")

    @Parameter(title: "Локація")
    var place: PlaceEntity?

    init() {}
}

/// "Edit Widget" for alerts: only the location. DO NOT RENAME the type and the `place` parameter.
struct SelectPlaceIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Повітряна тривога"
    static let description = IntentDescription("Локація з містом. Локації створюються у застосунку.")

    @Parameter(title: "Локація")
    var place: PlaceEntity?

    init() {}
}
