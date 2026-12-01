import OutageKit
import SwiftUI
import WidgetKit

/// The medium schedule widget, design "Medium · states" from Figma:
/// the status block on the left (as a Calendar event), UP NEXT on the right (seven cases), the day strip at the bottom.
/// Typography: macOS text styles (≥ 11 pt) with SF Pro tracking.
struct MediumOutageView: View {
    let entry: OutageEntry
    enum Kind { case on, maybe, off, emergency, noSchedule }

    // MARK: Data

    private var queueId: Int? { entry.queueId }
    private var today: DaySchedule? { entry.snapshot?.day(containing: entry.date) }
    private var nowSlot: Int { Kyiv.slot(at: entry.date).slot }

    private var currentRun: SlotRun? {
        guard let today, let queueId else { return nil }
        return today.runs(queue: queueId).first { nowSlot >= $0.start && nowSlot < $0.end }
    }

    private var kind: Kind {
        if !entry.activeEmergency.isEmpty { return .emergency }
        switch currentRun?.state {
        case .on: return .on
        case .maybe: return .maybe
        case .off: return .off
        case nil: return .noSchedule
        }
    }

    private var upNext: UpNext? {
        guard let snapshot = entry.snapshot, let queueId else { return nil }
        return UpNext.build(snapshot: snapshot, queue: queueId, now: entry.date)
    }

    // MARK: View

    var body: some View {
        VStack(spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    SectionLabel(text: tr("ГРУПА", "GROUP") + " \(entry.queue?.name ?? "—")")
                    stateBlock
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                VStack(alignment: .leading, spacing: 4) {
                    upNextColumn
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .frame(maxHeight: .infinity)
            DayStrip(day: today, queueId: queueId, now: nowSlot)
        }
    }

    private var stateBlock: some View {
        EventBlock(color: kind.color, cornerRadius: 6, spacing: 8, fill: true) {
            VStack(alignment: .leading, spacing: 1) {
                Text(kind.emoji).font(.system(size: 24))
                Text(kind.title)
                    .font(.headline)            // macOS: 13 pt Bold
                    .tracking(-0.08)
                    .lineLimit(1).minimumScaleFactor(0.85)
                Text(stateSubtitle)
                    .font(.subheadline.weight(.medium))  // 11 pt
                    .tracking(0.06)
                    .foregroundStyle(kind.color)
                    .lineLimit(1).minimumScaleFactor(0.85)
            }
        }
    }

    private var stateSubtitle: String {
        switch kind {
        case .emergency:
            entry.activeEmergency.map(\.displayName).joined(separator: ", ") + tr(" · без графіка", " · No schedule")
        case .noSchedule:
            tr("Не опубліковано", "Not published")
        default:
            currentRun.map { WidgetText.until($0.end) } ?? ""
        }
    }

    @ViewBuilder private var upNextColumn: some View {
        switch upNext {
        case .tomorrow(let events, _)?:
            SectionLabel(text: tr("ЗАВТРА", "TOMORROW"))
            eventsList(events, compact: upNext?.compact ?? false)
            summaryRow
        case .today(let events, _, _)?:
            SectionLabel(text: tr("ДАЛІ", "UP NEXT"))
            eventsList(events, compact: upNext?.compact ?? false)
            summaryRow
        case .nothingLeft(let published)?:
            SectionLabel(text: tr("ДАЛІ", "UP NEXT"))
            Text(tr("Сьогодні більше без відключень", "No More Outages Today"))
                .font(.callout.weight(.semibold))   // 12 pt
            Text(published ? tr("Завтра відключень немає", "None scheduled tomorrow") : tr("Графік на завтра ще не опубліковано", "Tomorrow's schedule isn't out yet"))
                .font(.subheadline)
                .tracking(0.06)
                .foregroundStyle(.secondary)
        case nil:
            SectionLabel(text: tr("ДАЛІ", "UP NEXT"))
            Text(tr("Обленерго ще не опублікувало графік на сьогодні", "The utility hasn't published today's schedule"))
                .font(.subheadline)
                .tracking(0.06)
                .foregroundStyle(.secondary)
        }
    }

    private func eventsList(_ events: [UpNextEvent], compact: Bool) -> some View {
        ForEach(events, id: \.self) { ev in
            EventBlock(color: PowerState?.some(ev.state).color, cornerRadius: 4, spacing: 3) {
                VStack(alignment: .leading, spacing: compact ? 0 : 2) {
                    Text(ev.title).font(.subheadline.weight(.semibold)).tracking(0.06)
                        .frame(height: compact ? 11 : 14)
                    Text(ev.time).font(.subheadline).tracking(0.06)
                        .frame(height: compact ? 11 : 14)
                }
                .lineLimit(1)
            }
        }
    }

    @ViewBuilder private var summaryRow: some View {
        if let text = upNext?.summary, let snapshot = entry.snapshot, let queueId, let upNext {
            let state = UpNext.summaryState(snapshot: snapshot, queue: queueId, now: entry.date, upNext: upNext)
            HStack(spacing: 3) {
                Capsule().fill(state.map { PowerState?.some($0).color } ?? Color.secondary).frame(width: 3, height: 12)
                Text(text).font(.subheadline).tracking(0.06).lineLimit(1)
            }
            .frame(height: 12)
            .padding(.leading, 3)
        }
    }

    // MARK: Background

    /// The background for `containerBackground`. A separate View: it reads the theme itself, because the background is built outside
    /// the `body` of this View, and `@Environment` has no value there yet (always the light theme).
    var background: some View { MediumOutageBackground(kind: kind) }
}

/// The design background as one opaque layer. In Figma, this is a #1C1C1E base (white in the light theme)
/// and a status color gradient on it with 24 % opacity (12 % in the light theme). Here, the colors are mixed in advance:
/// macOS can compose the semi-transparent widget background layers differently, and the color became lighter.
struct MediumOutageBackground: View {
    let kind: MediumOutageView.Kind
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        let base: UInt32 = dark ? 0x1C1C1E : 0xFFFFFF
        let alpha = dark ? 0.24 : 0.12
        let stops = kind.gradientHex
        LinearGradient(colors: [Color(blending: stops.0, over: base, alpha: alpha),
                                Color(blending: stops.1, over: base, alpha: alpha)],
                       startPoint: .top, endPoint: .bottom)
    }
}

