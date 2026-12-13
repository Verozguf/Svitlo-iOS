import WidgetKit
import SwiftUI
import AppIntents
import ActivityKit

// Віджети «Світла» і Live Activity. Графік віджет бере сам із сервера (той самий /api/schedule, що й сайт),
// а чергу вибирають у налаштуваннях віджета: утримуйте віджет → «Змінити віджет».

@main
struct SvitloWidgets: WidgetBundle {
    init() { AppFont.register() }
    var body: some Widget {
        StatusWidget()
        TwoWidget()
        SvitloLive()
    }
}

// MARK: - Вибір черги

enum QueueOpt: String, AppEnum {
    case q11 = "1.1", q12 = "1.2", q21 = "2.1", q22 = "2.2", q31 = "3.1", q32 = "3.2"
    case q41 = "4.1", q42 = "4.2", q51 = "5.1", q52 = "5.2", q61 = "6.1", q62 = "6.2"
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Черга"
    static var caseDisplayRepresentations: [QueueOpt: DisplayRepresentation] = [
        .q11: "1.1", .q12: "1.2", .q21: "2.1", .q22: "2.2", .q31: "3.1", .q32: "3.2",
        .q41: "4.1", .q42: "4.2", .q51: "5.1", .q52: "5.2", .q61: "6.1", .q62: "6.2",
    ]
}

struct PickQueue: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "Графік"
    static var description = IntentDescription("Черга і назва для віджета")
    @Parameter(title: "Черга", default: .q31) var queue: QueueOpt
    @Parameter(title: "Назва", default: "Дім") var name: String
}

struct PickTwo: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "Два графіки"
    static var description = IntentDescription("Дві черги в одному віджеті")
    @Parameter(title: "Черга 1", default: .q31) var queue: QueueOpt
    @Parameter(title: "Назва 1", default: "Дім") var name: String
    @Parameter(title: "Черга 2", default: .q42) var queue2: QueueOpt
    @Parameter(title: "Назва 2", default: "Батьки") var name2: String
}

// MARK: - Стан на момент часу

struct QState {
    let name: String
    let q: String
    let v: Int
    let since: Date
    let next: Change?
    let today: DayM?
    var at: Date = Date()

    static func at(_ doc: Doc?, q: String, name: String, _ t: Date) -> QState {
        let map = Sched.dayMap(doc, q)
        let v = Sched.valAt(map, t)
        return QState(name: name, q: q, v: v, since: Sched.prevChange(map, t),
                      next: v == -1 ? nil : Sched.nextChange(map, t), today: map[K.key(t)], at: t)
    }
    var who: String { name.isEmpty ? "Черга " + q : name + " · черга " + q }
    var short: String {
        guard let n = next, n.v != -1 else { return v == -1 ? "графіка немає" : "змін більше немає" }
        return (n.v == 0 ? "дадуть " : "вимкнуть ") + (K.dayDiff(n.t, at) > 0 ? "завтра о " : "о ") + K.tm(n.t)
    }
}

struct Entry: TimelineEntry {
    let date: Date
    let items: [QState]
    let failed: Bool
}

/// Записи на кожну зміну стану: віджет перемикає колір сам, навіть без інтернету
func timeline(_ doc: Doc?, _ qs: [(String, String)], failed: Bool) -> Timeline<Entry> {
    let now = Date()
    var points: [Date] = [now]
    for (q, _) in qs {
        for c in Sched.changes(Sched.dayMap(doc, q), from: now, limit: 8) { points.append(c.t) }
    }
    // ще кожні 15 хв на 6 год — щоб рухалась позначка «зараз» на смужці і мінявся день опівночі
    for i in 1...24 { points.append(now.addingTimeInterval(Double(i) * 900)) }
    let ts = Array(Set(points)).sorted().prefix(48)
    let entries = ts.map { t in Entry(date: t, items: qs.map { QState.at(doc, q: $0.0, name: $0.1, t) }, failed: failed) }
    return Timeline(entries: entries, policy: .after(now.addingTimeInterval(failed ? 10 * 60 : 30 * 60)))
}

