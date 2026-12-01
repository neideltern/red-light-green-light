import OutageKit
import SwiftUI

/// The "Locations" tab: the list of the user locations. A widget shows one of them.
struct PlacesView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var alerts: AirAlertsModel
    /// The location in the edit form (new or existing).
    @State private var editing: Place?

    var body: some View {
        Form {
            Section {
                if model.places.isEmpty {
                    Text(tr("Додайте локацію: місто для тривог і групу відключень своєї адреси.", "Add a location: a city for alerts and the outage group of your address."))
                        .foregroundStyle(.secondary)
                }
                ForEach(model.places) { place in
                    PlaceRow(place: place) { editing = place }
                }
                HStack {
                    Button(tr("Додати локацію", "Add location")) { editing = Place() }
                    Spacer()
                    Link(tr("Дізнатися свою групу на off.energy.mk.ua", "Find your group on off.energy.mk.ua"), destination: URL(string: "https://off.energy.mk.ua/")!)
                }
            } header: {
                Text(tr("Локації", "Locations"))
            } footer: {
                Text(tr("Нотифікації налаштовуються для кожної локації окремо. Щоб показати локацію на робочому столі чи в центрі сповіщень, додайте віджет і в «Редагувати віджет» оберіть локацію.", "Notifications are set per location. To show a location on the desktop or in Notification Center, add a widget and pick the location in Edit Widget."))
            }
        }
        .formStyle(.grouped)
        .sheet(item: $editing) { place in
            PlaceEditor(place: place, isNew: !model.places.contains { $0.id == place.id })
        }
    }
}

private struct PlaceRow: View {
    let place: Place
    let edit: () -> Void
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var alerts: AirAlertsModel

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(place.name).font(.headline)
                    if place.useCurrentLocation {
                        Image(systemName: "location.fill").font(.caption).foregroundStyle(.secondary)
                            .help(tr("Місто визначається за геопозицією", "City follows your location"))
                    }
                }
                Text(details).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer()
            if model.locatingPlace == place.id { ProgressView().controlSize(.small) }
            if let level = place.alertUID.flatMap({ alerts.snapshots[$0]?.status.level }), level != .none {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(level == .red ? .red : .orange)
                    .help(level.title)
            }
            if place.emergencyQueueIds.contains(where: { model.snapshot?.queue(id: $0)?.enabled == true }) {
                Image(systemName: "bolt.slash.fill").foregroundStyle(.red).help(tr("Застосовано ГАВ / СГАВ", "GAV / SGAV applied"))
            }
            Button(tr("Змінити", "Edit"), action: edit)
        }
        .contentShape(Rectangle())
        .onTapGesture(count: 2, perform: edit)
    }

    private var details: String {
        var parts: [String] = []
        if let uid = place.alertUID, let loc = AlertLocations.bundled[uid] { parts.append(loc.shortName) }
        if let q = place.queueId { parts.append(tr("Група", "Group") + " " + (model.snapshot?.queueName(q) ?? "#\(q)")) }
        for id in place.emergencyQueueIds {
            if let q = model.snapshot?.queue(id: id) { parts.append(q.displayName) }
        }
        var notes: [String] = []
        if place.queueId != nil, !place.outageNotifications.isSilent { notes.append(tr("відключення", "outages")) }
        if place.alertUID != nil, !place.alertNotifications.isSilent { notes.append(tr("тривоги", "alerts")) }
        let line = parts.isEmpty ? tr("Нічого не обрано", "Nothing selected") : parts.joined(separator: " · ")
        return line + (notes.isEmpty ? tr(" · без нотифікацій", " · no notifications") : tr(" · нотифікації: ", " · notifications: ") + notes.joined(separator: ", "))
    }
}

// MARK: - Location form

/// Add and edit a location: city, outage groups, notifications. The "Save" button saves the changes.
struct PlaceEditor: View {
    @State var place: Place
    let isNew: Bool
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var pickedOblast: Int?
    @State private var locating = false
    @State private var locateError: String?
    @State private var confirmDelete = false

    private let locations = AlertLocations.bundled

