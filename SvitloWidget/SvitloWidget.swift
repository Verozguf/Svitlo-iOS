import WidgetKit
import SwiftUI
import AppIntents

@main
struct SvitloWidgetBundle: WidgetBundle {
    var body: some Widget {
        StatusWidget()
        SvitloLiveActivity()
    }
}

// ---------- налаштування віджета: черга і назва ----------
enum QueueOption: String, AppEnum {
    case q11 = "1.1", q12 = "1.2", q21 = "2.1", q22 = "2.2", q31 = "3.1", q32 = "3.2"
    case q41 = "4.1", q42 = "4.2", q51 = "5.1", q52 = "5.2", q61 = "6.1", q62 = "6.2"

    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Черга"
    static var caseDisplayRepresentations: [QueueOption: DisplayRepresentation] = [
        .q11: "1.1", .q12: "1.2", .q21: "2.1", .q22: "2.2", .q31: "3.1", .q32: "3.2",
        .q41: "4.1", .q42: "4.2", .q51: "5.1", .q52: "5.2", .q61: "6.1", .q62: "6.2",
    ]
}

struct QueueIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "Черга"
    static var description = IntentDescription("Оберіть чергу і назву графіка.")

    @Parameter(title: "Черга", default: .q31)
    var queue: QueueOption

    @Parameter(title: "Назва", default: "Дім")
    var name: String
}

// ---------- дані ----------
struct StatusEntry: TimelineEntry {
    let date: Date
    let name: String
    let queue: String
    let schedule: QueueSchedule?
}

enum WidgetCache {
    static func save(_ s: QueueSchedule) {
        if let d = try? JSONEncoder().encode(s) { UserDefaults.standard.set(d, forKey: "w." + s.queue) }
    }
    static func load(_ q: String) -> QueueSchedule? {
        UserDefaults.standard.data(forKey: "w." + q).flatMap { try? JSONDecoder().decode(QueueSchedule.self, from: $0) }
    }
}

struct Provider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> StatusEntry {
        StatusEntry(date: Date(), name: "Дім", queue: "3.1", schedule: .sample)
    }

    func snapshot(for configuration: QueueIntent, in context: Context) async -> StatusEntry {
        let q = configuration.queue.rawValue
        var s: QueueSchedule? = .sample
        if !context.isPreview { s = await load(q) ?? .sample }
        return StatusEntry(date: Date(), name: configuration.name, queue: q, schedule: s)
    }

    func timeline(for configuration: QueueIntent, in context: Context) async -> Timeline<StatusEntry> {
        let q = configuration.queue.rawValue
        let s = await load(q)
        let now = Date()
        var entries = [StatusEntry(date: now, name: configuration.name, queue: q, schedule: s)]
        // окремий запис на кожну зміну стану, щоб віджет перемикався вчасно навіть без інтернету
        if let s {
            var t = now
            for _ in 0..<16 {
                guard let n = s.nextChange(after: t) else { break }
                t = n.at
                entries.append(StatusEntry(date: n.at, name: configuration.name, queue: q, schedule: s))
            }
        }
        return Timeline(entries: entries, policy: .after(now.addingTimeInterval(20 * 60)))
    }

    private func load(_ q: String) async -> QueueSchedule? {
        if let s = try? await API.fetchPublic(queue: q) { WidgetCache.save(s); return s }
        return WidgetCache.load(q)
    }
}

// ---------- вигляд ----------
struct StatusWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "SvitloStatus", intent: QueueIntent.self, provider: Provider()) { entry in
            StatusView(e: entry)
        }
        .configurationDisplayName("Світло")
        .description("Чи є світло зараз і коли зміниться.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryCircular, .accessoryInline])
        .contentMarginsDisabled()
    }
}

struct StatusView: View {
    @Environment(\.widgetFamily) private var family
    let e: StatusEntry

    private var v: Int? { e.schedule?.value(at: e.date) }
    private var next: (at: Date, value: Int?)? { e.schedule?.nextChange(after: e.date) }
    private var light: Bool { v == 0 }
    private var title: String { v == 0 ? "Світло є" : v == 1 ? "Світла немає" : e.schedule == nil ? "Немає зв’язку" : "Немає графіка" }
    private var bg: Color { v == 0 ? .svYellow : v == 1 ? .svNavy : Color(white: 0.32) }
    private var fg: Color { v == 0 ? .svInk : .white }
    private var icon: String { v == 0 ? "lightbulb.max.fill" : v == 1 ? "lightbulb.slash.fill" : "lightbulb" }

    private var nextLine: String {
        guard let n = next else { return v == nil ? "графік не опубліковано" : "без змін" }
        let day = Kyiv.isSameDay(n.at, e.date) ? "" : " завтра"
        switch n.value {
        case 1: return "вимкнуть\(day) о \(Kyiv.hm(n.at))"
        case 0: return "дадуть\(day) о \(Kyiv.hm(n.at))"
        default: return "графік до \(Kyiv.hm(n.at))"
        }
    }

    private var isAccessory: Bool {
        switch family {
        case .accessoryInline, .accessoryCircular, .accessoryRectangular: return true
        default: return false
        }
    }

    var body: some View {
        content
            .containerBackground(for: .widget) {
                if isAccessory { Color.clear } else {
                    LinearGradient(colors: [bg, bg.opacity(0.85)], startPoint: .top, endPoint: .bottom)
                }
            }
    }

