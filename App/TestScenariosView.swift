#if DEBUG
import OutageKit
import SwiftUI

/// The "Tests" tab (Debug build only): triggers for alert scenarios and outage notifications.
struct TestScenariosView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var alerts: AirAlertsModel

    private let outageKinds: [(NotificationKind, String)] = [
        (.dailySummary, tr("Саммарі на початок дня", "Morning summary")),
        (.scheduleChanged, tr("Графік змінено", "Schedule changed")),
        (.dayAdded, tr("Додано графік на завтра", "Tomorrow's schedule added")),
        (.upcomingOff, tr("Через N хв відключення", "Outage in N min")),
        (.upcomingOn, tr("Через N хв увімкнення", "Power back in N min")),
        (.cancelled, tr("Відключення скасовано", "Outages cancelled")),
    ]

    var body: some View {
        Form {
            Section {
                if let name = alerts.targets.first?.name {
                    LabeledContent(tr("Локація", "Location"), value: name)
                }
                ForEach(AirAlertsModel.Scenario.allCases) { scenario in
                    Button(scenario.title) { alerts.simulate(scenario) }
                        .disabled(alerts.targets.isEmpty)
                }
                if let active = alerts.simulation {
                    Label(tr("Активний сценарій: \(active). Опитування API на паузі.", "Active scenario: \(active). API polling is paused."), systemImage: "testtube.2")
                        .foregroundStyle(.orange)
                    Button(tr("Повернутися до реальних даних", "Back to real data")) { alerts.stopSimulation() }
                }
            } header: {
                Text(tr("Повітряні тривоги", "Air raid alerts"))
            } footer: {
                Text(tr("Сценарій підставляє штучну відповідь API і проходить той самий шлях, що й реальна: статус, нотифікації, віджет. Нотифікація приходить при переході між станами (наприклад, «Жовта» → «Червона» дає підвищення рівня, далі «Відбій»). Токен не потрібен; сценарій діє для міста першої локації.", "A scenario injects a fake API response that goes the same way as a real one: status, notifications, widget. A notification comes on a state change (for example, Yellow → Red raises the level, then All clear). No token needed; the scenario applies to the city of the first location."))
            }

            Section {
                Button(tr("Симулювати ГАВ / СГАВ (усі аварійні черги активні)", "Simulate GAV / SGAV (all emergency queues active)")) { model.simulateEmergency() }
            } header: {
                Text(tr("Аварійні відключення", "Emergency outages"))
            } footer: {
                Text(tr("У віджеті графіка з обраною чергою ГАВ або СГАВ з'явиться «Аварійне відключення». Прийде нотифікація «Застосовано ГАВ/СГАВ» для черг ГАВ / СГАВ, обраних у локаціях. Протягом хвилини застосунок перевірить реальний стан, поверне його і надішле «скасовано».", "Schedule widgets with a GAV or SGAV queue show Emergency. A “GAV/SGAV applied” notification comes for queues chosen in locations. Within a minute the app checks the real state, restores it and sends “lifted”."))
            }

            Section {
                ForEach(outageKinds, id: \.0) { kind, title in
                    Button(title) { Task { await model.sendOutageTest(kind) } }
                }
            } header: {
                Text(tr("Нотифікації відключень", "Outage notifications"))
            } footer: {
                Text(tr("Надсилає нотифікацію одразу. Текст будується з тих самих правил на штучному графіку для групи першої локації. Реальний графік і розклад нотифікацій не змінюються.", "Sends the notification right away. The text uses the same rules on a fake schedule for the first location's group. The real schedule and planned notifications don't change."))
            }
        }
        .formStyle(.grouped)
    }
}
#endif
