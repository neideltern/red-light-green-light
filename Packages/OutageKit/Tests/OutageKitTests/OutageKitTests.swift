import Foundation
import Testing
@testable import OutageKit

// MARK: - Helpers

func fixture<T: Decodable>(_ name: String, as type: T.Type = T.self) throws -> T {
    let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
    return try APIDate.decoder.decode(T.self, from: Data(contentsOf: url))
}

func fixtureSnapshot(now: Date) throws -> Snapshot {
    let days: [ScheduleDayDTO] = try fixture("v2_schedule_active")
    let slots: [TimeSlotDTO] = try fixture("time-series")
    let queues: [OutageQueue] = try fixture("outage-queue_by-type_3")
    return Snapshot(fetchedAt: now, queues: queues, days: ScheduleNormalizer.normalize(days, timeSlots: slots))
}

/// Kyiv time on 29.11.2026 HH:mm.
func kyiv(_ hour: Int, _ minute: Int = 0, day: Int = 29) -> Date {
    var c = DateComponents()
    c.year = 2026; c.month = 11; c.day = day; c.hour = hour; c.minute = minute
    return Kyiv.calendar.date(from: c)!
}

/// A day with the given statuses for one queue: `pattern` of 48 characters ('.' = power on, 'x' = OFF, '?' = possible).
func day(_ start: Date, queue: Int, _ pattern: String) -> DaySchedule {
    precondition(pattern.count == 48)
    let row: [SlotStatus] = pattern.map { $0 == "x" ? .off : $0 == "?" ? .probablyOff : .enable }
    return DaySchedule(dayStart: start, cells: [queue: row])
}

let q = 19 // GPV 3.1
let queues = [OutageQueue(id: q, name: "3.1", typeId: 3)]

func watch(_ configure: (inout NotificationSettings) -> Void = { _ in }) -> QueueWatch {
    var w = QueueWatch(queueId: q)
    configure(&w.notifications)
    return w
}

//                 00  02  04  06  08  10  12  14  16  18  20  22
let quiet = String(repeating: ".", count: 48)

// MARK: - Decoding / normalization

/// The tests run in sequence: the language and the time format are global settings (`L10n`).
/// The default is Ukrainian and 24 hours. The widget texts from the design are tested in English and 12 hours.
@Suite(.serialized) struct OutageKitTests {
init() { L10n.preferences = Preferences(language: .uk, timeFormat: .h24) }

@Test func decodesFixtures() throws {
    let days: [ScheduleDayDTO] = try fixture("v2_schedule_active")
    #expect(days.count == 1)
    #expect(days[0].series?.count == 174)
    let queues: [OutageQueue] = try fixture("outage-queue_by-type_3")
    #expect(queues.count == 12)
    #expect(queues.first { $0.id == 15 }?.enabled == true)
    #expect(queues.first { $0.id == 14 }?.enabled == false)
    let gav: [OutageQueue] = try fixture("outage-queue_by-type_1")
    #expect(gav.allSatisfy { $0.kind == .gav })
}

@Test func normalizesToKyivDay() throws {
    let snap = try fixtureSnapshot(now: kyiv(12))
    #expect(snap.days.count == 1)
    let d = snap.days[0]
    #expect(d.dayStart == kyiv(0))
    #expect(d.dayEnd == kyiv(0, day: 30))
    // time_series_id 15 = 07:00 → slot 14; queue 27 (6.2) is OFF there.
    #expect(d.status(queue: 27, slot: 14) == .off)
    #expect(d.status(queue: 27, slot: 0) == .probablyOff)
    #expect(d.status(queue: 14, slot: 0) == .enable)
    #expect(d.status(queue: 14, slot: 11) == .off || d.status(queue: 14, slot: 11) == .probablyOff)
    let cells = d.cells.values.flatMap { $0 }.filter { $0 != .enable }.count
    #expect(cells <= 174 && cells > 100)
}

@Test func sureOffWinsOverLaterValues() {
    let slots = (1...48).map { TimeSlotDTO(id: $0, start: Kyiv.slotLabel($0 - 1) + ":00", end: "") }
    let from = kyiv(0).addingTimeInterval(0)
    let dto = ScheduleDayDTO(id: 1, from: from, to: from, series: [
        SeriesCellDTO(timeSeriesId: 1, outageQueueId: q, type: "SURE_OFF"),
        SeriesCellDTO(timeSeriesId: 1, outageQueueId: q, type: "OFF"),
        SeriesCellDTO(timeSeriesId: 2, outageQueueId: q, type: "OFF"),
        SeriesCellDTO(timeSeriesId: 2, outageQueueId: q, type: "PROBABLY_OFF"),
        SeriesCellDTO(timeSeriesId: 3, outageQueueId: q, type: "WEIRD"),
    ])
    let d = ScheduleNormalizer.normalize([dto], timeSlots: slots)[0]
    #expect(d.status(queue: q, slot: 0) == .sureOff)
    #expect(d.status(queue: q, slot: 1) == .probablyOff)
    #expect(d.status(queue: q, slot: 2) == .probablyOff)
}

@Test func parsesMicrosecondDates() {
    #expect(APIDate.parse("2026-11-28T22:00:00.000000Z") == kyiv(0))
}

// MARK: - Segments

@Test func segmentsMergeAcrossMidnight() {
    let today = day(kyiv(0), queue: q, String(repeating: ".", count: 44) + "xxxx")
    let tomorrow = day(kyiv(0, day: 30), queue: q, "xxxx" + String(repeating: ".", count: 44))
    let snap = Snapshot(fetchedAt: kyiv(12), queues: queues, days: [today, tomorrow])
    let segs = snap.segments(queue: q)
    #expect(segs.count == 3)
    #expect(segs[1] == PowerSegment(start: kyiv(22), end: kyiv(2, day: 30), state: .off))
    let cn = snap.currentAndNext(queue: q, at: kyiv(23))
    #expect(cn?.current.state == .off)
    #expect(cn?.next?.start == kyiv(2, day: 30))
}

// MARK: - Diff

@Test func noEventsOnFirstRun() throws {
    let snap = try fixtureSnapshot(now: kyiv(12))
    #expect(ScheduleDiff.events(old: nil, new: snap, queueIds: [q], now: kyiv(12)).isEmpty)
}

@Test func detectsChangedSlots() {
    //                      0       4       8       12      16      20
    let a = day(kyiv(0), queue: q, "................xxxx............................")
    let b = day(kyiv(0), queue: q, "................xx..........xxx?................")
    let old = Snapshot(fetchedAt: kyiv(6), queues: queues, days: [a])
    let new = Snapshot(fetchedAt: kyiv(7), queues: queues, days: [b])
    let events = ScheduleDiff.events(old: old, new: new, queueIds: [q], now: kyiv(7))
    guard case .changed(_, let changes) = events.first else {
        Issue.record("expected .changed, got \(events)"); return
    }
    #expect(changes[0].changes == [
        SlotChange(start: 18, end: 20, from: .off, to: .on),
        SlotChange(start: 28, end: 31, from: .on, to: .off),
        SlotChange(start: 31, end: 32, from: .on, to: .maybe),
    ])
    let n = NotificationComposer.immediate(for: events, snapshot: new, watch: watch(), now: kyiv(7))
    #expect(n[0].title == "Графік змінено: сьогодні, 29.11")
    #expect(n[0].body == "Черга 3.1: скасовано 09:00–10:00; нове відключення 14:00–15:30; можливе відключення 15:30–16:00")
}

