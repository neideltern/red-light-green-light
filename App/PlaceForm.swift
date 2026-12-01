import OutageKit
import SwiftUI

/// The form sections of a location. The location detail and the "New location" sheet use them.

// MARK: - City

struct PlaceCitySection: View {
    @Binding var place: Place
    /// The oblast in the "Region" picker. The parent keeps it: the outage sections use it
    /// before a city is selected.
    @Binding var pickedOblast: Int?
    @EnvironmentObject private var model: AppModel
    @State private var locating = false
    @State private var locateError: String?

    private let locations = AlertLocations.bundled

    var body: some View {
        Section {
            Toggle(tr("Визначати за геопозицією", "Use my location"), isOn: $place.useCurrentLocation)
                .onChange(of: place.useCurrentLocation) { _, on in if on { locate() } }
            if place.useCurrentLocation {
                LabeledContent(tr("Місто / громада", "City / community")) {
                    HStack {
                        if locating || model.locatingPlace == place.id { ProgressView().controlSize(.small) }
                        cityLabel
                        Button(tr("Оновити", "Update"), action: locate).disabled(locating)
                    }
                }
                if let locateError {
                    Label(locateError, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                }
            } else {
                Picker(tr("Область", "Region"), selection: oblastSelection) {
                    Text(tr("Оберіть область", "Choose a region")).tag(Int?.none)
                    ForEach(sorted(locations.oblasts)) { Text($0.displayName).tag(Int?.some($0.uid)) }
                }
                if let oblastUID = oblastSelection.wrappedValue, locations[oblastUID]?.type == .oblast {
                    Picker(tr("Місто / громада", "City / community"), selection: $place.alertUID) {
                        Text(tr("Оберіть", "Choose")).tag(Int?.none)
                        Text(tr("Уся область", "Whole region")).tag(Int?.some(oblastUID))
                        Divider()
                        ForEach(sorted(locations.hromadas(inOblast: oblastUID))) { Text($0.displayShortName).tag(Int?.some($0.uid)) }
                    }
                }
            }
        } header: {
            Text(tr("Місто", "City"))
        } footer: {
            Text(tr("Для тривог. Тривога діє в місті, якщо її оголошено для громади, району чи області. Для Києва, Харкова й Запоріжжя тривоги оголошують окремо від області.", "Used for alerts. An alert applies to the city if it is declared for its community, district or region. Kyiv, Kharkiv and Zaporizhzhia declare alerts separately from their regions."))
        }
    }

    @ViewBuilder private var cityLabel: some View {
        if let uid = place.alertUID, let loc = locations[uid] {
            VStack(alignment: .trailing, spacing: 2) {
                Text(loc.displayShortName)
                Text(locations.displayContext(of: uid)).font(.caption).foregroundStyle(.secondary)
            }
        } else {
            Text(tr("не визначено", "not determined")).foregroundStyle(.secondary)
        }
    }

    /// In English, sort by the English names. In Ukrainian, keep the table order (it ignores "м. ").
    private func sorted(_ list: [AlertLocation]) -> [AlertLocation] {
        guard L10n.lang == .en else { return list }
        return list.sorted { $0.displayShortName.localizedStandardCompare($1.displayShortName) == .orderedAscending }
    }

    private func locate() {
        locating = true
        locateError = nil
        Task {
            defer { locating = false }
            do {
                place.alertUID = try await model.resolveCurrentCity().uid
            } catch {
                locateError = error.localizedDescription
            }
        }
    }

    private var oblastSelection: Binding<Int?> {
        Binding(
            get: { pickedOblast ?? place.alertUID.flatMap { locations.oblast(of: $0)?.uid } },
            set: { uid in
                pickedOblast = uid
                if place.alertUID.flatMap({ locations.oblast(of: $0)?.uid }) != uid { place.alertUID = nil }
                // Kyiv and Sevastopol have no hromadas: select them immediately.
                if let uid, locations[uid]?.type == .city { place.alertUID = uid }
            }
        )
    }
}

// MARK: - Availability
//
// One rule for all location sections (as in System Settings):
// a section is always visible. If a condition is not met, its controls are disabled and show
// the "off" value, and the section footer gives the reason in one sentence. The app does not
// replace controls with a message and does not hide a section.

/// The reason why a section is not available. `nil`: the section is available.
private enum Unavailable {
    static var oblast: String { tr("Графіки відключень є лише для Миколаївської області.", "Outage schedules exist only for the Mykolaiv oblast.") }
    static var group: String { tr("Оберіть групу відключень, щоб отримувати сповіщення.", "Select an outage group to get notifications.") }
    static var city: String { tr("Оберіть місто, щоб отримувати сповіщення про тривоги.", "Select a city to get alert notifications.") }
}

// MARK: - Outage groups

struct PlaceOutageSection: View {
    @Binding var place: Place
    let pickedOblast: Int?
    @EnvironmentObject private var model: AppModel