    init(place: Place, isNew: Bool) {
        _place = State(initialValue: place)
        self.isNew = isNew
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    TextField(tr("Назва", "Name"), text: $place.name, prompt: Text(defaultName))
                } header: {
                    Text(isNew ? tr("Нова локація", "New location") : tr("Локація", "Location"))
                }
                citySection
                outageSection
                alertSection
            }
            .formStyle(.grouped)
            HStack {
                if !isNew {
                    Button(tr("Видалити", "Delete"), role: .destructive) { confirmDelete = true }
                }
                Spacer()
                Button(tr("Скасувати", "Cancel"), role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(tr("Зберегти", "Save"), action: save)
                    .keyboardShortcut(.defaultAction)
                    .disabled(place.alertUID == nil && place.queueId == nil)
            }
            .padding()
        }
        .frame(width: 540, height: 680)
        .confirmationDialog(tr("Видалити локацію «\(place.name)»?", "Delete location “\(place.name)”?"), isPresented: $confirmDelete) {
            Button(tr("Видалити", "Delete"), role: .destructive) {
                model.delete(place.id)
                dismiss()
            }
        } message: {
            Text(tr("Віджети з цією локацією попросять обрати іншу.", "Widgets showing this location will ask you to pick another."))
        }
    }

    private var defaultName: String {
        if let uid = place.alertUID, let loc = locations[uid] { return loc.shortName }
        if let q = place.queueId { return tr("Група", "Group") + " " + (model.snapshot?.queueName(q) ?? "\(q)") }
        return tr("Наприклад, Дім", "For example, Home")
    }

    private func save() {
        var p = place
        p.name = p.name.trimmingCharacters(in: .whitespaces)
        if p.name.isEmpty { p.name = defaultName }
        // Schedules exist only for the Mykolaiv oblast. For other cities, we do not save the queues.
        if !p.supportsOutages(locations) {
            p.queueId = nil
            p.gavQueueId = nil
            p.sgavQueueId = nil
        }
        model.save(p)
        dismiss()
    }

    // MARK: City

    private var citySection: some View {
        Section {
            Toggle(tr("Визначати за геопозицією", "Use my location"), isOn: $place.useCurrentLocation)
                .onChange(of: place.useCurrentLocation) { _, on in if on { locate() } }
            if place.useCurrentLocation {
                LabeledContent(tr("Місто / громада", "City / community")) {
                    HStack {
                        if locating { ProgressView().controlSize(.small) }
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
                    ForEach(locations.oblasts) { Text($0.name).tag(Int?.some($0.uid)) }
                }
                if let oblastUID = oblastSelection.wrappedValue, locations[oblastUID]?.type == .oblast {
                    Picker(tr("Місто / громада", "City / community"), selection: $place.alertUID) {
                        Text(tr("Оберіть", "Choose")).tag(Int?.none)
                        Text(tr("Уся область", "Whole region")).tag(Int?.some(oblastUID))
                        Divider()
                        ForEach(locations.hromadas(inOblast: oblastUID)) { Text($0.shortName).tag(Int?.some($0.uid)) }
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
                Text(loc.shortName)
                Text(locations.context(of: uid)).font(.caption).foregroundStyle(.secondary)
            }
        } else {
            Text(tr("не визначено", "not determined")).foregroundStyle(.secondary)
        }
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

    // MARK: Outages

    @ViewBuilder private var outageSection: some View {
        Section {
            if place.supportsOutages(locations) {
                Picker(tr("Група відключень (ГПВ)", "Outage group"), selection: $place.queueId) {
                    Text(tr("Не обрано", "None")).tag(Int?.none)
                    ForEach(model.snapshot?.gpvQueues ?? []) { Text($0.name).tag(Int?.some($0.id)) }
                }
                if place.queueId != nil {
                    emergencyPicker(tr("Черга ГАВ", "GAV queue"), kind: .gav, selection: $place.gavQueueId)
                    emergencyPicker(tr("Черга СГАВ", "SGAV queue"), kind: .sgav, selection: $place.sgavQueueId)
                    outageNotifications
                }
            } else {
                Text(tr("Графіки відключень є лише для Миколаївської області (off.energy.mk.ua).", "Outage schedules are only available for Mykolaiv region (off.energy.mk.ua)."))
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text(tr("Відключення світла", "Power outages"))
        } footer: {
            if place.supportsOutages(locations) {
                Text(tr("Групу ГПВ і черги ГАВ / СГАВ адреси показує off.energy.mk.ua. ГАВ і СГАВ не мають розкладу: віджет і нотифікації повідомляють лише, коли їх застосовано або скасовано.", "off.energy.mk.ua shows the group and GAV / SGAV queues for your address. GAV and SGAV (emergency outages) have no schedule: the widget and notifications only tell you when they are applied or lifted."))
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

    @ViewBuilder private var outageNotifications: some View {
        let n = $place.outageNotifications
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

    // MARK: Alerts

    @ViewBuilder private var alertSection: some View {
        if place.alertUID != nil {
            Section {
                Toggle(tr("Тривога (жовтий і червоний рівні, підвищення рівня)", "Alert (yellow and red levels, level raised)"), isOn: $place.alertNotifications.notifyAlert)
                Toggle(tr("Відбій", "All clear"), isOn: $place.alertNotifications.notifyAllClear)
                Toggle(tr("Можлива тривога: тривога в області, але не в місті", "Possible alert: alert in the region but not in the city"), isOn: $place.alertNotifications.notifyPotential)
            } header: {
                Text(tr("Повітряні тривоги", "Air raid alerts"))
            } footer: {
                Text(tr("Перевірка раз на хвилину, тож нотифікація може прийти із затримкою до хвилини. Не покладайтеся лише на неї: слухайте сирени й офіційні канали.", "Checked once a minute, so a notification can be up to a minute late. Don't rely on it alone: listen for sirens and official channels."))
            }
        }
    }
}
