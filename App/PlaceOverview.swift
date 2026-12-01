import OutageKit
import SwiftUI

/// The read-only overview of a location: the same data as the widgets, for alerts and for outages.
/// To change the settings, click "Edit" in the header.
struct PlaceOverview: View {
    let place: Place
    @EnvironmentObject private var model: AppModel

    var body: some View {
        // Redraw each minute: the current slot, "until" and the alert length change with time.
        TimelineView(.everyMinute) { context in
            Form {
                Section {
                    PlaceHeader(place: place)
                }
                AlertOverviewSection(place: place, now: context.date)
                PowerOverviewSection(place: place, now: context.date)
            }
            .formStyle(.grouped)
        }
    }
}

/// The icon, the name and a one-line summary of the location.
struct PlaceHeader: View {
    let place: Place
    @EnvironmentObject private var model: AppModel

    var body: some View {
        HStack(spacing: 14) {
            PlaceIcon(symbol: place.symbol, color: place.color, size: 52)
            VStack(alignment: .leading, spacing: 4) {
                Text(place.name).font(.title2.weight(.semibold))
                Text(place.summary(model.snapshot)).font(.callout).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }
}

extension Place {
    /// "Mykolaiv · Group 3.1 · GAV 6(Р) · SGAV 2".
    func summary(_ snapshot: Snapshot?) -> String {
        var parts: [String] = []
        if let uid = alertUID, let loc = AlertLocations.bundled[uid] { parts.append(loc.displayShortName) }
        if let q = queueId { parts.append(tr("Група", "Group") + " " + (snapshot?.queueName(q) ?? "#\(q)")) }
        for id in emergencyQueueIds {
            if let q = snapshot?.queue(id: id) { parts.append(q.displayName) }
        }
        return parts.isEmpty ? tr("Оберіть місто або групу відключень", "Select a city or an outage group") : parts.joined(separator: " · ")
    }
}

// MARK: - Alerts

private struct AlertOverviewSection: View {
    let place: Place
    let now: Date
    @EnvironmentObject private var alerts: AirAlertsModel

    var body: some View {
        let snap = place.alertUID.flatMap { alerts.snapshots[$0] }
        Section {
            if let snap {
                LabeledContent(tr("Рівень", "Level")) {
                    LevelLabel(status: snap.status)
                }
                if let started = snap.status.startedAt, snap.status.level != .none {
                    LabeledContent(tr("Оголошено", "Started")) { Text(Kyiv.timeString(started)) }
                    LabeledContent(tr("Триває", "Lasts")) { Text(AirAlertEvents.formatDuration(now.timeIntervalSince(started))) }
                } else if let ended = snap.lastEndedAt {
                    LabeledContent(tr("Відбій", "All clear")) {
                        Text(Kyiv.timeString(ended) + (snap.lastDuration.map { tr(" · тривала \(AirAlertEvents.formatDuration($0))", " · lasted \(AirAlertEvents.formatDuration($0))") } ?? ""))
                    }
                }
                if snap.status.isPotential, !snap.status.nearbyFor.isEmpty {
                    LabeledContent(tr("В області", "In the oblast")) {
                        Text(snap.status.nearbyFor.joined(separator: ", ")).multilineTextAlignment(.trailing)
                    }
                }
                if let stats = todayStats(snap) {
                    LabeledContent(tr("Сьогодні", "Today")) {
                        Text(stats)
                    }
                }
            } else {
                LabeledContent(tr("Рівень", "Level")) { Text("—").foregroundStyle(.secondary) }
            }
        } header: {
            Text(tr("Повітряна тривога", "Air Raid Alert"))
        } footer: {
            Text(footer(snap))
        }
    }

    private func footer(_ snap: AirAlertSnapshot?) -> String {
        if place.alertUID == nil { return tr("Оберіть місто в налаштуваннях локації.", "Select a city in the location settings.") }
        if alerts.tokenHint == nil { return tr("Додайте токен alerts.in.ua в «Джерела даних».", "Add the alerts.in.ua token in Data Sources.") }
        guard let snap else { return tr("Ще не перевірено.", "Not checked yet.") }
        return tr("Перевірено о \(Kyiv.timeString(snap.fetchedAt)). Дані alerts.in.ua.", "Checked at \(Kyiv.timeString(snap.fetchedAt)). Data: alerts.in.ua.")
    }

    /// "2 alerts · 2h 40m" from the API history and the current alert.
    private func todayStats(_ snap: AirAlertSnapshot) -> String? {
        guard let history = alerts.histories[snap.locationUID] else { return nil }
        var segs = history.segments
        if let start = snap.status.startedAt, snap.status.level != .none {
            segs.append(AlertSegment(start: start, end: nil, level: snap.status.level, alertID: -1))
        }
        let s = AirAlertStats.compute(segments: segs, from: Kyiv.startOfDay(now), to: now)
        let count = s.redCount + s.yellowCount
        guard count > 0 else { return tr("тривог не було", "no alerts") }
        return tr("тривог: \(count) · \(formatMinutes(Int(s.totalSeconds / 60)))", "\(count) alert\(count == 1 ? "" : "s") · \(formatMinutes(Int(s.totalSeconds / 60)))")
    }
}

/// The alert level: color and text, not only color.
private struct LevelLabel: View {
    let status: AirAlertStatus

    var body: some View {
        Label(text, systemImage: symbol).foregroundStyle(color).fontWeight(.semibold)
    }

    private var text: String {
        switch status.level {
        case .red: tr("Червоний", "Red")
        case .yellow: tr("Жовтий", "Yellow")
        case .none: status.isPotential ? tr("Можлива", "Possible") : tr("Немає", "None")
        }
    }

    private var symbol: String {
        switch status.level {
        case .red, .yellow: "exclamationmark.triangle.fill"
        case .none: status.isPotential ? "eye.fill" : "checkmark.shield.fill"
        }
    }

    private var color: Color {
        switch status.level {
        case .red: .red
        case .yellow: .orange
        case .none: status.isPotential ? .secondary : .green
        }
    }
}

// MARK: - Power

private struct PowerOverviewSection: View {
    let place: Place
    let now: Date
    @EnvironmentObject private var model: AppModel

    var body: some View {
        let snapshot = model.snapshot
        let queue = place.supportsOutages(.bundled) ? place.queueId : nil
        let emergency = place.emergencyQueueIds.compactMap { snapshot?.queue(id: $0) }
        Section {
            if let queue, let snapshot {
                currentRow(snapshot: snapshot, queue: queue, emergency: emergency.filter(\.enabled))
                upNextRows(snapshot: snapshot, queue: queue)
                dayRows(snapshot: snapshot, queue: queue)
                ForEach(emergency) { q in
                    LabeledContent(q.displayName) {
                        if q.enabled {
                            Label(tr("Застосовано", "Applied"), systemImage: "bolt.slash.fill").foregroundStyle(.red)
                        } else {
                            Text(tr("Не застосовано", "Not applied")).foregroundStyle(.secondary)
                        }
                    }
                }
            } else {
                LabeledContent(tr("Зараз", "Now")) { Text("—").foregroundStyle(.secondary) }
            }
        } header: {
            Text(tr("Відключення світла", "Power Outages"))
        } footer: {
            Text(footer(snapshot))
        }
    }

    private func footer(_ snapshot: Snapshot?) -> String {
        if !place.supportsOutages(.bundled) { return tr("Графіки відключень є лише для Миколаївської області.", "Outage schedules exist only for the Mykolaiv oblast.") }
        if place.queueId == nil { return tr("Оберіть групу відключень у налаштуваннях локації.", "Select an outage group in the location settings.") }
        guard let snapshot else { return tr("Графік ще не завантажено.", "The schedule is not loaded yet.") }
        return tr("Оновлено о \(Kyiv.timeString(snapshot.fetchedAt)). Плановий графік Миколаївобленерго.", "Updated at \(Kyiv.timeString(snapshot.fetchedAt)). Planned schedule of Mykolaivoblenergo.")
    }

    /// Now: the power state and until when. GAV / SGAV have priority: they have no schedule.
    @ViewBuilder private func currentRow(snapshot: Snapshot, queue: Int, emergency: [OutageQueue]) -> some View {
        LabeledContent(tr("Зараз", "Now")) {
            if !emergency.isEmpty {
                Label(tr("Аварійне відключення", "Emergency outage"), systemImage: "bolt.slash.fill")
                    .foregroundStyle(.red).fontWeight(.semibold)
            } else if let current = snapshot.currentAndNext(queue: queue, at: now)?.current {
                HStack(spacing: 6) {
                    Label(current.state.title, systemImage: current.state.symbol)
                        .foregroundStyle(current.state.color).fontWeight(.semibold)
                    Text(tr("до \(Kyiv.timeString(current.end))", "until \(Kyiv.timeString(current.end))")).foregroundStyle(.secondary)
                }
            } else {
                Text(tr("Графік не опубліковано", "Schedule not published")).foregroundStyle(.secondary)
            }
        }
    }

    /// The next outages today (or tomorrow), as in the widget.
    @ViewBuilder private func upNextRows(snapshot: Snapshot, queue: Int) -> some View {
        let upNext = UpNext.build(snapshot: snapshot, queue: queue, now: now)
        switch upNext {
        case .today(let events, _, _)?:
            eventRows(tr("Далі", "Up Next"), events)
            summaryRow(upNext)
        case .tomorrow(let events, _)?:
            eventRows(tr("Завтра", "Tomorrow"), events)
            summaryRow(upNext)
        case .nothingLeft(let published)?:
            LabeledContent(tr("Далі", "Up Next")) {
                Text(published ? tr("Сьогодні й завтра без відключень", "No more outages today and tomorrow")
                               : tr("Сьогодні більше без відключень", "No more outages today"))
                    .foregroundStyle(.secondary)
            }
        case nil:
            EmptyView()
        }
    }

    /// "1 more · 3 tomorrow", as the summary line in the widget.
    @ViewBuilder private func summaryRow(_ upNext: UpNext?) -> some View {
        if let text = upNext?.summary {
            LabeledContent("") { Text(text).foregroundStyle(.secondary) }
        }
    }

    private func eventRows(_ title: String, _ events: [UpNextEvent]) -> some View {
        ForEach(Array(events.enumerated()), id: \.offset) { i, ev in
            LabeledContent(i == 0 ? title : "") {
                HStack(spacing: 6) {
                    Circle().fill(ev.state.color).frame(width: 8, height: 8)
                    Text(ev.state.title)
                    Text(ev.time).foregroundStyle(.secondary).monospacedDigit()
                }
            }
        }
    }

    /// The day strips for today and tomorrow, and the statistics for today.
    @ViewBuilder private func dayRows(snapshot: Snapshot, queue: Int) -> some View {
        let todayStart = Kyiv.startOfDay(now)
        if let today = snapshot.day(start: todayStart) {
            VStack(alignment: .leading, spacing: 6) {
                Text(tr("Сьогодні", "Today")).font(.subheadline.weight(.semibold))
                DayStripView(powers: today.powers(queue: queue), now: Kyiv.slot(at: now).slot)
                let stats = OutageDayStats(day: today, queue: queue)
                Text(tr("Без світла \(formatMinutes(stats.offMinutes)) · зі світлом \(formatMinutes(stats.onMinutes)) · найдовше \(formatMinutes(stats.longestOffMinutes))",
                        "No power \(formatMinutes(stats.offMinutes)) · power on \(formatMinutes(stats.onMinutes)) · longest \(formatMinutes(stats.longestOffMinutes))"))
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(.vertical, 4)
        }
        if let tomorrowStart = Kyiv.calendar.date(byAdding: .day, value: 1, to: todayStart),
           let tomorrow = snapshot.day(start: tomorrowStart) {
            VStack(alignment: .leading, spacing: 6) {
                Text(tr("Завтра", "Tomorrow")).font(.subheadline.weight(.semibold))
                DayStripView(powers: tomorrow.powers(queue: queue), now: nil)
            }
            .padding(.vertical, 4)
        }
    }
}

/// 48 slots of one day with the hour marks. The current slot has an outline.
private struct DayStripView: View {
    let powers: [PowerState]
    let now: Int?

    var body: some View {
        VStack(spacing: 4) {
            HStack(spacing: 1) {
                ForEach(powers.indices, id: \.self) { i in
                    RoundedRectangle(cornerRadius: 2)
                        .fill(powers[i].color.opacity(now.map { i < $0 } == true ? 0.45 : 0.9))
                        .overlay {
                            if i == now { RoundedRectangle(cornerRadius: 2).strokeBorder(.primary, lineWidth: 1) }
                        }
                        .frame(height: 16)
                }
            }
            HStack {
                ForEach(Array(WidgetText.hourMarks().enumerated()), id: \.offset) { i, mark in
                    if i > 0 { Spacer(minLength: 0) }
                    Text(mark).font(.caption2).foregroundStyle(.secondary).monospacedDigit()
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tr("Графік на добу", "Day schedule"))
    }
}

extension PowerState {
    var color: Color {
        switch self {
        case .on: .green
        case .off: .red
        case .maybe: .orange
        }
    }

    /// The symbol also shows the state, not only the color.
    var symbol: String {
        switch self {
        case .on: "bolt.fill"
        case .off: "bolt.slash.fill"
        case .maybe: "bolt.badge.clock.fill"
        }
    }
}