    private var available: Bool { place.outagesAvailable(pickedOblast: pickedOblast) }

    var body: some View {
        Section {
            Picker(tr("Група відключень (ГПВ)", "Outage group"), selection: available ? $place.queueId : .constant(nil)) {
                Text(tr("Не обрано", "None")).tag(Int?.none)
                ForEach(model.snapshot?.gpvQueues ?? []) { Text($0.name).tag(Int?.some($0.id)) }
            }
            .disabled(!available)
            if available, place.queueId != nil {
                emergencyPicker(tr("Черга ГАВ", "GAV queue"), kind: .gav, selection: $place.gavQueueId)
                emergencyPicker(tr("Черга СГАВ", "SGAV queue"), kind: .sgav, selection: $place.sgavQueueId)
            }
        } header: {
            Text(tr("Відключення світла", "Power outages"))
        } footer: {
            if available {
                HStack(spacing: 4) {
                    Text(tr("Групу і черги ГАВ / СГАВ адреси показує сайт.", "The site shows the group and GAV / SGAV queues for your address."))
                    Link("off.energy.mk.ua", destination: URL(string: "https://off.energy.mk.ua/")!)
                }
            } else {
                Text(Unavailable.oblast)
            }
        }
    }

    private func emergencyPicker(_ title: String, kind: QueueKind, selection: Binding<Int?>) -> some View {
        Picker(title, selection: selection) {
            Text(tr("Не обрано", "None")).tag(Int?.none)
            ForEach((model.snapshot?.queues ?? []).filter { $0.kind == kind && !$0.deleted }) {
                Text($0.name).tag(Int?.some($0.id))
            }
        }
    }
}

// MARK: - Outage notifications

struct PlaceOutageNotificationsSection: View {
    @Binding var place: Place
    let pickedOblast: Int?

    private var reason: String? {
        if !place.outagesAvailable(pickedOblast: pickedOblast) { return Unavailable.oblast }
        if place.queueId == nil { return Unavailable.group }
        return nil
    }

    var body: some View {
        let n = $place.outageNotifications
        Section {
            Toggle(tr("Отримувати сповіщення про графіки", "Get Schedule Notifications"), isOn: reason == nil ? n.enabled : .constant(false))
                .disabled(reason != nil)
            if reason == nil, place.outageNotifications.enabled {
                Toggle(tr("Саммарі на початок дня", "Morning summary"), isOn: n.dailySummary)
                if place.outageNotifications.dailySummary {
                    DatePicker(tr("Час саммарі", "Summary time"), selection: summaryTime, displayedComponents: .hourAndMinute)
                }
                Toggle(tr("Графік змінено", "Schedule changed"), isOn: n.scheduleChanged)
                Toggle(tr("Додано графік на завтра", "Tomorrow's schedule added"), isOn: n.dayAdded)
                Toggle(tr("Попередження про відключення", "Outage warning"), isOn: n.upcomingOff)
                Toggle(tr("Попередження про включення", "Power back warning"), isOn: n.upcomingOn)
                if place.outageNotifications.upcomingOff || place.outageNotifications.upcomingOn {
                    Picker(tr("Попереджати за", "Warn ahead"), selection: n.leadMinutes) {
                        ForEach([10, 15, 30, 60], id: \.self) { Text(tr("\($0) хв", "\($0) min")).tag($0) }
                    }
                }
                Toggle(tr("Відключення скасовано", "Outages cancelled"), isOn: n.cancelled)
                Toggle(tr("ГАВ / СГАВ: запровадження і скасування", "GAV / SGAV applied and lifted"), isOn: n.emergency)
                    .disabled(place.emergencyQueueIds.isEmpty)
            }
        } header: {
            Text(tr("Сповіщення про відключення", "Outage notifications"))
        } footer: {
            if let reason { Text(reason) }
        }
    }

