import OutageKit
import SwiftUI

// MARK: - Location detail

/// One location. It shows the overview (the same data as the widgets). "Edit" in the header opens
/// the settings; "Done" saves them, "Cancel" discards them, as in Contacts and Passwords.
struct PlaceDetailView: View {
    @EnvironmentObject private var model: AppModel
    let placeID: UUID
    @State private var editing = false
    @State private var draft: Place
    @State private var pickedOblast: Int?
    @State private var showAppearance = false
    @State private var confirmDelete = false

    init(place: Place) {
        placeID = place.id
        _draft = State(initialValue: place)
    }

    private var stored: Place? { model.places.first { $0.id == placeID } }

    var body: some View {
        Group {
            if editing {
                editForm
            } else {
                PlaceOverview(place: stored ?? draft)
            }
        }
        .navigationTitle(title)
        .toolbar { toolbar }
        .confirmationDialog(tr("Видалити локацію «\(stored?.name ?? draft.name)»?", "Delete location “\(stored?.name ?? draft.name)”?"), isPresented: $confirmDelete) {
            Button(tr("Видалити", "Delete"), role: .destructive) { model.delete(placeID) }
        } message: {
            Text(tr("Віджети з цією локацією попросять обрати іншу.", "Widgets that show this location will ask you to select a different one."))
        }
    }

    private var title: String {
        let p = editing ? draft : (stored ?? draft)
        return p.name.isEmpty ? p.defaultName(model.snapshot) : p.name
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        if editing {
            ToolbarItem(placement: .destructiveAction) {
                Button(role: .destructive) { confirmDelete = true } label: {
                    Label(tr("Видалити локацію", "Delete Location"), systemImage: "trash")
                }
                .help(tr("Видалити локацію", "Delete Location"))
            }
            ToolbarItem(placement: .cancellationAction) {
                Button(tr("Скасувати", "Cancel"), action: cancel)
                    .keyboardShortcut(.cancelAction)
            }
            ToolbarItem(placement: .confirmationAction) {
                Button(tr("Готово", "Done"), action: done)
                    .keyboardShortcut(.defaultAction)
            }
        } else {
            ToolbarItem(placement: .primaryAction) {
                Button(tr("Змінити", "Edit"), action: edit)
                    .help(tr("Змінити налаштування локації", "Edit the location settings"))
            }
        }
    }

    private func edit() {
        // Start from the saved location: geolocation can change the city while the overview is open.
        draft = stored ?? draft
        pickedOblast = nil
        editing = true
    }

    private func cancel() {
        draft = stored ?? draft
        editing = false
    }

    private func done() {
        var p = draft.withoutHiddenQueues(pickedOblast: pickedOblast)
        p.name = p.name.trimmingCharacters(in: .whitespaces)
        if p.name.isEmpty { p.name = p.defaultName(model.snapshot) }
        if p != stored { model.save(p) }
        editing = false
    }

    private var editForm: some View {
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
                        Text(draft.withoutHiddenQueues(pickedOblast: pickedOblast).summary(model.snapshot))
                            .font(.callout).foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)
            }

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
