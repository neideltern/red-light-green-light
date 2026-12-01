import OutageKit
import SwiftUI

/// An item in the sidebar.
enum SidebarItem: Hashable {
    case place(UUID)
    case general
    case dataSources
    #if DEBUG
    case tests
    #endif
}

/// The root of the app window. It keeps the selection.
struct MainWindowRoot: View {
    @EnvironmentObject private var model: AppModel
    @State private var selection: SidebarItem?

    var body: some View {
        MainView(selection: $selection)
            .frame(minWidth: 760, minHeight: 540)
            // Date and time controls use the app language and time format, not the system locale.
            .environment(\.locale, L10n.locale)
            .onAppear {
                if selection == nil { selection = model.places.first.map { .place($0.id) } ?? .general }
            }
    }
}

/// The app window: a sidebar with location tiles and settings, as in Passwords.
struct MainView: View {
    @Binding var selection: SidebarItem?
    @EnvironmentObject private var model: AppModel
    @State private var addingPlace = false
    /// The window content height: the "New Location" sheet must fit in the window.
    @State private var windowHeight: CGFloat = 640

    var body: some View {
        NavigationSplitView {
            Sidebar(selection: $selection, addingPlace: $addingPlace)
                .navigationSplitViewColumnWidth(min: 230, ideal: 260, max: 340)
        } detail: {
            // A language change builds only the detail again, so that all its texts change.
            // The sidebar stays: it observes the model and shows the new texts itself.
            detail.id(model.preferences)
        }
        .background {
            GeometryReader { g in
                Color.clear
                    .onAppear { windowHeight = g.size.height }
                    .onChange(of: g.size.height) { _, h in windowHeight = h }
            }
        }
        .sheet(isPresented: $addingPlace) {
            NewPlaceSheet(maxHeight: windowHeight) { place in selection = .place(place.id) }
        }
        // The selected location is deleted: select the first location or the general settings.
        .onChange(of: model.places.map(\.id)) { _, ids in
            if case .place(let id) = selection, !ids.contains(id) {
                selection = ids.first.map { .place($0) } ?? .general
            }
        }
    }

    @ViewBuilder private var detail: some View {
        switch selection {
        case .place(let id):
            if let place = model.places.first(where: { $0.id == id }) {
                PlaceDetailView(place: place).id(place.id)
            } else {
                noPlace
            }
        case .general:
            GeneralSettingsView()
        case .dataSources:
            DataSourcesView()
        #if DEBUG
        case .tests:
            TestScenariosView().navigationTitle(tr("Тести", "Tests"))
        #endif
        case nil:
            noPlace
        }
    }

    private var noPlace: some View {
        ContentUnavailableView {
            Label(tr("Немає локацій", "No Locations"), systemImage: "mappin.and.ellipse")
        } description: {
            Text(tr("Додайте локацію: місто для тривог і групу відключень своєї адреси.", "Add a location: a city for alerts and the outage group of your address."))
        } actions: {
            Button(tr("Додати локацію", "Add Location")) { addingPlace = true }
                .buttonStyle(.borderedProminent)
        }
    }
}

// MARK: - Sidebar

private struct Sidebar: View {
    @Binding var selection: SidebarItem?
    @Binding var addingPlace: Bool
    @EnvironmentObject private var model: AppModel

    private let columns = [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)]

    var body: some View {
        List(selection: $selection) {
            Section {
                LazyVGrid(columns: columns, spacing: 8) {
                    ForEach(model.places) { place in
                        PlaceTile(place: place, isSelected: selection == .place(place.id)) {
                            selection = .place(place.id)
                        }
                        .contextMenu {
                            Button(tr("Видалити", "Delete"), role: .destructive) { model.delete(place.id) }
                        }
                    }
                    if model.places.isEmpty {
                        AddPlaceTile { addingPlace = true }
                    }
                }
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 8, trailing: 0))
                .selectionDisabled()
            }

            Section(tr("Налаштування", "Settings")) {
                SettingsRow(title: tr("Загальні", "General"), symbol: "gearshape.fill", color: .gray)
                    .tag(SidebarItem.general)
                SettingsRow(title: tr("Джерела даних", "Data Sources"), symbol: "antenna.radiowaves.left.and.right", color: .blue)
                    .tag(SidebarItem.dataSources)
                #if DEBUG
                SettingsRow(title: tr("Тести", "Tests"), symbol: "testtube.2", color: .purple)
                    .tag(SidebarItem.tests)
                #endif
            }
        }
        .listStyle(.sidebar)
        .toolbar {
            // Push the "+" button to the right edge of the sidebar header.
            if #available(macOS 26.0, *) {
                ToolbarSpacer(.flexible)
            }
            ToolbarItem {
                Button { addingPlace = true } label: {
                    Label(tr("Додати локацію", "Add Location"), systemImage: "plus")
                }
                .help(tr("Додати локацію", "Add Location"))
            }
        }
    }
}

