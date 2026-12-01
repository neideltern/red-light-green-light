import OutageKit
import SwiftUI
import WidgetKit

@main
struct OutageWidgetBundle: WidgetBundle {
    var body: some Widget {
        OutageScheduleWidget()
        AirAlertWidget()
    }
}

struct OutageScheduleWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: WidgetIDs.scheduleKind, intent: SelectQueueIntent.self, provider: Provider()) { entry in
            OutageWidgetView(entry: entry)
                .widgetURL(URL(string: "outagewidgets://settings"))
        }
        .configurationDisplayName("Графік відключень")
        .description("Графік відключень Миколаївобленерго для локації. Локацію оберіть у «Редагувати віджет».")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

// MARK: - Colors

extension PowerState? {
    var color: Color {
        switch self {
        case .on: .green
        case .off: .red
        case .maybe: .orange
        case nil: .gray.opacity(0.3)
        }
    }

    var symbol: String {
        switch self {
        case .on: "bolt.fill"
        case .off: "bolt.slash.fill"
        case .maybe: "bolt.trianglebadge.exclamationmark.fill"
        case nil: "questionmark"
        }
    }
}

// MARK: - Widget

struct OutageWidgetView: View {
    let entry: OutageEntry
    @Environment(\.widgetFamily) private var family
    @Environment(\.widgetContentMargins) private var margins

    private var queueId: Int? { entry.queueId }
    private var current: (current: PowerSegment, next: PowerSegment?)? {
        queueId.flatMap { entry.snapshot?.currentAndNext(queue: $0, at: entry.date) }
    }
    private var today: DaySchedule? { entry.snapshot?.day(containing: entry.date) }
    private var tomorrow: DaySchedule? { entry.snapshot?.day(start: Kyiv.addDays(1, to: Kyiv.startOfDay(entry.date))) }

    var body: some View {
        if family == .systemMedium, entry.snapshot != nil, queueId != nil {
            // Medium: the new design ("Medium · states" in Figma) with its own background.
            // macOS makes the container background (`containerBackground`) semi-transparent "glass": you can see the desktop through it,
            // and the color is different from Figma. Thus, we also draw the same opaque background below the content, on the full widget area
            // (a negative inset compensates the content margins). The container background stays for the system.
            let view = MediumOutageView(entry: entry)
            view
                .background {
                    view.background.padding(EdgeInsets(top: -margins.top, leading: -margins.leading,
                                                        bottom: -margins.bottom, trailing: -margins.trailing))
                }
                .containerBackground(for: .widget) { view.background }
        } else {
            content.containerBackground(.background, for: .widget)
        }
    }