private let cacheKey = "widget.doc"
func loadDoc() async -> (Doc?, Bool) {
    if let d = try? await Sched.fetch() {
        if let data = try? JSONEncoder().encode(d) { UserDefaults.standard.set(data, forKey: cacheKey) }
        return (d, false)
    }
    let cached = UserDefaults.standard.data(forKey: cacheKey).flatMap { try? JSONDecoder().decode(Doc.self, from: $0) }
    return (cached, true)
}

// MARK: - Один графік: малий, на екрані блокування

struct OneProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> Entry { sample() }
    func snapshot(for c: PickQueue, in context: Context) async -> Entry {
        if context.isPreview { return sample() }
        let (doc, f) = await loadDoc()
        return Entry(date: Date(), items: [QState.at(doc, q: c.queue.rawValue, name: c.name, Date())], failed: f)
    }
    func timeline(for c: PickQueue, in context: Context) async -> Timeline<Entry> {
        let (doc, f) = await loadDoc()
        return SvitloWidgetsTimeline(doc, [(c.queue.rawValue, c.name)], f)
    }
    func sample() -> Entry {
        let now = Date()
        return Entry(date: now, items: [QState(name: "Дім", q: "3.2", v: 0, since: now.addingTimeInterval(-3600),
                                               next: Change(t: now.addingTimeInterval(6130), v: 1), today: nil)], failed: false)
    }
}

func SvitloWidgetsTimeline(_ doc: Doc?, _ qs: [(String, String)], _ f: Bool) -> Timeline<Entry> { timeline(doc, qs, failed: f) }

struct StatusWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "svitlo.one", intent: PickQueue.self, provider: OneProvider()) { e in
            OneViewWrap(e: e)
        }
        .configurationDisplayName("Світло")
        .description("Стан світла і відлік до зміни. Чергу виберіть у «Змінити віджет».")
        .supportedFamilies([.systemSmall, .accessoryRectangular, .accessoryCircular, .accessoryInline])
        .contentMarginsDisabled()
    }
}

struct OneView: View {
    @Environment(\.widgetFamily) var family
    let e: Entry

    var body: some View {
        let s = e.items.first ?? QState(name: "", q: "3.1", v: -1, since: Date(), next: nil, today: nil)
        if family == .accessoryInline {
            if let n = s.next, n.v != -1 {
                Text("\(s.v == 0 ? "💡" : "🔌") \(s.v == 0 ? "до" : "дадуть о") \(K.tm(n.t))")
            } else {
                Text(Sched.label(s.v))
            }
        } else {
            rest
        }
    }
}

struct OneViewWrap: View {
    let e: Entry
    @Environment(\.widgetFamily) var family
    var body: some View {
        let s = e.items.first ?? QState(name: "", q: "3.1", v: -1, since: Date(), next: nil, today: nil)
        if family == .systemSmall {
            OneView(e: e).containerBackground(for: .widget) { Theme.heroBG(s.v) }
        } else {
            OneView(e: e).containerBackground(for: .widget) { Color.clear }
        }
    }
}

