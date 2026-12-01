import OutageKit
import SwiftUI
import WidgetKit

/// The air raid alert widget for the city of the location that you select in "Edit Widget".
/// The app writes the data (it polls alerts.in.ua each minute) and draws the widget again when the status changes.
struct AirAlertWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "AirAlertWidget", intent: SelectPlaceIntent.self, provider: AirAlertProvider()) { entry in
            AirAlertWidgetView(entry: entry)
                .containerBackground(.background, for: .widget)
                .widgetURL(URL(string: "outagewidgets://settings"))
        }
        .configurationDisplayName("Повітряна тривога")
        .description("Тривога для міста локації (дані alerts.in.ua). Локацію оберіть у «Редагувати віджет».")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct AirAlertEntry: TimelineEntry {
    let date: Date
    let snapshot: AirAlertSnapshot?
    var history: AirAlertHistory? = nil
    /// The reason why there is no status (no location, the location is deleted, the location has no city).
    var emptyMessage = tr("Відкрийте застосунок: токен alerts.in.ua і локація з містом", "Open the app: alerts.in.ua token and a location with a city")

    var isStale: Bool {
        guard let fetched = snapshot?.fetchedAt else { return true }
        return date.timeIntervalSince(fetched) > 10 * 60
    }
}

struct AirAlertProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> AirAlertEntry {
        AirAlertEntry(date: .now, snapshot: AirAlertSnapshot(
            locationUID: 926, locationName: "м. Миколаїв",
            status: AirAlertStatus(level: .red, startedAt: .now.addingTimeInterval(-1_500), declaredFor: ["Миколаївська область"], threats: []),
            fetchedAt: .now))
    }

    func snapshot(for configuration: SelectPlaceIntent, in context: Context) async -> AirAlertEntry {
        let entry = entry(for: configuration)
        return context.isPreview && entry.snapshot == nil ? placeholder(in: context) : entry
    }

    func timeline(for configuration: SelectPlaceIntent, in context: Context) async -> Timeline<AirAlertEntry> {
        // SwiftUI calculates the alert length (`Text(.relative)`). Thus, one entry is sufficient.
        // A backup redraw after 15 min shows "data out of date" if the app stopped.
        Timeline(entries: [entry(for: configuration)], policy: .after(.now.addingTimeInterval(15 * 60)))
    }

    private func entry(for configuration: SelectPlaceIntent) -> AirAlertEntry {
        let store = SharedStore.shared()
        L10n.load(from: store)
        let resolved = ResolvedPlace.resolve(configuration.place)
        guard let place = resolved.place else {
            return AirAlertEntry(date: .now, snapshot: nil, emptyMessage: resolved.missing
                                 ? tr("Локацію видалено. Оберіть іншу: правий клік → «Редагувати віджет»", "Location deleted. Pick another: right-click → Edit Widget")
                                 : tr("Створіть локацію з містом у застосунку Red Light, Green Light", "Create a location with a city in the Red Light, Green Light app"))
        }
        guard let uid = place.alertUID else {
            return AirAlertEntry(date: .now, snapshot: nil, emptyMessage: tr("У локації «\(place.name)» не обрано місто", "No city in location “\(place.name)”"))
        }
        var snap = store.loadAirAlertSnapshots().first { $0.locationUID == uid }
        snap?.locationName = place.name
        return AirAlertEntry(date: .now, snapshot: snap,
                             history: store.loadAirAlertHistories().first { $0.locationUID == uid })
    }
}

