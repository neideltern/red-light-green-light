import Foundation
import OutageKit
import WidgetKit

struct OutageEntry: TimelineEntry {
    let date: Date
    /// The queue from the settings of this widget. `nil`: not selected yet.
    let queueId: Int?
    let snapshot: Snapshot?
    /// The GAV / SGAV queues of the location.
    var emergencyQueueIds: [Int] = []
    /// The location from the widget settings is deleted in the app.
    var placeMissing = false
    /// A location is selected, but it has no outage group.
    var placeWithoutQueue = false
    /// The city of the location is outside the Mykolaiv oblast: there are no schedules for it.
    var placeUnsupported = false

    var queue: OutageQueue? { queueId.flatMap { snapshot?.queue(id: $0) } }

    /// The GAV / SGAV that are active now for the address queues (`enabled` in the API). Empty: show nothing.
    var activeEmergency: [OutageQueue] {
        emergencyQueueIds.compactMap { snapshot?.queue(id: $0) }.filter(\.enabled)
    }

    var isStale: Bool {
        guard let fetched = snapshot?.fetchedAt else { return true }
        return date.timeIntervalSince(fetched) > 2 * 3_600
    }
}

struct Provider: AppIntentTimelineProvider {
    /// The number of hours in advance for the entries (one entry for each 30-min slot).
    static let horizonHours = 12

    func placeholder(in context: Context) -> OutageEntry {
        L10n.load(from: SharedStore.shared())
        return OutageEntry(date: .now, queueId: Self.sampleQueue.id, snapshot: Self.sampleSnapshot)
    }

    func snapshot(for configuration: SelectQueueIntent, in context: Context) async -> OutageEntry {
        if context.isPreview, SharedStore.shared().loadSnapshot() == nil {
            return placeholder(in: context)
        }
        return entry(for: configuration, at: .now)
    }

    func timeline(for configuration: SelectQueueIntent, in context: Context) async -> Timeline<OutageEntry> {
        let now = Date.now
        // Entries at the slot boundaries: the widget draws again when the current slot changes.
        // New network data comes from the app through WidgetCenter.reloadAllTimelines().
        let entries = [entry(for: configuration, at: now)]
            + Self.slotBoundaries(from: now, count: Self.horizonHours * 2).map { entry(for: configuration, at: $0) }
        return Timeline(entries: entries, policy: .atEnd)
    }

    /// The starts of the next `count` slots after `date`, also past midnight.
    static func slotBoundaries(from date: Date, count: Int) -> [Date] {
        var (day, slot) = Kyiv.slot(at: date)
        var result: [Date] = []
        for _ in 0..<count {
            slot += 1
            if slot >= Kyiv.slotsPerDay {
                day = Kyiv.addDays(1, to: day)
                slot = 0
            }
            result.append(Kyiv.slotStart(day: day, slot: slot))
        }
        return result
    }

    private func entry(for configuration: SelectQueueIntent, at date: Date) -> OutageEntry {
        let store = SharedStore.shared()
        L10n.load(from: store)
        let snapshot = store.loadSnapshot()
        let resolved = ResolvedPlace.resolve(configuration.place, needsQueue: true)
        if let place = resolved.place {
            return OutageEntry(date: date, queueId: place.queueId, snapshot: snapshot,
                               emergencyQueueIds: place.emergencyQueueIds, placeWithoutQueue: place.queueId == nil,
                               placeUnsupported: !place.supportsOutages(.bundled))
        }
        return OutageEntry(date: date, queueId: nil, snapshot: snapshot, placeMissing: resolved.missing)
    }

    // MARK: Sample for the widget gallery

    static let sampleQueue = OutageQueue(id: 19, name: "3.1", typeId: 3)

    static var sampleSnapshot: Snapshot {
        let today = Kyiv.startOfDay(.now)
        var row = Array(repeating: SlotStatus.enable, count: Kyiv.slotsPerDay)
        for i in 16..<21 { row[i] = .off }
        for i in 28..<30 { row[i] = .probablyOff }
        for i in 30..<35 { row[i] = .off }
        return Snapshot(fetchedAt: .now, queues: [sampleQueue], days: [DaySchedule(dayStart: today, cells: [19: row])])
    }
}