extension OneView {
    @ViewBuilder var rest: some View {
        let s = e.items.first ?? QState(name: "", q: "3.1", v: -1, since: Date(), next: nil, today: nil)
        switch family {
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                if let n = s.next {
                    ProgressView(timerInterval: s.since...max(n.t, s.since.addingTimeInterval(60)), countsDown: true) { EmptyView() } currentValueLabel: {
                        Image(systemName: s.v == 0 ? "lightbulb.fill" : "lightbulb.slash")
                    }
                    .progressViewStyle(.circular)
                } else {
                    Image(systemName: s.v == 0 ? "lightbulb.fill" : s.v == 1 ? "lightbulb.slash" : "questionmark")
                }
            }
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 1) {
                Text(s.who).font(.system(size: 12, weight: .semibold)).opacity(0.8).lineLimit(1)
                Text(Sched.label(s.v)).font(AppFont.unbounded(15)).lineLimit(1).minimumScaleFactor(0.7)
                if let n = s.next {
                    HStack(spacing: 4) {
                        Text(timerInterval: Date()...max(n.t, Date()), countsDown: true)
                            .font(.system(size: 13, weight: .bold).monospacedDigit())
                            .frame(maxWidth: 64, alignment: .leading)
                        Text(s.short).font(.system(size: 12, weight: .medium)).lineLimit(1)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        default:
            Tile(s: s, failed: e.failed)
        }
    }
}

/// Плитка як на сайті (.wprev): жовта — світло є, синя — немає
struct Tile: View {
    let s: QState
    var failed = false
    var compact = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(s.who).font(AppFont.manrope(12, .bold)).opacity(0.85).lineLimit(1)
            Text(Sched.label(s.v)).font(AppFont.unbounded(compact ? 16 : 19)).lineLimit(2).minimumScaleFactor(0.7)
                .padding(.top, 2)
            Spacer(minLength: 2)
            if let n = s.next {
                Text(timerInterval: Date()...max(n.t, Date()), countsDown: true)
                    .font(AppFont.unbounded(compact ? 20 : 24, .medium).monospacedDigit())
                    .lineLimit(1).minimumScaleFactor(0.6)
                Text(s.short).font(AppFont.manrope(12, .bold)).lineLimit(1).minimumScaleFactor(0.8)
            } else {
                Text(s.v == -1 ? "Графік ще не опубліковано" : "Змін за графіком більше немає")
                    .font(AppFont.manrope(12, .bold)).lineLimit(2)
            }
            MiniBar(m: s.today, at: s.at).frame(height: 8).padding(.top, 6)
            if failed { Text("немає зв’язку").font(AppFont.manrope(10, .bold)).opacity(0.6).padding(.top, 2) }
        }
        .foregroundColor(Theme.heroInk(s.v))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(14)
    }
}

struct MiniBar: View {
    let m: DayM?
    var at: Date = Date()
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                if let m {
                    Theme.y
                    ForEach(Array(m.off.enumerated()), id: \.offset) { _, o in
                        Theme.b.frame(width: max(1, CGFloat(o[1] - o[0]) / 1440 * g.size.width))
                            .offset(x: CGFloat(o[0]) / 1440 * g.size.width)
                    }
                    Color(hex: 0x111111).frame(width: 2).offset(x: CGFloat(K.minute(at)) / 1440 * g.size.width - 1)
                } else {
                    Color.gray.opacity(0.25)
                }
            }
            .clipShape(Capsule())
            .overlay(Capsule().stroke(Color.primary.opacity(0.25), lineWidth: 1))
        }
    }
}

// MARK: - Два графіки: середній віджет

struct TwoProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> Entry { sample() }
    func snapshot(for c: PickTwo, in context: Context) async -> Entry {
        if context.isPreview { return sample() }
        let (doc, f) = await loadDoc()
        return Entry(date: Date(), items: [QState.at(doc, q: c.queue.rawValue, name: c.name, Date()),
                                           QState.at(doc, q: c.queue2.rawValue, name: c.name2, Date())], failed: f)
    }
    func timeline(for c: PickTwo, in context: Context) async -> Timeline<Entry> {
        let (doc, f) = await loadDoc()
        return SvitloWidgetsTimeline(doc, [(c.queue.rawValue, c.name), (c.queue2.rawValue, c.name2)], f)
    }
    func sample() -> Entry {
        let now = Date()
        return Entry(date: now, items: [
            QState(name: "Дім", q: "3.2", v: 0, since: now.addingTimeInterval(-3600), next: Change(t: now.addingTimeInterval(6130), v: 1), today: nil),
            QState(name: "Батьки", q: "4.2", v: 1, since: now.addingTimeInterval(-3600), next: Change(t: now.addingTimeInterval(1503), v: 0), today: nil),
        ], failed: false)
    }
}

