import OutageKit
import SwiftUI

/// The app window: locations, data sources (schedule status and alert token) and general settings at the bottom.
struct SettingsView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            TabView {
                PlacesView()
                    .tabItem { Label(tr("Локації", "Locations"), systemImage: "mappin.and.ellipse") }

                AirAlertsSettingsView(outageStatus: AnyView(statusSection))
                    .tabItem { Label(tr("Джерела даних", "Data sources"), systemImage: "antenna.radiowaves.left.and.right") }

                #if DEBUG
                TestScenariosView()
                    .tabItem { Label(tr("Тести", "Tests"), systemImage: "testtube.2") }
                #endif
            }
            .padding(.top, 8)
            Form { generalSection }
                .formStyle(.grouped)
                .scrollDisabled(true)
                .frame(height: 230)
        }
        .frame(minWidth: 520, minHeight: 700)
        // The language changes without a restart: the full window is built again.
        .id(model.preferences)
    }

    // MARK: Status

    private var statusSection: some View {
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
                Button(tr("Оновити зараз", "Refresh now")) { Task { await model.refresh() } }
                    .disabled(model.isRefreshing)
                if model.isRefreshing { ProgressView().controlSize(.small) }
                Spacer()
                Button(tr("Тестове повідомлення", "Test notification")) { Task { await model.sendTestNotification() } }
            }
        }
    }

    // MARK: General

    private var generalSection: some View {
        Section {
            Picker(tr("Мова", "Language"), selection: Binding(
                get: { model.preferences.language },
                set: { value in model.setPreferences { $0.language = value } }
            )) {
                Text(tr("Як у системі", "System")).tag(AppLanguage.system)
                Text("Українська").tag(AppLanguage.uk)
                Text("English").tag(AppLanguage.en)
            }
            Picker(tr("Формат часу", "Time format"), selection: Binding(
                get: { model.preferences.timeFormat },
                set: { value in model.setPreferences { $0.timeFormat = value } }
            )) {
                Text(tr("Як у системі", "System")).tag(TimeFormat.system)
                Text(tr("24 години (20:30)", "24-hour (20:30)")).tag(TimeFormat.h24)
                Text(tr("12 годин (8:30 PM)", "12-hour (8:30 PM)")).tag(TimeFormat.h12)
            }
            .pickerStyle(.segmented)
            Toggle(tr("Запускати при вході в систему", "Launch at login"), isOn: Binding(
                get: { model.launchAtLogin },
                set: { model.setLaunchAtLogin($0) }
            ))
            HStack {
                Spacer()
                Button(tr("Завершити роботу", "Quit"), role: .destructive) { NSApp.terminate(nil) }
            }
        } footer: {
            Text(tr("Застосунок працює у фоні без іконки в Dock і меню-барі. Щоб відкрити це вікно, запустіть застосунок ще раз або клацніть по віджету. Після завершення роботи дані й нотифікації не оновлюються.", "The app runs in the background with no Dock or menu bar icon. To open this window, launch the app again or click a widget. After quitting, data and notifications stop updating."))
        }
    }
}