extension MediumOutageView.Kind {
    var color: Color {
        switch self {
        case .on: .green
        case .maybe: .orange
        case .off, .emergency: .red
        case .noSchedule: .gray
        }
    }

    var emoji: String {
        switch self {
        case .on: "💡"
        case .maybe: "🤞"
        case .off: "🔦"
        case .emergency: "🚨"
        case .noSchedule: "❔"
        }
    }

    var title: String {
        switch self {
        case .on: tr("Світло є", "Power On")
        case .maybe: tr("Можливе відключення", "Possible Outage")
        case .off: tr("Світла немає", "Power Out")
        case .emergency: tr("Аварійне", "Emergency")
        case .noSchedule: tr("Немає графіка", "No Schedule")
        }
    }

    /// The gradient colors from Figma (top, bottom).
    var gradientHex: (UInt32, UInt32) {
        switch self {
        case .on: (0x0A3A1C, 0x1D7A3A)
        case .maybe: (0x3D2604, 0x8F5A04)
        case .off: (0x3A0C0C, 0x7E1A1A)
        case .emergency: (0x33040F, 0xA10E22)
        case .noSchedule: (0x2A2A2C, 0x4A4A4E)
        }
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }

    /// An opaque color, equal to `top` with opacity `alpha` on `base` (usual sRGB blending, as in Figma).
    init(blending top: UInt32, over base: UInt32, alpha: Double) {
        func c(_ v: UInt32, _ shift: UInt32) -> Double { Double((v >> shift) & 0xFF) / 255 }
        func mix(_ shift: UInt32) -> Double { c(top, shift) * alpha + c(base, shift) * (1 - alpha) }
        self.init(.sRGB, red: mix(16), green: mix(8), blue: mix(0))
    }
}

// MARK: - Parts

/// "GROUP 3.1", "UP NEXT", "TOMORROW": 11 pt Semibold, secondary color.
private struct SectionLabel: View {
    let text: String
    var body: some View {
        Text(text).font(.subheadline.weight(.semibold)).tracking(0.06).foregroundStyle(.secondary).lineLimit(1)
            .frame(height: 14)
    }
}

/// An event as in Calendar: a tinted background of the color, a 3 pt pill with a 3 pt inset.
private struct EventBlock<Content: View>: View {
    let color: Color
    let cornerRadius: CGFloat
    let spacing: CGFloat
    var fill = false
    @ViewBuilder let content: Content

    var body: some View {
        content
            .padding(.leading, 3 + spacing)
            .frame(maxWidth: .infinity, maxHeight: fill ? .infinity : nil, alignment: .leading)
            .padding(3)
            // The pill is an overlay on the full block height minus the 3 pt inset. Thus, the content sets the height.
            .overlay(alignment: .leading) { Capsule().fill(color).frame(width: 3).padding(3) }
            .background(color.opacity(0.24), in: RoundedRectangle(cornerRadius: cornerRadius))
    }
}

/// 48 colored slots of the day. The current slot has full opacity and a 1 pt outline.
private struct DayStrip: View {
    let day: DaySchedule?
    let queueId: Int?
    let now: Int

    var body: some View {
        VStack(spacing: 4) {
            HStack(spacing: 1) {
                ForEach(0..<Kyiv.slotsPerDay, id: \.self) { i in
                    let state: PowerState? = day.flatMap { d in queueId.map { d.power(queue: $0, slot: i) } }
                    RoundedRectangle(cornerRadius: 2)
                        .fill(state.color.opacity(day == nil ? 0.3 : (i == now ? 1 : 0.85)))
                        .overlay {
                            if i == now, day != nil {
                                RoundedRectangle(cornerRadius: 2).strokeBorder(Color.primary, lineWidth: 1)
                            }
                        }
                }
            }
            .frame(height: 14)
            HStack {
                let marks = WidgetText.hourMarks()
                ForEach(marks.indices, id: \.self) { i in
                    if i > 0 { Spacer(minLength: 0) }
                    Text(marks[i])
                }
            }
            .font(.subheadline.weight(.medium))
            .tracking(0.06)
            .foregroundStyle(.secondary)
            .frame(height: 12)
        }
    }
}