struct TwoWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "svitlo.two", intent: PickTwo.self, provider: TwoProvider()) { e in
            HStack(spacing: 0) {
                ForEach(Array(e.items.enumerated()), id: \.offset) { _, s in
                    Tile(s: s, failed: e.failed, compact: true).background(Theme.heroBG(s.v))
                }
            }
            .containerBackground(for: .widget) { Theme.card }
        }
        .configurationDisplayName("Світло · два графіки")
        .description("Дім і батьки поруч: стан і відлік для двох черг.")
        .supportedFamilies([.systemMedium])
        .contentMarginsDisabled()
    }
}

// MARK: - Live Activity: Динамічний острів і екран блокування

struct SvitloLive: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: SvitloAttributes.self) { ctx in
            LockView(a: ctx.attributes, s: ctx.state)
                .activityBackgroundTint(Theme.heroBG(ctx.state.v))
                .activitySystemActionForegroundColor(Theme.heroInk(ctx.state.v))
        } dynamicIsland: { ctx in
            let s = ctx.state
            let tint: Color = s.v == 1 ? Color(hex: 0x86b6ff) : Theme.y
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 6) {
                        Image(systemName: s.v == 0 ? "lightbulb.fill" : s.v == 1 ? "lightbulb.slash.fill" : "lightbulb")
                            .foregroundColor(tint)
                        Text(Sched.label(s.v)).font(AppFont.unbounded(15)).foregroundColor(tint).lineLimit(1).minimumScaleFactor(0.7)
                    }
                    .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if let u = s.until {
                        Text(timerInterval: Date()...max(u, Date()), countsDown: true)
                            .font(AppFont.unbounded(17, .medium).monospacedDigit())
                            .foregroundColor(tint)
                            .multilineTextAlignment(.trailing)
                            .frame(maxWidth: 96)
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("\(ctx.attributes.name) · черга \(ctx.attributes.q) · \(s.nextText)")
                            .font(AppFont.manrope(13, .bold)).foregroundColor(.white.opacity(0.85)).lineLimit(1)
                        if let u = s.until, u > s.since {
                            ProgressView(timerInterval: s.since...u, countsDown: false) { EmptyView() } currentValueLabel: { EmptyView() }
                                .tint(tint)
                        }
                    }
                    .padding(.horizontal, 4)
                }
            } compactLeading: {
                Image(systemName: s.v == 0 ? "lightbulb.fill" : s.v == 1 ? "lightbulb.slash.fill" : "lightbulb")
                    .foregroundColor(tint)
            } compactTrailing: {
                if let u = s.until {
                    Text(timerInterval: Date()...max(u, Date()), countsDown: true)
                        .font(.system(size: 14, weight: .semibold).monospacedDigit())
                        .foregroundColor(tint)
                        .frame(maxWidth: 56)
                } else {
                    Text(s.v == 0 ? "є" : s.v == 1 ? "нема" : "—").foregroundColor(tint)
                }
            } minimal: {
                Image(systemName: s.v == 0 ? "lightbulb.fill" : "lightbulb.slash.fill").foregroundColor(tint)
            }
            .keylineTint(tint)
        }
    }
}

struct LockView: View {
    let a: SvitloAttributes
    let s: SvitloAttributes.ContentState

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(a.name) · черга \(a.q)").font(AppFont.manrope(13, .bold)).opacity(0.85)
                Text(Sched.label(s.v)).font(AppFont.unbounded(24))
                if let u = s.until {
                    Text(timerInterval: Date()...max(u, Date()), countsDown: true)
                        .font(AppFont.unbounded(30, .medium).monospacedDigit())
                }
                Text(s.nextText).font(AppFont.manrope(14, .bold))
                if let u = s.until, u > s.since {
                    ProgressView(timerInterval: s.since...u, countsDown: false) { EmptyView() } currentValueLabel: { EmptyView() }
                        .tint(Theme.heroInk(s.v))
                        .padding(.top, 4)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: s.v == 0 ? "lightbulb.fill" : s.v == 1 ? "lightbulb.slash.fill" : "lightbulb")
                .font(.system(size: 44, weight: .semibold))
        }
        .foregroundColor(Theme.heroInk(s.v))
        .padding(16)
    }
}