    @ViewBuilder private var content: some View {
        if entry.snapshot == nil || queueId == nil {
            emptyState
        } else {
            switch family {
            case .systemSmall: small
            case .systemLarge: large
            default: medium
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 6) {
            Image(systemName: "bolt.badge.clock").font(.title)
            Text(entry.snapshot == nil ? tr("Запустіть застосунок Red Light, Green Light", "Open the Red Light, Green Light app")
                 : entry.placeMissing ? tr("Локацію видалено. Оберіть іншу: правий клік → «Редагувати віджет»", "Location deleted. Pick another: right-click → Edit Widget")
                 : entry.placeUnsupported ? tr("Графіки є лише для Миколаївської області", "Schedules exist only for the Mykolaiv oblast")
                 : entry.placeWithoutQueue ? tr("У локації не обрано групу відключень. Оберіть її в застосунку", "No outage group in this location. Choose one in the app")
                 : tr("Створіть локацію в застосунку Red Light, Green Light", "Create a location in the Red Light, Green Light app"))
                .font(.caption).multilineTextAlignment(.center)
        }
        .foregroundStyle(.secondary)
    }

    // MARK: Small

    private var small: some View {
        VStack(alignment: .leading, spacing: 6) {
            header
            Spacer(minLength: 0)
            statusBlock
            Spacer(minLength: 0)
            SlotStrip(states: upcomingStates(count: 16), highlightFirst: true)
                .frame(height: 10)
            footer
        }
    }

    // MARK: Medium

    private var medium: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    header
                    statusBlock
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    ForEach(runs(today, limit: 3), id: \.self) { Text($0).font(.caption2.monospacedDigit()) }
                }
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            DayBar(day: today, queueId: queueId, now: entry.date)
            footer
        }
    }

    // MARK: Large

    private var large: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            statusBlock
            Divider()
            daySection(title: tr("Сьогодні", "Today"), day: today)
            daySection(title: tr("Завтра", "Tomorrow"), day: tomorrow)
            Spacer(minLength: 0)
            footer
        }
    }

    private func daySection(title: String, day: DaySchedule?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).font(.subheadline.bold())
                if let day { Text(Kyiv.dayLabel(day.dayStart)).font(.subheadline).foregroundStyle(.secondary) }
                Spacer()
            }
            if day == nil {
                Text(tr("Графік ще не опубліковано", "Not published yet")).font(.caption).foregroundStyle(.secondary)
            } else {
                DayBar(day: day, queueId: queueId, now: entry.date)
                let r = runs(day, limit: 6)
                Text(r.isEmpty ? tr("Відключень не заплановано", "No outages scheduled") : r.joined(separator: "  "))
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary).lineLimit(2)
                // Statistics only for today.
                if let day, let queueId, day.dayStart == Kyiv.startOfDay(entry.date) {
                    OutageStatsRow(stats: OutageDayStats(day: day, queue: queueId))
                }
            }
        }
    }

    // MARK: Parts

    private var header: some View {
        HStack(spacing: 4) {
            Text("\(QueueKind.gpv.title) \(entry.queue?.name ?? "—")").font(.headline)
            if entry.queue?.enabled == true {
                Image(systemName: "bolt.slash.fill").foregroundStyle(.red).font(.caption)
            }
        }
    }

    @ViewBuilder private var statusBlock: some View {
        if !entry.activeEmergency.isEmpty {
            emergencyBlock
        } else {
            scheduleStatusBlock
        }
    }

    /// GAV / SGAV is active: there is no power, independently of the GPV schedule. There is no end time.
    private var emergencyBlock: some View {
        VStack(alignment: .leading, spacing: 2) {
            Label(tr("Аварійне відключення", "Emergency outage"), systemImage: "bolt.slash.fill")
                .font(family == .systemSmall ? .title3.bold() : .title2.bold())
                .foregroundStyle(.red)
                .lineLimit(2)
                .minimumScaleFactor(0.7)
            Text(entry.activeEmergency.map(\.displayName).joined(separator: " · ") + tr(" · без розкладу", " · no schedule"))
                .font(.caption.bold()).foregroundStyle(.red).lineLimit(2)
            if family != .systemSmall {
                Text(tr("Діє до команди «Укренерго»; графік ГПВ нижче — плановий.", "Lasts until Ukrenergo lifts it; the schedule below is the regular one."))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
        }
    }

    @ViewBuilder private var scheduleStatusBlock: some View {
        let state = current?.current.state
        VStack(alignment: .leading, spacing: 2) {
            Label(state?.title ?? tr("Немає графіка", "No schedule"), systemImage: state.symbol)
                .font(family == .systemSmall ? .title3.bold() : .title2.bold())
                .foregroundStyle(state.color)
                .lineLimit(2)
                .minimumScaleFactor(0.7)
            if let c = current {
                Text(untilText(c)).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
        }
    }

    private func untilText(_ c: (current: PowerSegment, next: PowerSegment?)) -> String {
        let end = Kyiv.timeString(c.current.end)
        guard let next = c.next else { return tr("до \(end) (далі графік невідомий)", "until \(end) (then unknown)") }
        switch next.state {
        case .on: return tr("до \(end), далі світло", "until \(end), then power on")
        case .off: return tr("до \(end), далі відключення", "until \(end), then outage")
        case .maybe: return tr("до \(end), далі можливе відключення", "until \(end), then possible outage")
        }
    }

    private var footer: some View {
        HStack {
            if let fetched = entry.snapshot?.fetchedAt {
                Text(tr("оновлено", "updated") + " " + Kyiv.timeString(fetched))
            }
            if entry.isStale {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }
        }
        .font(.caption2)
        .foregroundStyle(.tertiary)
    }

    /// "08:00–10:30" for outages (possible outages have "~").
    private func runs(_ day: DaySchedule?, limit: Int) -> [String] {
        guard let day, let queueId else { return [] }
        return day.runs(queue: queueId).filter { $0.state != .on }.prefix(limit)
            .map { $0.state == .maybe ? "~\($0.label)" : $0.label }
    }

    /// The statuses of the next `count` slots, from the current slot.
    private func upcomingStates(count: Int) -> [PowerState?] {
        guard let snapshot = entry.snapshot, let queueId else { return Array(repeating: nil, count: count) }
        let starts = [entry.date] + Provider.slotBoundaries(from: entry.date, count: count - 1)
        return starts.map { date in
            let (day, slot) = Kyiv.slot(at: date)
            return snapshot.day(start: day)?.power(queue: queueId, slot: slot)
        }
    }
}

/// 48 slots of the day with the current time mark and the hour labels.
struct DayBar: View {
    let day: DaySchedule?
    let queueId: Int?
    let now: Date

    var body: some View {
        let states: [PowerState?] = (0..<Kyiv.slotsPerDay).map { slot in
            guard let day, let queueId else { return nil }
            return day.power(queue: queueId, slot: slot)
        }
        let currentSlot = day.flatMap { $0.dayStart == Kyiv.startOfDay(now) ? Kyiv.slot(at: now).slot : nil }

        VStack(spacing: 2) {
            SlotStrip(states: states, highlightIndex: currentSlot)
                .frame(height: 14)
            HStack {
                ForEach([0, 6, 12, 18], id: \.self) { h in
                    Text("\(h)").frame(maxWidth: .infinity, alignment: .leading)
                }
                Text("24")
            }
            .font(.system(size: 8).monospacedDigit())
            .foregroundStyle(.tertiary)
        }
    }
}

struct SlotStrip: View {
    let states: [PowerState?]
    var highlightIndex: Int? = nil
    var highlightFirst = false

    var body: some View {
        HStack(spacing: 1) {
            ForEach(states.indices, id: \.self) { i in
                let highlighted = i == highlightIndex || (highlightFirst && i == 0)
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(states[i].color.opacity(highlighted ? 1 : 0.75))
                    .overlay {
                        if highlighted {
                            RoundedRectangle(cornerRadius: 1.5).stroke(Color.primary, lineWidth: 1.5)
                        }
                    }
            }
        }
    }
}

/// Day statistics: no power (red slots), power on (green and yellow), the longest outage.
struct OutageStatsRow: View {
    let stats: OutageDayStats

    var body: some View {
        HStack(spacing: 10) {
            stat("bolt.slash.fill", .red, tr("без світла", "no power"), formatMinutes(stats.offMinutes))
            stat("bolt.fill", .green, tr("зі світлом", "with power"), formatMinutes(stats.onMinutes))
            stat("timer", .secondary, tr("найдовше", "longest"), formatMinutes(stats.longestOffMinutes))
        }
        .font(.caption)
    }

    private func stat(_ symbol: String, _ color: Color, _ title: String, _ value: String) -> some View {
        HStack(spacing: 3) {
            Image(systemName: symbol).foregroundStyle(color)
            Text(value).bold().monospacedDigit()
            Text(title).foregroundStyle(.secondary)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }
}

#Preview(as: .systemMedium) {
    OutageScheduleWidget()
} timeline: {
    OutageEntry(date: .now, queueId: 19, snapshot: Provider.sampleSnapshot)
}