/// A location tile, as a category tile in Passwords: the icon, the status and the name.
private struct PlaceTile: View {
    let place: Place
    let isSelected: Bool
    let action: () -> Void
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var alerts: AirAlertsModel

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top) {
                    icon
                    Spacer(minLength: 4)
                    status
                }
                Text(place.name)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .foregroundStyle(isSelected ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
            .background {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isSelected ? AnyShapeStyle(place.color.color.gradient) : AnyShapeStyle(.fill.tertiary))
            }
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(place.name)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder private var icon: some View {
        if isSelected {
            Image(systemName: place.symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(place.color.color)
                .frame(width: 26, height: 26)
                .background(.white, in: Circle())
        } else {
            PlaceIcon(symbol: place.symbol, color: place.color, size: 26)
        }
    }

    /// The current status: an alert in the city or an emergency outage. The symbol and the help text show it, not only the color.
    @ViewBuilder private var status: some View {
        let level = place.alertUID.flatMap { alerts.snapshots[$0]?.status.level } ?? .none
        let emergency = place.emergencyQueueIds.contains { model.snapshot?.queue(id: $0)?.enabled == true }
        HStack(spacing: 4) {
            if level != .none {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(isSelected ? AnyShapeStyle(.white) : AnyShapeStyle(level == .red ? Color.red : Color.orange))
                    .help(level.title)
            }
            if emergency {
                Image(systemName: "bolt.slash.fill")
                    .foregroundStyle(isSelected ? AnyShapeStyle(.white) : AnyShapeStyle(Color.red))
                    .help(tr("Застосовано ГАВ / СГАВ", "GAV / SGAV applied"))
            }
        }
        .font(.system(size: 12, weight: .semibold))
    }
}

/// The tile that adds the first location.
private struct AddPlaceTile: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: "plus")
                    .font(.system(size: 13, weight: .semibold))
                    .frame(width: 26, height: 26)
                    .background(.fill.secondary, in: Circle())
                Text(tr("Додати", "Add")).font(.system(size: 13, weight: .semibold))
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .foregroundStyle(.secondary)
            .background {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(.tertiary, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
            }
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

/// A settings row with a colored square icon, as in System Settings.
private struct SettingsRow: View {
    let title: String
    let symbol: String
    let color: Color

    var body: some View {
        Label {
            Text(title)
        } icon: {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 20, height: 20)
                .background(color.gradient, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
        }
    }
}

// MARK: - General settings

struct GeneralSettingsView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        Form {
            Section {
                Toggle(tr("Відкривати при вході в систему", "Open at Login"), isOn: Binding(
                    get: { model.launchAtLogin },
                    set: { model.setLaunchAtLogin($0) }
                ))
            } footer: {
                Text(tr("Застосунок працює у фоні: оновлює графіки й надсилає сповіщення. Іконка в Dock видна, лише коли відкрито це вікно.", "The app runs in the background: it updates the schedules and sends notifications. The Dock icon shows only while this window is open."))
            }

            Section {
                Picker(tr("Мова", "Language"), selection: Binding(
                    get: { model.preferences.language },
                    set: { value in model.setPreferences { $0.language = value } }
                )) {
                    Text(tr("Як у системі", "System")).tag(AppLanguage.system)
                    Text("Українська").tag(AppLanguage.uk)
                    Text("English").tag(AppLanguage.en)
                }
                Picker(tr("Формат часу", "Time Format"), selection: Binding(
                    get: { model.preferences.timeFormat },
                    set: { value in model.setPreferences { $0.timeFormat = value } }
                )) {
                    Text(tr("Як у системі", "System")).tag(TimeFormat.system)
                    Text(tr("24 години (20:30)", "24-hour (20:30)")).tag(TimeFormat.h24)
                    Text(tr("12 годин (8:30 PM)", "12-hour (8:30 PM)")).tag(TimeFormat.h12)
                }
            } footer: {
                Text(tr("Діє на вікно, віджети і сповіщення.", "Applies to the window, the widgets and the notifications."))
            }

            Section {
                HStack {
                    Spacer()
                    Button(tr("Завершити роботу", "Quit"), role: .destructive) { NSApp.terminate(nil) }
                    Spacer()
                }
            } footer: {
                Text(tr("Після завершення роботи графіки, тривоги і сповіщення не оновлюються.", "After you quit, the schedules, alerts and notifications do not update."))
            }
        }
        .formStyle(.grouped)
        .navigationTitle(tr("Загальні", "General"))
    }
}

// MARK: - Data sources

struct DataSourcesView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        AirAlertsSettingsView(outageStatus: AnyView(outageStatus))
            .navigationTitle(tr("Джерела даних", "Data Sources"))
    }

    private var outageStatus: some View {
        Section(tr("Графіки відключень · off.energy.mk.ua", "Outage schedules · off.energy.mk.ua")) {
            LabeledContent(tr("Останнє оновлення", "Last update")) {
                if let date = model.snapshot?.fetchedAt {
                    Text(date, format: .dateTime.day().month().hour().minute())
                } else {
                    Text(tr("ще не було", "never"))
                }
            }
            if let days = model.snapshot?.days, !days.isEmpty {
                LabeledContent(tr("Графіки", "Schedules")) {
                    Text(days.map { Kyiv.dayLabel($0.dayStart) }.joined(separator: ", "))
                }
            }
            if let error = model.lastError {
                Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            }
            HStack {
                Button(tr("Оновити зараз", "Refresh Now")) { Task { await model.refresh() } }
                    .disabled(model.isRefreshing)
                if model.isRefreshing { ProgressView().controlSize(.small) }
                Spacer()
                Button(tr("Тестове сповіщення", "Test Notification")) { Task { await model.sendTestNotification() } }
            }
        }
    }
}