    @ViewBuilder private var content: some View {
        switch family {
        case .accessoryInline:
            Label("\(title) · \(nextLine)", systemImage: icon)
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                VStack(spacing: 1) {
                    Image(systemName: icon).font(.system(size: 16, weight: .semibold))
                    if let n = next { Text(Kyiv.hm(n.at)).font(.system(size: 13, weight: .bold)).monospacedDigit() }
                }
            }
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 1) {
                Label(title, systemImage: icon).font(.headline).widgetAccentable()
                if let n = next {
                    Text(timerInterval: e.date...n.at, countsDown: true).font(.body.monospacedDigit())
                    Text(nextLine).font(.caption)
                } else {
                    Text(nextLine).font(.caption)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        case .systemMedium:
            HStack(alignment: .top, spacing: 14) {
                statusColumn
                VStack(alignment: .leading, spacing: 6) {
                    Text("Сьогодні без світла").font(.caption.weight(.bold)).opacity(0.75)
                    if let L = e.schedule?.today {
                        if L.isEmpty { Text("відключень немає").font(.subheadline.weight(.semibold)) }
                        ForEach(L.prefix(4), id: \.self) { x in
                            let past = e.schedule.map { $0.dayStart.addingTimeInterval(Double(x.b) * 60) <= e.date } ?? false
                            Text("\(Kyiv.hm(minutes: x.a))–\(Kyiv.hm(minutes: x.b))")
                                .font(.subheadline.weight(.semibold).monospacedDigit())
                                .opacity(past ? 0.45 : 1)
                                .strikethrough(past)
                        }
                    } else {
                        Text("ще не опубліковано").font(.subheadline)
                    }
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(16)
            .foregroundStyle(fg)
        default:
            statusColumn
                .padding(14)
                .foregroundStyle(fg)
        }
    }

    private var statusColumn: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 13, weight: .bold))
                Text("\(e.name) · \(e.queue)").font(.caption.weight(.bold)).lineLimit(1)
            }
            .opacity(0.8)
            Text(title).font(.system(size: 21, weight: .heavy, design: .rounded)).lineLimit(2).minimumScaleFactor(0.7)
            Spacer(minLength: 0)
            if let n = next {
                Text(timerInterval: e.date...n.at, countsDown: true)
                    .font(.system(size: 26, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.6)
            }
            Text(nextLine).font(.caption.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
            if let s = e.schedule {
                DayBar(intervals: s.today, now: e.date, dayStart: s.dayStart,
                       light: v == 0 ? Color.white.opacity(0.85) : .svYellow, off: v == 0 ? .svBlue : Color(red: 0.35, green: 0.55, blue: 1))
                    .frame(height: 9)
                    .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

// ---------- живий відлік ----------
struct SvitloLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: SvitloAttributes.self) { ctx in
            LockScreenView(attr: ctx.attributes, st: ctx.state)
                .activityBackgroundTint(ctx.state.light ? Color.svYellow : Color.svNavy)
                .activitySystemActionForegroundColor(ctx.state.light ? Color.svInk : .white)
        } dynamicIsland: { ctx in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label(ctx.state.light ? "Світло є" : "Немає світла",
                          systemImage: ctx.state.light ? "lightbulb.max.fill" : "lightbulb.slash.fill")
                        .font(.headline)
                        .foregroundStyle(ctx.state.light ? Color.svYellow : .white)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(timerInterval: range(ctx.state), countsDown: true)
                        .font(.title2.weight(.semibold).monospacedDigit())
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: 110)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    Text("\(ctx.attributes.name) · черга \(ctx.attributes.queue) · \(ctx.state.nextText)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } compactLeading: {
                Image(systemName: ctx.state.light ? "lightbulb.max.fill" : "lightbulb.slash.fill")
                    .foregroundStyle(ctx.state.light ? Color.svYellow : .white)
            } compactTrailing: {
                Text(timerInterval: range(ctx.state), countsDown: true)
                    .monospacedDigit()
                    .frame(maxWidth: 58)
            } minimal: {
                Image(systemName: ctx.state.light ? "lightbulb.max.fill" : "lightbulb.slash.fill")
                    .foregroundStyle(ctx.state.light ? Color.svYellow : .white)
            }
        }
    }
}

private func range(_ st: SvitloAttributes.ContentState) -> ClosedRange<Date> {
    let a = min(st.since, st.changeAt)
    return a...st.changeAt
}

struct LockScreenView: View {
    let attr: SvitloAttributes
    let st: SvitloAttributes.ContentState

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: st.light ? "lightbulb.max.fill" : "lightbulb.slash.fill")
                .font(.system(size: 30, weight: .semibold))
            VStack(alignment: .leading, spacing: 2) {
                Text(st.light ? "Світло є" : "Світла немає").font(.headline)
                Text("\(attr.name) · черга \(attr.queue)").font(.caption).opacity(0.75)
                Text(st.nextText).font(.caption.weight(.semibold))
            }
            Spacer()
            Text(timerInterval: range(st), countsDown: true)
                .font(.system(size: 30, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .multilineTextAlignment(.trailing)
                .frame(maxWidth: 130)
        }
        .padding(16)
        .foregroundStyle(st.light ? Color.svInk : .white)
    }
}