    private var summaryTime: Binding<Date> {
        Binding(
            get: {
                let n = place.outageNotifications
                return Calendar.current.date(bySettingHour: n.summaryHour, minute: n.summaryMinute, second: 0, of: .now) ?? .now
            },
            set: { date in
                let c = Calendar.current.dateComponents([.hour, .minute], from: date)
                place.outageNotifications.summaryHour = c.hour ?? 7
                place.outageNotifications.summaryMinute = c.minute ?? 0
            }
        )
    }
}

// MARK: - Alert notifications

struct PlaceAlertSection: View {
    @Binding var place: Place

    private var reason: String? { place.alertUID == nil ? Unavailable.city : nil }

    var body: some View {
        let n = $place.alertNotifications
        Section {
            Toggle(tr("Отримувати сповіщення про тривоги", "Get Alert Notifications"), isOn: reason == nil ? n.enabled : .constant(false))
                .disabled(reason != nil)
            if reason == nil, place.alertNotifications.enabled {
                Toggle(tr("Тривога (жовтий і червоний рівні, підвищення рівня)", "Alert (yellow and red levels, level raised)"), isOn: n.notifyAlert)
                Toggle(tr("Відбій", "All clear"), isOn: n.notifyAllClear)
                Toggle(tr("Можлива тривога: тривога в області, але не в місті", "Possible alert: alert in the region but not in the city"), isOn: n.notifyPotential)
            }
        } header: {
            Text(tr("Сповіщення про тривоги", "Alert notifications"))
        } footer: {
            if let reason {
                Text(reason)
            } else {
                Text(tr("Перевірка раз на хвилину, тож нотифікація може прийти із затримкою до хвилини. Не покладайтеся лише на неї: слухайте сирени й офіційні канали. Якщо кілька локацій мають одне місто, сповіщення приходить один раз.", "Checked once a minute, so a notification can be up to a minute late. Don't rely on it alone: listen for sirens and official channels. If more than one location has the same city, the notification comes one time."))
            }
        }
    }
}

// MARK: - Default name

extension Place {
    /// Are outage schedules available for what the form shows now. Before a city is selected,
    /// the oblast in the "Region" picker decides. Schedules exist only for the Mykolaiv oblast.
    func outagesAvailable(pickedOblast: Int?) -> Bool {
        if !useCurrentLocation, alertUID == nil, let pickedOblast {
            return pickedOblast == Place.outageOblastUID
        }
        return supportsOutages(.bundled)
    }

    /// The location as the form shows it: without the outage queues if schedules are not available.
    /// The form does not show these queues, so it must not save them.
    func withoutHiddenQueues(pickedOblast: Int?) -> Place {
        guard !outagesAvailable(pickedOblast: pickedOblast) else { return self }
        var p = self
        p.queueId = nil
        p.gavQueueId = nil
        p.sgavQueueId = nil
        return p
    }

    /// The name to use if the user did not enter one: the city, the group or a hint.
    func defaultName(_ snapshot: Snapshot?) -> String {
        if let uid = alertUID, let loc = AlertLocations.bundled[uid] { return loc.displayShortName }
        if let q = queueId { return tr("Група", "Group") + " " + (snapshot?.queueName(q) ?? "\(q)") }
        return tr("Наприклад, Дім", "For example, Home")
    }
}