@Test func ignoresChangesInThePast() {
    let a = day(kyiv(0), queue: q, "xxxx............................................")
    let b = day(kyiv(0), queue: q, "xx..........................................xxxx")
    let old = Snapshot(fetchedAt: kyiv(12), queues: queues, days: [a])
    let new = Snapshot(fetchedAt: kyiv(12), queues: queues, days: [b])
    // 00:00–02:00 passed. Only the evening change stays.
    let events = ScheduleDiff.events(old: old, new: new, queueIds: [q], now: kyiv(12))
    guard case .changed(_, let changes) = events.first else { Issue.record("\(events)"); return }
    #expect(changes[0].changes == [SlotChange(start: 44, end: 48, from: .on, to: .off)])
}

@Test func sureOffVsOffIsNotAChange() {
    var a = day(kyiv(0), queue: q, "................xxxx............................")
    let b = a
    a.cells[q]?[16] = .sureOff
    let events = ScheduleDiff.events(
        old: Snapshot(fetchedAt: kyiv(6), queues: queues, days: [a]),
        new: Snapshot(fetchedAt: kyiv(7), queues: queues, days: [b]),
        queueIds: [q], now: kyiv(7))
    #expect(events.isEmpty)
}

@Test func detectsTomorrowAdded() {
    let today = day(kyiv(0), queue: q, quiet)
    let tomorrow = day(kyiv(0, day: 30), queue: q, "................xxxx............................")
    let old = Snapshot(fetchedAt: kyiv(18), queues: queues, days: [today])
    let new = Snapshot(fetchedAt: kyiv(19), queues: queues, days: [today, tomorrow])
    let events = ScheduleDiff.events(old: old, new: new, queueIds: [q], now: kyiv(19))
    #expect(events == [.dayAdded(tomorrow)])
    let n = NotificationComposer.immediate(for: events, snapshot: new, watch: watch(), now: kyiv(19))
    #expect(n[0].title == "Додано графік на завтра, 30.11")
    #expect(n[0].body == "Черга 3.1: відключення 08:00–10:00")
}

@Test func detectsCancelledWhenDayRemoved() {
    let a = day(kyiv(0), queue: q, "............................xxxx................")
    let old = Snapshot(fetchedAt: kyiv(6), queues: queues, days: [a])
    let new = Snapshot(fetchedAt: kyiv(7), queues: queues, days: [])
    #expect(ScheduleDiff.events(old: old, new: new, queueIds: [q], now: kyiv(7)) == [.cancelled(dayStart: kyiv(0))])
}

@Test func detectsCancelledWhenAllSlotsCleared() {
    let a = day(kyiv(0), queue: q, "............................xxxx................")
    let b = day(kyiv(0), queue: q, quiet)
    let events = ScheduleDiff.events(
        old: Snapshot(fetchedAt: kyiv(6), queues: queues, days: [a]),
        new: Snapshot(fetchedAt: kyiv(7), queues: queues, days: [b]),
        queueIds: [q], now: kyiv(7))
    #expect(events == [.cancelled(dayStart: kyiv(0))])
    let n = NotificationComposer.immediate(
        for: events, snapshot: Snapshot(fetchedAt: kyiv(7), queues: queues, days: [b]),
        watch: watch(), now: kyiv(7))
    #expect(n[0].title == "Відключення скасовано: сьогодні, 29.11")
}

@Test func yesterdayDisappearingIsNotCancellation() {
    let yesterday = day(kyiv(0, day: 28), queue: q, String(repeating: "x", count: 48))
    let today = day(kyiv(0), queue: q, quiet)
    let events = ScheduleDiff.events(
        old: Snapshot(fetchedAt: kyiv(0, day: 28), queues: queues, days: [yesterday, today]),
        new: Snapshot(fetchedAt: kyiv(1), queues: queues, days: [today]),
        queueIds: [q], now: kyiv(1))
    #expect(events.isEmpty)
}

@Test func otherQueuesAreIgnored() {
    let a = DaySchedule(dayStart: kyiv(0), cells: [99: Array(repeating: .off, count: 48)])
    let b = DaySchedule(dayStart: kyiv(0), cells: [:])
    let events = ScheduleDiff.events(
        old: Snapshot(fetchedAt: kyiv(6), queues: queues, days: [a]),
        new: Snapshot(fetchedAt: kyiv(7), queues: queues, days: [b]),
        queueIds: [q], now: kyiv(7))
    #expect(events.isEmpty)
}

// MARK: - Planner

