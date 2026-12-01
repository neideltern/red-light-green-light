import OutageKit
import SwiftUI

/// The "Data sources" tab: the status of the outage schedules, the alerts.in.ua token and the alert status for the cities of the locations.
struct AirAlertsSettingsView: View {
    let outageStatus: AnyView
    @EnvironmentObject private var alerts: AirAlertsModel
    @State private var tokenInput = ""
    @State private var editingToken = false

    var body: some View {
        Form {
            outageStatus
            tokenSection
            statusSection
        }
        .formStyle(.grouped)
    }

    // MARK: Token

    private var tokenSection: some View {
        Section {
            if let hint = alerts.tokenHint, !editingToken {
                LabeledContent(tr("Токен", "Token")) {
                    HStack {
                        Text(hint).font(.body.monospaced()).foregroundStyle(.secondary)
                        Button(tr("Змінити", "Edit")) { editingToken = true }
                        Button(tr("Видалити", "Delete"), role: .destructive) { alerts.removeToken() }
                    }
                }
            } else {
                HStack {
                    SecureField(tr("API-токен", "API token"), text: $tokenInput)
                        .textContentType(.password)
                        .onSubmit(save)
                    Button(tr("Перевірити і зберегти", "Verify and save"), action: save)
                        .disabled(tokenInput.trimmingCharacters(in: .whitespaces).isEmpty || alerts.isBusy)
                    if editingToken {
                        Button(tr("Скасувати", "Cancel")) { editingToken = false; tokenInput = "" }
                    }
                }
            }
        } header: {
            Text(tr("Доступ до alerts.in.ua", "alerts.in.ua access"))
        } footer: {
            HStack(spacing: 4) {
                Text(tr("Токен зберігається в Keychain і не показується.", "The token is stored in Keychain and never shown."))
                Link(tr("Отримати токен", "Get a token"), destination: URL(string: "https://alerts.in.ua/api-request")!)
            }
        }
    }

    private func save() {
        let value = tokenInput
        Task {
            await alerts.saveToken(value)
            if alerts.tokenHint != nil, alerts.lastError == nil {
                tokenInput = ""
                editingToken = false
            }
        }
    }

    // MARK: Status

    private var statusSection: some View {
        Section(tr("Повітряні тривоги · alerts.in.ua", "Air raid alerts · alerts.in.ua")) {
            if alerts.targets.isEmpty {
                Text(tr("Додайте локацію з містом.", "Add a location with a city.")).foregroundStyle(.secondary)
            } else if alerts.tokenHint == nil {
                Text(tr("Введіть токен.", "Enter the token.")).foregroundStyle(.secondary)
            }
            ForEach(alerts.targets, id: \.uid) { target in
                if let snap = alerts.snapshots[target.uid] {
                    statusRows(target.name, snap)
                } else if alerts.tokenHint != nil {
                    LabeledContent(target.name) { Text(tr("ще не перевірено", "not checked yet")).foregroundStyle(.secondary) }
                }
            }
            if let fetched = alerts.snapshots.values.map(\.fetchedAt).max() {
                LabeledContent(tr("Перевірено", "Checked")) { Text(fetched, format: .dateTime.hour().minute().second()) }
            }
            if let error = alerts.lastError {
                Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            }
            // Maximum one request each minute: the button becomes available one minute after the last request.
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let wait = alerts.nextRequestAt.map { $0.timeIntervalSince(context.date) } ?? 0
                HStack {
                    Button(tr("Перевірити зараз", "Check now")) { Task { await alerts.poll() } }
                        .disabled(alerts.tokenHint == nil || alerts.targets.isEmpty || alerts.isBusy || wait > 0)
                    if alerts.isBusy { ProgressView().controlSize(.small) }
                    Spacer()
                    if alerts.tokenHint != nil, !alerts.targets.isEmpty, wait > 0 {
                        Text(tr("наступна перевірка через \(Int(wait.rounded(.up))) с", "next check in \(Int(wait.rounded(.up))) s"))
                            .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    }
                }
            }
        }
    }

    @ViewBuilder private func statusRows(_ name: String, _ snap: AirAlertSnapshot) -> some View {
        LabeledContent(name) {
            Label(snap.status.level.title, systemImage: snap.status.level == .none ? "checkmark.shield" : "exclamationmark.triangle.fill")
                .foregroundStyle(snap.status.level == .red ? .red : snap.status.level == .yellow ? .orange : .green)
        }
        if let started = snap.status.startedAt {
            LabeledContent(tr("Почалась", "Started")) {
                Text(tr("\(Kyiv.timeString(started)) · триває ", "\(Kyiv.timeString(started)) · for ")) + Text(started, style: .relative)
            }
        }
        if snap.status.isPotential {
            LabeledContent(tr("Можлива тривога", "Possible alert")) { Text(tr("в області: ", "in the region: ") + snap.status.nearbyFor.joined(separator: ", ")) }
        }
        if snap.status.level == .none, let ended = snap.lastEndedAt {
            LabeledContent(tr("Останній відбій", "Last all clear")) {
                Text(Kyiv.timeString(ended) + (snap.lastDuration.map { tr(" · тривала \(AirAlertEvents.formatDuration($0))", " · lasted \(AirAlertEvents.formatDuration($0))") } ?? ""))
            }
        }
        if !snap.status.threats.isEmpty {
            LabeledContent(tr("Загрози", "Threats")) { Text(snap.status.threats.map(\.title).joined(separator: ", ")) }
        }
    }
}
