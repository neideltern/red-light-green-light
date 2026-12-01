import OutageKit
import SwiftUI

// MARK: - Location detail

/// The settings of one location. The changes save automatically, as in System Settings.
struct PlaceDetailView: View {
    @EnvironmentObject private var model: AppModel
    @State private var draft: Place
    /// The last value that this view saved or received from the model.
    @State private var saved: Place
    @State private var showAppearance = false
    @State private var pickedOblast: Int?
    @State private var confirmDelete = false

    init(place: Place) {
        _draft = State(initialValue: place)
        _saved = State(initialValue: place)
    }

    private var stored: Place? { model.places.first { $0.id == draft.id } }

    var body: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    Button { showAppearance = true } label: {
                        PlaceIcon(symbol: draft.symbol, color: draft.color, size: 52)
                    }
                    .buttonStyle(.plain)
                    .help(tr("Змінити іконку і колір", "Change the icon and color"))
                    .popover(isPresented: $showAppearance, arrowEdge: .bottom) {
                        PlaceAppearanceEditor(place: $draft, namePrompt: draft.defaultName(model.snapshot))
                            .padding(16)
                            .frame(width: 360)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        TextField(text: $draft.name, prompt: Text(draft.defaultName(model.snapshot))) {
                            Text(tr("Назва", "Name"))
                        }
                        .labelsHidden()
                        .textFieldStyle(.plain)
                        .multilineTextAlignment(.leading)
                        .font(.title2.weight(.semibold))
                        Text(summary).font(.callout).foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)
            }

            PlaceStatusSection(place: draft)
            PlaceCitySection(place: $draft, pickedOblast: $pickedOblast)
            PlaceOutageSection(place: $draft, pickedOblast: pickedOblast)
            PlaceOutageNotificationsSection(place: $draft, pickedOblast: pickedOblast)
            PlaceAlertSection(place: $draft)

            Section {
            } footer: {
                Text(tr("Щоб показати локацію на робочому столі, додайте віджет і оберіть її в «Редагувати віджет».", "To show the location on the desktop, add a widget and select the location in Edit Widget."))
            }
        }
        .formStyle(.grouped)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button(role: .destructive) { confirmDelete = true } label: {
                    Label(tr("Видалити локацію", "Delete Location"), systemImage: "trash")
                }
                .help(tr("Видалити локацію", "Delete Location"))
            }
        }
        .navigationTitle(draft.name.isEmpty ? draft.defaultName(model.snapshot) : draft.name)
        .confirmationDialog(tr("Видалити локацію «\(saved.name)»?", "Delete location “\(saved.name)”?"), isPresented: $confirmDelete) {
            Button(tr("Видалити", "Delete"), role: .destructive) { model.delete(draft.id) }
        } message: {
            Text(tr("Віджети з цією локацією попросять обрати іншу.", "Widgets that show this location will ask you to select a different one."))
        }
        // The model changed the location (for example, geolocation found a new city): show the change.
        .onChange(of: stored) { _, new in
            if let new, new != saved {
                saved = new
                draft = new
            }
        }
        // Save after a short pause, so that each key press in the name does not save.
        .task(id: draft) {
            guard draft != saved else { return }
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            var p = draft.withoutHiddenQueues(pickedOblast: pickedOblast)
            p.name = p.name.trimmingCharacters(in: .whitespaces)
            if p.name.isEmpty { p.name = p.defaultName(model.snapshot) }
            model.save(p)
            saved = stored ?? p
        }
    }

    private var summary: String {
        // The same data that the form shows (no hidden queues).
        let draft = draft.withoutHiddenQueues(pickedOblast: pickedOblast)
        var parts: [String] = []
        if let uid = draft.alertUID, let loc = AlertLocations.bundled[uid] { parts.append(loc.displayShortName) }
        if let q = draft.queueId { parts.append(tr("Група", "Group") + " " + (model.snapshot?.queueName(q) ?? "#\(q)")) }
        for id in draft.emergencyQueueIds {
            if let q = model.snapshot?.queue(id: id) { parts.append(q.displayName) }
        }
        return parts.isEmpty ? tr("Оберіть місто або групу відключень", "Select a city or an outage group") : parts.joined(separator: " · ")
    }
}

/// The current status of the location: alert and emergency outages.
private struct PlaceStatusSection: View {
    let place: Place
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var alerts: AirAlertsModel

    var body: some View {
        let snap = place.alertUID.flatMap { alerts.snapshots[$0] }
        let emergency = place.emergencyQueueIds.compactMap { model.snapshot?.queue(id: $0) }.filter(\.enabled)
        if snap != nil || !emergency.isEmpty {
            Section(tr("Зараз", "Now")) {
                if let snap {
                    let level = snap.status.level
                    LabeledContent(tr("Повітряна тривога", "Air raid alert")) {
                        Label(levelText(snap.status), systemImage: level == .none ? "checkmark.shield.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(level == .red ? .red : level == .yellow ? .orange : snap.status.isPotential ? .secondary : .green)
                    }
                    if let started = snap.status.startedAt {
                        LabeledContent(tr("Триває", "Lasts")) {
                            Text(tr("з \(Kyiv.timeString(started)) · ", "since \(Kyiv.timeString(started)) · ")) + Text(started, style: .relative)
                        }
                    }
                }
                ForEach(emergency) { q in
                    LabeledContent(q.displayName) {
                        Label(tr("Застосовано", "Applied"), systemImage: "bolt.slash.fill").foregroundStyle(.red)
                    }
                }
            }
        }
    }

    private func levelText(_ s: AirAlertStatus) -> String {
        switch s.level {
        case .red: tr("Червоний", "Red")
        case .yellow: tr("Жовтий", "Yellow")
        case .none: s.isPotential ? tr("Можлива", "Possible") : tr("Немає", "None")
        }
    }
}

// MARK: - New location

/// The "New location" sheet. The layout follows "New List" in Reminders and a new item in Passwords.
struct NewPlaceSheet: View {
    let onAdd: (Place) -> Void
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var place = Place(symbol: Place.defaultSymbol, color: .blue)
    @State private var pickedOblast: Int?
    private var visible: Place { place.withoutHiddenQueues(pickedOblast: pickedOblast) }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    PlaceAppearanceEditor(place: $place, namePrompt: place.defaultName(model.snapshot))
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
                PlaceCitySection(place: $place, pickedOblast: $pickedOblast)
                PlaceOutageSection(place: $place, pickedOblast: pickedOblast)
                Section {
                } footer: {
                    Text(tr("Сповіщення увімкнено. Їх можна змінити в налаштуваннях локації.", "Notifications are on. You can change them in the location settings."))
                }
            }
            .formStyle(.grouped)

            Divider()
            HStack {
                Spacer()
                Button(tr("Скасувати", "Cancel"), role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(tr("Додати", "Add"), action: add)
                    .keyboardShortcut(.defaultAction)
                    .disabled(visible.alertUID == nil && visible.queueId == nil)
            }
            .padding(16)
        }
        .frame(width: 460, height: 720)
    }

    private func add() {
        var p = visible
        p.name = p.name.trimmingCharacters(in: .whitespaces)
        if p.name.isEmpty { p.name = p.defaultName(model.snapshot) }
        model.save(p)
        onAdd(p)
        dismiss()
    }
}