@Test func plansSummaryAndTransitions() throws {
    //                     0       4       8       12      16      20
    let today = day(kyiv(0), queue: q, "................xxxx........????xx..............")
    let snap = Snapshot(fetchedAt: kyiv(6), queues: queues, days: [today])
    let plan = NotificationPlanner.plan(snapshot: snap, watches: [watch()], now: kyiv(6))

    try #require(plan.map(\.kind) == [.dailySummary, .upcomingOff, .upcomingOn, .upcomingOff, .upcomingOff, .upcomingOn])
    #expect(plan[0].fireDate == kyiv(7))
    #expect(plan[0].body == "Черга 3.1: відключення 08:00–10:00, 16:00–17:00; можливе 14:00–16:00")

    #expect(plan[1].fireDate == kyiv(7, 30))
    #expect(plan[1].title == "Через 30 хв відключення")
    #expect(plan[1].body == "Черга 3.1: 08:00–10:00")

    #expect(plan[2].fireDate == kyiv(9, 30))
    #expect(plan[2].title == "Через 30 хв увімкнення")
    #expect(plan[2].body == "Черга 3.1: світло з 10:00 до 14:00")

    #expect(plan[3].title == "Через 30 хв можливе відключення")
    #expect(plan[3].body == "Черга 3.1: 14:00–16:00")

    // 16:00 possible → outage confirmed: a separate warning.
    #expect(plan[4].fireDate == kyiv(15, 30))
    #expect(plan[4].title == "Через 30 хв відключення")
    #expect(plan[4].body == "Черга 3.1: 16:00–17:00")

    // Power on at 17:00 until the end of the known schedule.
    #expect(plan[5].fireDate == kyiv(16, 30))
    #expect(plan[5].body == "Черга 3.1: світло з 17:00")
}

@Test func plannerRespectsSettingsAndPast() throws {
    let today = day(kyiv(0), queue: q, "................xxxx............................")
    let snap = Snapshot(fetchedAt: kyiv(8), queues: queues, days: [today])
    let plan = NotificationPlanner.plan(
        snapshot: snap,
        watches: [watch { $0.upcomingOn = false; $0.leadMinutes = 15 }],
        now: kyiv(7, 40))
    // The summary at 07:00 passed. Power-on warnings are off.
    try #require(plan.count == 1)
    #expect(plan[0].kind == .upcomingOff)
    #expect(plan[0].fireDate == kyiv(7, 45))

    // If the warning time passed, we do not schedule the notification.
    let late = NotificationPlanner.plan(snapshot: snap, watches: [watch { $0.leadMinutes = 15 }], now: kyiv(7, 50))
    #expect(late.map(\.kind) == [.upcomingOn])
}

@Test func plannerUsesLeadMinutes() {
    let today = day(kyiv(0), queue: q, "................xxxx............................")
    let snap = Snapshot(fetchedAt: kyiv(6), queues: queues, days: [today])
    let plan = NotificationPlanner.plan(
        snapshot: snap, watches: [watch { $0.dailySummary = false; $0.leadMinutes = 15 }], now: kyiv(6))
    #expect(plan.first?.fireDate == kyiv(7, 45))
    #expect(plan.first?.title == "Через 15 хв відключення")
}

@Test func plannerOnRealFixture() throws {
    let snap = try fixtureSnapshot(now: kyiv(0, day: 29))
    let plan = NotificationPlanner.plan(snapshot: snap, watches: snap.gpvQueues.map { QueueWatch(queueId: $0.id) }, now: kyiv(0))
    #expect(!plan.isEmpty)
    #expect(plan.count <= NotificationPlanner.maxPending)
    #expect(Set(plan.map(\.id)).count == plan.count)
}

// MARK: - Settings

@Test func notificationSettingsDecodeWithMissingFields() throws {
    let w = try JSONDecoder().decode(QueueWatch.self, from: Data(#"{"queueId":19,"notifications":{"leadMinutes":10}}"#.utf8))
    #expect(w.queueId == 19)
    #expect(w.notifications.leadMinutes == 10)
    #expect(w.notifications.dailySummary == true)
}

@Test func mergesWidgetsWithSameQueue() {
    let a = watch { $0.dailySummary = true; $0.summaryHour = 8; $0.upcomingOn = false; $0.leadMinutes = 15 }
    let b = watch { $0.dailySummary = true; $0.summaryHour = 6; $0.upcomingOff = false; $0.leadMinutes = 30 }
    let other = QueueWatch(queueId: 20)
    let merged = QueueWatch.merge([a, other, b])
    #expect(merged.map(\.queueId) == [q, 20])
    let n = merged[0].notifications
    #expect(n.summaryHour == 6)
    #expect(n.upcomingOn && n.upcomingOff)
    #expect(n.leadMinutes == 30)
}

@Test func eachQueueGetsItsOwnNotifications() {
    let today = DaySchedule(dayStart: kyiv(0), cells: [
        q: day(kyiv(0), queue: q, "................xxxx............................").cells[q]!,
        20: day(kyiv(0), queue: 20, "........................xxxx....................").cells[20]!,
    ])
    let snap = Snapshot(fetchedAt: kyiv(6), queues: queues + [OutageQueue(id: 20, name: "3.2", typeId: 3)], days: [today])
    let plan = NotificationPlanner.plan(snapshot: snap, watches: [
        watch { $0.dailySummary = false; $0.upcomingOn = false },
        QueueWatch(queueId: 20, notifications: { var n = NotificationSettings(); n.upcomingOff = false; n.upcomingOn = false; return n }()),
    ], now: kyiv(6))
    #expect(plan.map(\.body) == [
        "Черга 3.2: відключення 12:00–14:00", // summary for 3.2 at 07:00
        "Черга 3.1: 08:00–10:00",            // warning for 3.1 at 07:30
    ])
}

@Test func storeRoundTrip() throws {
    let dir = FileManager.default.temporaryDirectory.appending(path: "ow-tests-\(UUID().uuidString)")
    let store = SharedStore(directory: dir)
    let snap = try fixtureSnapshot(now: kyiv(12))
    try store.saveSnapshot(snap)
    #expect(store.loadSnapshot() == snap)
    #expect(store.loadSubscriptions().isEmpty)
    try store.saveSubscriptions([watch()])
    #expect(store.loadSubscriptions() == [watch()])
}

// MARK: - Air alerts

@Test func bundledLocationsHaveHierarchy() throws {
    let l = AlertLocations.bundled
    #expect(l.all.count > 1_600)
    #expect(l.chain(926).map(\.uid) == [926, 98, 17])
    #expect(l[926]?.shortName == "м. Миколаїв")
    // The raions of Volyn belong to the Volyn oblast, not to Crimea (an order error in the table).
    #expect(l.chain(39).map(\.uid) == [39, 8])
    #expect(l.chain(31).map(\.uid) == [31])
    #expect(l[1293]?.shortName == "м. Харків")
}

