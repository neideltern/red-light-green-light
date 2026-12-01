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
        // Start from the saved location.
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
        PlaceEditForm(place: $draft, pickedOblast: $pickedOblast)
    }
}

// MARK: - Edit form

/// The settings form of a location. The same form edits a location and makes a new one.
struct PlaceEditForm: View {
    @Binding var place: Place
    @Binding var pickedOblast: Int?
    @EnvironmentObject private var model: AppModel
    @State private var showAppearance = false

    var body: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    Button { showAppearance = true } label: {
                        PlaceIcon(symbol: place.symbol, color: place.color, size: 52)
                    }
                    .buttonStyle(.plain)
                    .help(tr("Змінити іконку і колір", "Change the icon and color"))
                    .popover(isPresented: $showAppearance, arrowEdge: .bottom) {
                        PlaceAppearanceEditor(place: $place, namePrompt: place.defaultName(model.snapshot), showsName: false)
                            .padding(16)
                            .frame(width: 360)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        TextField(text: $place.name, prompt: Text(place.defaultName(model.snapshot))) {
                            Text(tr("Назва", "Name"))
                        }
                        .labelsHidden()
                        .textFieldStyle(.plain)
                        .multilineTextAlignment(.leading)
                        .font(.title2.weight(.semibold))
                        Text(place.withoutHiddenQueues(pickedOblast: pickedOblast).summary(model.snapshot))
                            .font(.callout).foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)
            }

            PlaceCitySection(place: $place, pickedOblast: $pickedOblast)
            PlaceOutageSection(place: $place, pickedOblast: pickedOblast)
            PlaceOutageNotificationsSection(place: $place, pickedOblast: pickedOblast)
            PlaceAlertSection(place: $place)

            Section {
            } footer: {
                Text(tr("Щоб показати локацію на робочому столі, додайте віджет і оберіть її в «Редагувати віджет».", "To show the location on the desktop, add a widget and select the location in Edit Widget."))
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - New location

/// The "New Location" sheet: the same form as "Edit", with "Cancel" and "Add".
struct NewPlaceSheet: View {
    /// The window content height. The sheet is not higher than the window, so that macOS
    /// attaches it under the toolbar and the form scrolls inside it.
    let maxHeight: CGFloat
    let onAdd: (Place) -> Void
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var place = Place(symbol: Place.defaultSymbol, color: .blue)
    @State private var pickedOblast: Int?
    private var visible: Place { place.withoutHiddenQueues(pickedOblast: pickedOblast) }

    var body: some View {
        VStack(spacing: 0) {
            PlaceEditForm(place: $place, pickedOblast: $pickedOblast)
            Divider()
            HStack {
                Text(tr("Нова локація", "New Location")).font(.headline)
                Spacer()
                Button(tr("Скасувати", "Cancel"), role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(tr("Додати", "Add"), action: add)
                    .keyboardShortcut(.defaultAction)
                    .disabled(visible.alertUID == nil && visible.queueId == nil)
            }
            .padding(16)
        }
        // 40 pt below the window toolbar and above the window bottom; 680 pt is enough for the full form.
        .frame(width: 520, height: max(400, min(680, maxHeight - 40)))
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