struct AirAlertWidgetView: View {
    let entry: AirAlertEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        if let snap = entry.snapshot {
            content(snap)
        } else {
            VStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle").font(.title)
                Text(entry.emptyMessage)
                    .font(.caption).multilineTextAlignment(.center)
            }
            .foregroundStyle(.secondary)
        }
    }

    private func color(_ level: AirAlertLevel) -> Color {
        switch level {
        case .none: .green
        case .yellow: .orange
        case .red: .red
        }
    }

    private func symbol(_ level: AirAlertLevel) -> String {
        level == .none ? "checkmark.shield.fill" : "exclamationmark.triangle.fill"
    }

    @ViewBuilder private func content(_ snap: AirAlertSnapshot) -> some View {
        let status = snap.status
        VStack(alignment: .leading, spacing: 6) {
            Text(snap.locationName).font(.headline).lineLimit(1)
            Spacer(minLength: 0)
            // An icon and a text also show the value, not only the color (HIG).
            Label(status.level == .none ? tr("Тривоги немає", "No alert") : tr("Повітряна тривога", "Air raid alert"), systemImage: symbol(status.level))
                .font(.title3.bold())
                .foregroundStyle(color(status.level))
                .lineLimit(2)
                .minimumScaleFactor(0.7)
            if status.level != .none {
                // Levels from Cabinet of Ministers resolution No. 1092: yellow is a drone threat, red is a missile / massive threat.
                Text(status.level == .red ? tr("червоний рівень", "red level") : tr("жовтий рівень", "yellow level"))
                    .font(.caption.bold())
                    .foregroundStyle(color(status.level))
                if family != .systemSmall, let meaning = status.level.meaning {
                    Text(meaning).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
            }
            if let started = status.startedAt {
                // The start time and the length (SwiftUI calculates the length, the timeline does not change).
                (Text(tr("з", "since") + " \(Kyiv.timeString(started)) · ") + Text(started, style: .relative))
                    .font(.caption).foregroundStyle(.secondary)
            }
            if status.level == .none {
                if status.isPotential {
                    Label(tr("Можлива тривога: в області", "Possible alert: in the region"), systemImage: "exclamationmark.circle")
                        .font(.caption.bold())
                        .foregroundStyle(color(status.nearbyLevel))
                    if family != .systemSmall {
                        Text(status.nearbyFor.prefix(3).joined(separator: ", "))
                            .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
                if let ended = snap.lastEndedAt, entry.date.timeIntervalSince(ended) < 12 * 3_600 {
                    Text(tr("відбій о", "all clear at") + " \(Kyiv.timeString(ended))" + (snap.lastDuration.map { tr(" · тривала ", " · lasted ") + AirAlertEvents.formatDuration($0) } ?? ""))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
            }
            if family != .systemSmall, status.level != .none {
                if !status.threats.isEmpty {
                    Text(status.threats.map(\.title).joined(separator: " · "))
                        .font(.caption).lineLimit(2)
                }
                if !status.declaredFor.isEmpty {
                    Text(tr("Оголошено: ", "Declared for: ") + status.declaredFor.joined(separator: ", "))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
            }
            Spacer(minLength: 0)
            if family == .systemLarge {
                Divider()
                statsSection(snap)
            }
            HStack(spacing: 4) {
                Text(tr("перевірено", "checked") + " " + Kyiv.timeString(snap.fetchedAt))
                if entry.isStale {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
            }
            .font(.caption2)
            .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Statistics (large widget)

    /// Segments from the API history + the current alert (the history updates each 15 min).
    private func segments(_ snap: AirAlertSnapshot) -> [AlertSegment]? {
        guard let history = entry.history, history.locationUID == snap.locationUID else { return nil }
        var segs = history.segments
        if let start = snap.status.startedAt, snap.status.level != .none {
            segs.append(AlertSegment(start: start, end: nil, level: snap.status.level, alertID: -1))
        }
        return segs
    }

    @ViewBuilder private func statsSection(_ snap: AirAlertSnapshot) -> some View {
        if let segs = segments(snap) {
            let today = Kyiv.startOfDay(entry.date)
            VStack(alignment: .leading, spacing: 6) {
                statsRow(tr("Сьогодні", "Today"), AirAlertStats.compute(segments: segs, from: today, to: entry.date))
            }
        } else {
            Text(tr("Статистика з'явиться після першого завантаження історії", "Stats appear after the history loads")).font(.caption).foregroundStyle(.secondary)
        }
    }

    private func statsRow(_ title: String, _ s: AirAlertStats) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.subheadline.bold())
            HStack(spacing: 10) {
                Label(formatMinutes(Int(s.totalSeconds / 60)), systemImage: "clock")
                Label("\(s.redCount)", systemImage: "circle.fill").foregroundStyle(.red)
                    .help(tr("Червоних тривог", "Red alerts"))
                Label("\(s.yellowCount)", systemImage: "circle.fill").foregroundStyle(.orange)
                Label(tr("найдовша", "longest") + " " + formatMinutes(Int(s.longestSeconds / 60)), systemImage: "timer")
            }
            .font(.caption)
            Text(tr("червоний", "red") + " \(formatMinutes(Int(s.redSeconds / 60))) · " + tr("жовтий", "yellow") + " \(formatMinutes(Int(s.yellowSeconds / 60)))")
                .font(.caption).foregroundStyle(.secondary)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }
}