@Test func searchPrefersCities() {
    let r = AlertLocations.bundled.search("миколаїв")
    #expect(r.first?.uid == 926)
}

@Test func matchesGeocoderNames() {
    let l = AlertLocations.bundled
    #expect(l.match(oblast: "Миколаївська область", locality: "Миколаїв", raion: nil)?.uid == 926)
    #expect(l.match(oblast: "Миколаївська область", locality: "Неіснуюче", raion: "Миколаївський район")?.uid == 98)
    #expect(l.match(oblast: "Миколаївська область", locality: nil, raion: nil)?.uid == 17)
    #expect(l.match(oblast: nil, locality: "Київ", raion: nil)?.uid == 31)
    #expect(l.match(oblast: "Mykolaiv Oblast", locality: "Mykolaiv", raion: nil) == nil)
}

@Test func alertStatusUsesWholeChain() throws {
    let json = #"""
    {"alerts":[
      {"id":1,"location_title":"Миколаївська область","location_type":"oblast","location_uid":"17","started_at":"2026-11-29T10:00:00.000Z","finished_at":null,"alert_type":"air_raid","alert_level":"yellow","threats":[{"threat_type":"drones","level":"yellow","started_at":"2026-11-29T10:00:00.681Z","source_message":"Дронова загроза"}]},
      {"id":2,"location_title":"Миколаївський район","location_type":"raion","location_uid":"98","started_at":"2026-11-29T10:05:00.000Z","finished_at":null,"alert_type":"air_raid","alert_level":"red"},
      {"id":3,"location_title":"Одеська область","location_type":"oblast","location_uid":"18","started_at":"2026-11-29T09:00:00.000Z","finished_at":null,"alert_type":"air_raid","alert_level":"red"},
      {"id":4,"location_title":"Миколаївська область","location_type":"oblast","location_uid":"17","started_at":"2026-11-29T08:00:00.000Z","finished_at":null,"alert_type":"artillery_shelling"}
    ]}
    """#
    let alerts = try APIDate.decoder.decode(ActiveAlertsResponse.self, from: Data(json.utf8)).alerts
    let s = AirAlertStatus.compute(alerts: alerts, locationUID: 926, locations: .bundled)
    #expect(s.level == .red)
    #expect(s.declaredFor == ["Миколаївська область", "Миколаївський район"])
    #expect(s.startedAt == APIDate.parse("2026-11-29T10:00:00.000Z"))
    #expect(s.threats.map(\.title) == ["Дрони"])
    // A different hromada of the oblast: only the oblast alert (yellow).
    #expect(AirAlertStatus.compute(alerts: alerts, locationUID: 907, locations: .bundled).level == .yellow)
    // Kyiv: nothing.
    #expect(AirAlertStatus.compute(alerts: alerts, locationUID: 31, locations: .bundled) == .clear)
}

@Test func citiesWithSeparateAlertsIgnoreOblastAlerts() throws {
    let l = AlertLocations.bundled
    #expect(l[1293]?.declaredSeparately == true)   // Kharkiv city
    #expect(l[564]?.declaredSeparately == true)    // Zaporizhzhia city
    #expect(l[926]?.declaredSeparately == false)   // Mykolaiv city
    let json = #"""
    {"alerts":[{"id":1,"location_title":"Харківська область","location_type":"oblast","location_uid":"22","started_at":"2026-11-29T10:00:00.000Z","finished_at":null,"alert_type":"air_raid","alert_level":"red"}]}
    """#
    let alerts = try APIDate.decoder.decode(ActiveAlertsResponse.self, from: Data(json.utf8)).alerts
    // An alert in the city itself does not apply. The oblast alert is only "possible".
    #expect(AirAlertStatus.compute(alerts: alerts, locationUID: 1293, locations: l).level == .none)
    // Kharkiv raion: the oblast alert applies.
    #expect(AirAlertStatus.compute(alerts: alerts, locationUID: 124, locations: l).level == .red)
}

@Test func levelTitlesFollowResolution1092() {
    #expect(AirAlertLevel.yellow.title == "Повітряна тривога · жовтий рівень")
    #expect(AirAlertLevel.yellow.meaning == "дронова загроза")
    #expect(AirAlertLevel.red.title == "Повітряна тривога · червоний рівень")
}

@Test func alertWithoutLevelIsYellow() throws {
    let json = #"""
    {"alerts":[{"id":1,"location_title":"Миколаївська область","location_uid":"17","started_at":"2026-11-29T10:00:00.000Z","finished_at":null,"alert_type":"air_raid"}]}
    """#
    let alerts = try APIDate.decoder.decode(ActiveAlertsResponse.self, from: Data(json.utf8)).alerts
    #expect(AirAlertStatus.compute(alerts: alerts, locationUID: 926, locations: .bundled).level == .yellow)
}

@Test func pickerListsByOblast() {
    let l = AlertLocations.bundled
    #expect(l.oblasts.count == 27)
    #expect(l.oblasts.contains { $0.uid == 31 })
    let mk = l.hromadas(inOblast: 17)
    #expect(mk.contains { $0.uid == 926 })
    #expect(mk.allSatisfy { l.oblast(of: $0.uid)?.uid == 17 })
    #expect(l.hromadas(inOblast: 31).isEmpty)
    #expect(l.oblast(of: 926)?.uid == 17)
}

// MARK: - Air alert events

func alertsJSON(_ items: [(uid: Int, title: String, level: String)]) throws -> [AirAlertDTO] {
    let body = items.enumerated().map { i, a in
        #"{"id":\#(i),"location_title":"\#(a.title)","location_uid":"\#(a.uid)","started_at":"2026-11-29T10:00:00.000Z","finished_at":null,"alert_type":"air_raid","alert_level":"\#(a.level)"}"#
    }.joined(separator: ",")
    return try APIDate.decoder.decode(ActiveAlertsResponse.self, from: Data(#"{"alerts":[\#(body)]}"#.utf8)).alerts
}

@Test func nearbyAlertInOblastIsPotential() throws {
    let l = AlertLocations.bundled
    // Bashtanka raion (96) of the Mykolaiv oblast: no alert in Mykolaiv (926), but there is an alert in the oblast.
    let alerts = try alertsJSON([(96, "Баштанський район", "yellow"), (18, "Одеська область", "red")])
    let s = AirAlertStatus.compute(alerts: alerts, locationUID: 926, locations: l)
    #expect(s.level == .none)
    #expect(s.isPotential)
    #expect(s.nearbyLevel == .yellow)
    #expect(s.nearbyFor == ["Баштанський район"])
}

@Test func separateCityTreatsOblastAlertAsPotential() throws {
    let alerts = try alertsJSON([(22, "Харківська область", "red")])
    let s = AirAlertStatus.compute(alerts: alerts, locationUID: 1293, locations: .bundled)
    #expect(s.level == .none)
    #expect(s.nearbyLevel == .red)
}

@Test func kyivPotentialComesFromKyivOblast() throws {
    let alerts = try alertsJSON([(14, "Київська область", "yellow")])
    let s = AirAlertStatus.compute(alerts: alerts, locationUID: 31, locations: .bundled)
    #expect(s.level == .none)
    #expect(s.nearbyLevel == .yellow)
}

@Test func alertEventsSequence() {
    let start = kyiv(10)
    let none = AirAlertStatus.clear
    let potential = AirAlertStatus(level: .none, startedAt: nil, declaredFor: [], threats: [], nearbyLevel: .yellow, nearbyFor: ["Баштанський район"])
    let yellow = AirAlertStatus(level: .yellow, startedAt: start, declaredFor: ["Миколаївський район"], threats: [])
    let red = AirAlertStatus(level: .red, startedAt: start, declaredFor: ["Миколаївська область"], threats: [])

    #expect(AirAlertEvents.diff(old: nil, new: red, now: start).isEmpty)
    #expect(AirAlertEvents.diff(old: none, new: potential, now: start) == [.potential(.yellow)])
    #expect(AirAlertEvents.diff(old: potential, new: potential, now: start).isEmpty)
    #expect(AirAlertEvents.diff(old: potential, new: yellow, now: start) == [.started(.yellow)])
    #expect(AirAlertEvents.diff(old: yellow, new: red, now: start) == [.escalated])
    #expect(AirAlertEvents.diff(old: red, new: yellow, now: start).isEmpty)
    #expect(AirAlertEvents.diff(old: red, new: potential, now: kyiv(11, 15)) == [.ended(duration: 75 * 60)])
}

@Test func alertNotificationTexts() {
    var settings = AlertNotifications()
    let red = AirAlertStatus(level: .red, startedAt: kyiv(10, 5), declaredFor: ["Миколаївська область"], threats: [])
    let n = AirAlertEvents.notifications(for: [.started(.red), .ended(duration: 75 * 60)], status: red,
                                         locationName: "м. Миколаїв", settings: settings, now: kyiv(11, 20))
    #expect(n.map(\.title) == ["Повітряна тривога · червоний рівень", "Відбій повітряної тривоги"])
    #expect(n[0].body == "м. Миколаїв · з 10:05")
    #expect(n[1].body == "м. Миколаїв: відбій о 11:20. Тривога тривала 1 год 15 хв.")
    settings.notifyAllClear = false
    #expect(AirAlertEvents.notifications(for: [.ended(duration: nil)], status: .clear, locationName: "x",
                                         settings: settings, now: kyiv(11)).isEmpty)
    #expect(AirAlertEvents.formatDuration(25 * 60) == "25 хв")
    #expect(AirAlertEvents.formatDuration(2 * 3600) == "2 год")
}

// MARK: - Stats

@Test func outageDayStats() {
    //                     0       4       8       12      16      20
    let d = day(kyiv(0), queue: q, "................xxxx????....xxxxxxxxxxxx........")
    let s = OutageDayStats(day: d, queue: q)
    #expect(s.offMinutes == 16 * 30)
    #expect(s.onMinutes == 32 * 30)        // green + yellow
    #expect(s.longestOffMinutes == 12 * 30)  // 14:00–20:00
    #expect(formatMinutes(s.longestOffMinutes) == "6 год")
}

@Test func alertStatsMergeOverlapsAndLevels() throws {
    let json = #"""
    {"alerts":[
     {"id":1,"location_title":"Миколаївська область","location_uid":"17","started_at":"2026-11-29T08:00:00.000Z","finished_at":"2026-11-29T09:00:00.000Z","alert_type":"air_raid","alert_level":"red",
      "alert_level_history":[{"level":"yellow","started_at":"2026-11-29T08:00:00.000Z","finished_at":"2026-11-29T08:30:00.000Z"},{"level":"red","started_at":"2026-11-29T08:30:00.000Z","finished_at":"2026-11-29T09:00:00.000Z"}]},
     {"id":2,"location_title":"Миколаївський район","location_uid":"98","started_at":"2026-11-29T08:45:00.000Z","finished_at":"2026-11-29T09:15:00.000Z","alert_type":"air_raid","alert_level":"yellow"},
     {"id":3,"location_title":"Миколаївська область","location_uid":"17","started_at":"2026-11-29T12:00:00.000Z","finished_at":"2026-11-29T12:20:00.000Z","alert_type":"air_raid","alert_level":"yellow"},
     {"id":4,"location_title":"Одеська область","location_uid":"18","started_at":"2026-11-29T05:00:00.000Z","finished_at":"2026-11-29T15:00:00.000Z","alert_type":"air_raid","alert_level":"red"},
     {"id":5,"location_title":"Миколаївська область","location_uid":"17","started_at":"2026-11-29T13:00:00.000Z","finished_at":null,"alert_type":"air_raid","alert_level":"yellow"}
    ]}
    """#
    let alerts = try APIDate.decoder.decode(ActiveAlertsResponse.self, from: Data(json.utf8)).alerts
    let segs = AirAlertHistory.segments(from: alerts, locationUID: 926, locations: .bundled)
    #expect(Set(segs.map(\.alertID)) == [1, 2, 3, 5])   // Odesa is not included
    let from = APIDate.parse("2026-11-28T22:00:00.000Z")!
    let to = APIDate.parse("2026-11-29T13:30:00.000Z")!     // alert 5 continues for 30 min
    let st = AirAlertStats.compute(segments: segs, from: from, to: to)
    #expect(st.totalSeconds == (75 + 20 + 30) * 60)      // 08:00–09:15, 12:00–12:20, 13:00–13:30
    #expect(st.redSeconds == 30 * 60)
    #expect(st.yellowSeconds == 95 * 60)
    #expect(st.redCount == 1 && st.yellowCount == 2)
    #expect(st.longestSeconds == 75 * 60)
}

@Test func alertStatsClipToPeriod() {
    let seg = AlertSegment(start: kyiv(23, day: 28), end: kyiv(1), level: .red, alertID: 1)
    let st = AirAlertStats.compute(segments: [seg], from: kyiv(0), to: kyiv(12))
    #expect(st.totalSeconds == 3_600)
    #expect(st.redCount == 1)
}

@Test func decodesNumericUIDsFromRealAPI() throws {
    // Real response: location_oblast_uid is a number (the documentation shows a string).
    let json = #"{"alerts":[{"id":7,"location_title":"Миколаївський район","location_type":"raion","location_uid":"98","location_oblast":"Миколаївська область","location_oblast_uid":17,"started_at":"2026-11-29T10:00:00.000Z","finished_at":null,"alert_type":"air_raid","alert_level":"yellow"},{"id":8,"location_uid":926,"location_oblast_uid":"17","started_at":"2026-11-29T10:00:00.000Z","alert_type":"air_raid"}]}"#
    let alerts = try APIDate.decoder.decode(ActiveAlertsResponse.self, from: Data(json.utf8)).alerts
    #expect(alerts.map(\.uid) == [98, 926])
    #expect(alerts.map(\.locationOblastUID) == ["17", "17"])
}

@Test func cityAlertUIDsFromRealAPIMapToHromada() throws {
    // From the real history: "м. Миколаїв" has UID 5926, "м. Очаків" has 5931 (not in the documentation table).
    let json = #"{"alerts":[{"id":1,"location_title":"м. Миколаїв","location_type":"city","location_uid":"5926","location_oblast_uid":17,"started_at":"2026-11-29T10:00:00.000Z","finished_at":null,"alert_type":"air_raid","alert_level":"red"},{"id":2,"location_title":"м. Очаків","location_type":"city","location_uid":"5931","location_oblast_uid":17,"started_at":"2026-11-29T10:00:00.000Z","finished_at":null,"alert_type":"air_raid","alert_level":"yellow"}]}"#
    let alerts = try APIDate.decoder.decode(ActiveAlertsResponse.self, from: Data(json.utf8)).alerts
    let l = AlertLocations.bundled
    #expect(alerts.map { l.tableUID(for: $0) } == [926, 931])
    let s = AirAlertStatus.compute(alerts: alerts, locationUID: 926, locations: l)
    #expect(s.level == .red)
    #expect(s.nearbyFor == ["м. Очаків"])
    // Kyiv (type city, UID 31 in the table) does not change.
    let kyiv = try APIDate.decoder.decode(ActiveAlertsResponse.self, from: Data(#"{"alerts":[{"id":3,"location_title":"м. Київ","location_type":"city","location_uid":"31","started_at":"2026-11-29T10:00:00.000Z","alert_type":"air_raid","alert_level":"red"}]}"#.utf8)).alerts
    #expect(l.tableUID(for: kyiv[0]) == 31)
}

// MARK: - UP NEXT (cases from Figma "Medium · states")

/// A 48-character pattern from intervals: 'x' = outage, '?' = possible.
static func pattern(_ runs: [(Int, Int, Character)]) -> String {
    var a = Array(repeating: Character("."), count: 48)
    for (s, e, c) in runs { for i in s..<e { a[i] = c } }
    return String(a)
}
static let BASE: [(Int, Int, Character)] = [(16, 20, "x"), (20, 24, "?")]   // 8–10 AM outage, 10 AM–12 PM possible
static let TOMORROW = pattern([(10, 16, "x"), (22, 26, "?"), (36, 42, "x")])  // 3 outages tomorrow

func snap(today runs: [(Int, Int, Character)], tomorrow: String? = nil) -> Snapshot {
    var days = [day(kyiv(0), queue: q, Self.pattern(runs))]
    if let tomorrow { days.append(day(kyiv(0, day: 30), queue: q, tomorrow)) }
    return Snapshot(fetchedAt: kyiv(15), queues: queues, days: days)
}

@Test func widgetTextFormats() {
    L10n.preferences = Preferences(language: .en, timeFormat: .h12)
    #expect(WidgetText.range(38, 46) == "7–11 PM")
    #expect(WidgetText.range(46, 48) == "11 PM–12 AM")
    #expect(WidgetText.range(43, 44) == "9:30–10 PM")
    #expect(WidgetText.range(20, 24) == "10 AM–12 PM")
    #expect(WidgetText.until(38) == "Until 7 PM")
    #expect(WidgetText.until(48) == "Until 12 AM")
    #expect(WidgetText.duration(slots: 8) == "4h")
    #expect(WidgetText.duration(slots: 5) == "2h 30m")
    #expect(WidgetText.duration(slots: 1) == "30m")
}

@Test func upNextCases() throws {
    L10n.preferences = Preferences(language: .en, timeFormat: .h12)
    let now = kyiv(15)
    // 1 · nothing left, tomorrow not published
    #expect(UpNext.build(snapshot: snap(today: Self.BASE), queue: q, now: now) == .nothingLeft(tomorrowPublished: false))
    // 2 · one up next
    let c2 = try #require(UpNext.build(snapshot: snap(today: Self.BASE + [(38, 46, "x")]), queue: q, now: now))
    #expect(c2.events.map(\.title) == ["Power Outage · 4h"])
    #expect(c2.events.map(\.time) == ["7–11 PM"])
    #expect(c2.summary == nil && !c2.compact)
    // 3 · two up next
    let c3 = try #require(UpNext.build(snapshot: snap(today: Self.BASE + [(38, 44, "x"), (44, 48, "?")]), queue: q, now: now))
    #expect(c3.events.map(\.title) == ["Power Outage · 3h", "Possible Outage · 2h"])
    #expect(c3.summary == nil && !c3.compact)
    // 4 · more than two
    let s4 = snap(today: Self.BASE + [(34, 36, "?"), (38, 42, "x"), (44, 48, "x")])
    let c4 = try #require(UpNext.build(snapshot: s4, queue: q, now: now))
    #expect(c4.events.count == 2 && c4.compact)
    #expect(c4.summary == "1 more event")
    #expect(UpNext.summaryState(snapshot: s4, queue: q, now: now, upNext: c4) == .off)
    // 5 · nothing left today, tomorrow published
    let c5 = try #require(UpNext.build(snapshot: snap(today: Self.BASE, tomorrow: Self.TOMORROW), queue: q, now: now))
    #expect(c5 == .tomorrow([UpNextEvent(start: 10, end: 16, state: .off), UpNextEvent(start: 22, end: 26, state: .maybe)], more: 1))
    #expect(c5.events.map(\.time) == ["5–8 AM", "11 AM–1 PM"])
    #expect(c5.summary == "1 more event")
    // 6 · two up next + tomorrow
    let c6 = try #require(UpNext.build(snapshot: snap(today: Self.BASE + [(38, 44, "x"), (44, 48, "?")], tomorrow: Self.TOMORROW), queue: q, now: now))
    #expect(c6.events.count == 2 && c6.compact && c6.summary == "3 tomorrow")
    // 7 · one up next + tomorrow
    let c7 = try #require(UpNext.build(snapshot: snap(today: Self.BASE + [(38, 46, "x")], tomorrow: Self.TOMORROW), queue: q, now: now))
    #expect(c7.events.count == 1 && c7.compact && c7.summary == "3 tomorrow")
    // more than two + tomorrow
    let c8 = try #require(UpNext.build(snapshot: snap(today: Self.BASE + [(34, 36, "?"), (38, 42, "x"), (44, 48, "x")], tomorrow: Self.TOMORROW), queue: q, now: now))
    #expect(c8.summary == "1 more · 3 tomorrow")
    // tomorrow published without outages
    #expect(UpNext.build(snapshot: snap(today: Self.BASE, tomorrow: String(repeating: ".", count: 48)), queue: q, now: now) == .nothingLeft(tomorrowPublished: true))
}

@Test func upNextSkipsCurrentInterval() throws {
    L10n.preferences = Preferences(language: .en, timeFormat: .h12)
    // Now 8 PM, in the outage 7–11 PM: it is in the status block, not in UP NEXT.
    let c = try #require(UpNext.build(snapshot: snap(today: Self.BASE + [(38, 44, "x"), (46, 48, "?")]), queue: q, now: kyiv(20)))
    #expect(c.events.map(\.time) == ["11 PM–12 AM"])
}

// MARK: - GAV / SGAV notifications

@Test func emergencyStartAndEnd() {
    let gav3 = OutageQueue(id: 3, name: "3", typeId: 1)
    let sgav1 = OutageQueue(id: 11, name: "1", typeId: 2)
    let other = OutageQueue(id: 4, name: "4", typeId: 1)
    let watch = QueueWatch(queueId: q, gavQueueId: 3, sgavQueueId: 11)
    let on = { (x: OutageQueue) in OutageQueue(id: x.id, name: x.name, typeId: x.typeId, enabled: true) }

    // First start: no events.
    #expect(EmergencyEvents.diff(old: nil, new: [on(gav3)], watches: [watch]).isEmpty)
    // GAV 3 started. GAV 4 (not our queue): ignore.
    let started = EmergencyEvents.diff(old: [gav3, sgav1, other], new: [on(gav3), sgav1, on(other)], watches: [watch])
    #expect(started == [.started(on(gav3))])
    // SGAV 1 started, GAV 3 ended.
    let both = EmergencyEvents.diff(old: [on(gav3), sgav1], new: [gav3, on(sgav1)], watches: [watch])
    #expect(both == [.ended(gav3), .started(on(sgav1))])
    // Off in the settings: nothing.
    var silent = watch; silent.notifications.emergency = false
    #expect(EmergencyEvents.diff(old: [gav3], new: [on(gav3)], watches: [silent]).isEmpty)

    let n = EmergencyEvents.notifications(for: both, watches: [watch], gpvNames: { _ in "3.1" }, now: kyiv(18, 5))
    #expect(n.map(\.title) == ["ГАВ 3 скасовано", "Застосовано СГАВ 1"])
    #expect(n[0].body == "Аварійне відключення (черга 3.1) завершено о 18:05. Далі діє графік ГПВ.")
    #expect(n[1].body == "Аварійне відключення (черга 3.1). Без розкладу: діє до команди «Укренерго». З 18:05.")
}

@Test func watchDecodesWithoutEmergencyFields() throws {
    let w = try JSONDecoder().decode(QueueWatch.self, from: Data(#"{"queueId":19,"notifications":{}}"#.utf8))
    #expect(w.gavQueueId == nil && w.sgavQueueId == nil)
    #expect(w.notifications.emergency == true)
}

// MARK: - Locations

@Test func migrateSubscriptionsAndAlertCity() {
    var alerts = AirAlertSettings()
    alerts.locationUID = 926 // Mykolaiv city (Mykolaiv oblast)
    alerts.notifyPotential = false
    let places = PlaceMigration.migrate(
        subscriptions: [QueueWatch(queueId: 19, gavQueueId: 41), QueueWatch(queueId: 5)],
        alerts: alerts, locations: .bundled, queueName: { $0 == 19 ? "3.1" : "1.1" })
    #expect(places.count == 2)
    #expect(places[0].alertUID == 926 && places[0].queueId == 19 && places[0].gavQueueId == 41)
    #expect(places[0].name == "м. Миколаїв")
    #expect(places[0].alertNotifications.notifyPotential == false)
    #expect(places[1].alertUID == nil && places[1].name == "Група 1.1")

    // A city outside the Mykolaiv oblast: a separate location without queues.
    alerts.locationUID = 31 // Kyiv city
    let other = PlaceMigration.migrate(subscriptions: [QueueWatch(queueId: 19)], alerts: alerts, locations: .bundled, queueName: { _ in "3.1" })
    #expect(other.count == 2 && other[1].alertUID == 31 && other[1].queueId == nil)
    #expect(PlaceMigration.migrate(subscriptions: [], alerts: nil, locations: .bundled, queueName: { _ in "" }).isEmpty)
}

@Test func placesShareAlertTargets() {
    let a = Place(name: "Дім", alertUID: 926, alertNotifications: AlertNotifications(notifyAlert: true, notifyAllClear: false, notifyPotential: false))
    let b = Place(name: "Офіс", alertUID: 926, alertNotifications: AlertNotifications(notifyAlert: false, notifyAllClear: true, notifyPotential: false))
    let c = Place(name: "Без міста", queueId: 19)
    let targets = AlertTarget.from([a, b, c])
    #expect(targets.count == 1)
    #expect(targets[0].name == "Дім")
    #expect(targets[0].notifications == AlertNotifications(notifyAlert: true, notifyAllClear: true, notifyPotential: false))
    #expect(a.supportsOutages(.bundled))
    #expect(!Place(alertUID: 31).supportsOutages(.bundled))
    #expect(c.queueWatch?.queueId == 19 && a.queueWatch == nil)
}

@Test func preferencesSwitchLanguageAndClock() {
    defer { L10n.preferences = Preferences(language: .uk, timeFormat: .h24) }
    L10n.preferences = Preferences(language: .uk, timeFormat: .h24)
    #expect(WidgetText.range(38, 46) == "19:00–23:00")
    #expect(WidgetText.until(48) == "До 24:00")
    #expect(Kyiv.timeString(kyiv(20, 30)) == "20:30")
    #expect(WidgetText.duration(slots: 5) == "2 год 30 хв")
    L10n.preferences = Preferences(language: .en, timeFormat: .h12)
    #expect(Kyiv.timeString(kyiv(20, 30)) == "8:30 PM")
    #expect(Kyiv.timeString(kyiv(0, 5)) == "12:05 AM")
    #expect(Kyiv.slotLabel(17) == "8:30 AM")
    #expect(QueueKind.gav.title == "GAV")
    #expect(AirAlertLevel.red.title == "Air raid alert · red level")
    // Unknown system language → Ukrainian. Saved settings without fields → system values.
    #expect(try! JSONDecoder().decode(Preferences.self, from: Data("{}".utf8)) == Preferences())
}

@Test func placeAppearanceDefaultsForOldData() throws {
    let old = #"{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","name":"Дім","alertUID":926,"useCurrentLocation":false}"#
    let p = try JSONDecoder().decode(Place.self, from: Data(old.utf8))
    #expect(p.symbol == Place.defaultSymbol)
    #expect(p.color == .blue)
    var q = p
    q.symbol = "briefcase.fill"
    q.color = .orange
    let back = try JSONDecoder().decode(Place.self, from: JSONEncoder().encode(q))
    #expect(back == q)
}

@Test func englishLocationNames() {
    #expect(Transliteration.latin("Миколаїв") == "Mykolaiv")
    #expect(Transliteration.latin("Запоріжжя") == "Zaporizhzhia")
    #expect(Transliteration.latin("Згурівка") == "Zghurivka")
    #expect(Transliteration.latin("Ізюм") == "Izium")
    #expect(Transliteration.latin("Камінь-Каширська") == "Kamin-Kashyrska")
    let l = AlertLocations.bundled
    L10n.preferences = Preferences(language: .en, timeFormat: .h24)
    #expect(l[17]?.displayName == "Mykolaiv Oblast")
    #expect(l[98]?.displayName == "Mykolaivskyi Raion")
    #expect(l[926]?.displayShortName == "Mykolaiv")
    #expect(l[926]?.displayName == "Mykolaiv and Mykolaivska Hromada")
    #expect(l.displayContext(of: 926) == "Mykolaivskyi Raion, Mykolaiv Oblast")
    #expect(l[31]?.displayShortName == "Kyiv")
    L10n.preferences = Preferences(language: .uk, timeFormat: .h24)
    #expect(l[926]?.displayShortName == "м. Миколаїв")
    #expect(l[17]?.displayName == "Миколаївська область")
}

@Test func mainSwitchesTurnOffNotifications() throws {
    var outage = NotificationSettings()
    outage.enabled = false
    #expect(outage.isSilent)
    #expect(outage.effective.isSilent)
    #expect(outage.dailySummary)   // the other values stay for when the switch is on again
    var alert = AlertNotifications()
    alert.enabled = false
    #expect(alert.isSilent)
    // Old data without the switch: on.
    let old = try JSONDecoder().decode(AlertNotifications.self, from: Data(#"{"notifyAlert":true,"notifyAllClear":false,"notifyPotential":true}"#.utf8))
    #expect(old.enabled && old.notifyAlert && !old.notifyAllClear)
    let oldOutage = try JSONDecoder().decode(NotificationSettings.self, from: Data(#"{"dailySummary":false}"#.utf8))
    #expect(oldOutage.enabled && !oldOutage.dailySummary)
}

@Test func sameCityAndQueueGiveOneNotification() throws {
    var off = AlertNotifications()
    off.enabled = false
    let home = Place(name: "Дім", alertUID: 926, queueId: q)
    let office = Place(name: "Офіс", alertUID: 926, queueId: q)
    let quiet = Place(name: "Дача", alertUID: 926, alertNotifications: off)
    // One alert target for the city: one check and one notification.
    let targets = AlertTarget.from([home, office, quiet])
    #expect(targets.count == 1)
    #expect(targets[0].notifications.notifyAlert)
    // Only the location with the switch off: no alert notifications.
    #expect(AlertTarget.from([quiet])[0].notifications.isSilent)

    // One subscription for the queue: scheduled notifications do not repeat.
    let watches = QueueWatch.merge([home, office].compactMap(\.queueWatch))
    #expect(watches.count == 1)
    let pattern = String(repeating: ".", count: 16) + "xxxx" + String(repeating: ".", count: 28)
    let snap = Snapshot(fetchedAt: kyiv(6, 0), queues: [], days: [day(kyiv(0, 0), queue: q, pattern)])
    let one = NotificationPlanner.plan(snapshot: snap, watches: [home.queueWatch!], now: kyiv(6, 0))
    let both = NotificationPlanner.plan(snapshot: snap, watches: watches, now: kyiv(6, 0))
    #expect(!one.isEmpty)
    #expect(both.count == one.count)

    // Outage main switch off in one location: the other location still gets notifications.
    var mutedOffice = office
    mutedOffice.outageNotifications.enabled = false
    #expect(!QueueWatch.merge([home, mutedOffice].compactMap(\.queueWatch))[0].notifications.isSilent)
    #expect(QueueWatch.merge([mutedOffice].compactMap(\.queueWatch))[0].notifications.isSilent)
}
}
