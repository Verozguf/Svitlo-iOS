import WidgetKit
import SwiftUI
import AppIntents
import ActivityKit

// Віджети «Світла» — той самий вигляд, що й віджет сайту (public/widget-core.js у Verozguf/Svitlo):
// малий / середній / великий, до 4 графіків плитками, сніг узимку, смуга дня зі сніжною шапкою,
// круглий і прямокутний на екрані блокування. Графік віджет бере сам (/api/schedule, як сайт),
// а черги вибирають у налаштуваннях віджета: утримуйте віджет → «Змінити віджет».

@main
struct SvitloWidgets: WidgetBundle {
    init() { AppFont.register() }
    var body: some Widget {
        StatusWidget()
        SvitloLive()
        if #available(iOS 18.0, *) { SvitloControl() }
    }
}

// MARK: - Вибір черг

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
    static var title: LocalizedStringResource = "Графіки"
    static var description = IntentDescription("Одна чи кілька черг. Середній віджет покаже два графіки, великий — до чотирьох.")
    @Parameter(title: "Черга", default: .q31) var queue: QueueOpt
    @Parameter(title: "Назва", default: "Дім") var name: String
    @Parameter(title: "Черга 2") var queue2: QueueOpt?
    @Parameter(title: "Назва 2", default: "") var name2: String
    @Parameter(title: "Черга 3") var queue3: QueueOpt?
    @Parameter(title: "Назва 3", default: "") var name3: String
    @Parameter(title: "Черга 4") var queue4: QueueOpt?
    @Parameter(title: "Назва 4", default: "") var name4: String
    @Parameter(title: "Код датчика вдома", description: "Той самий код, що в програмі. Тоді віджет покаже, чи є світло вдома насправді.", default: "") var powerKey: String

    var list: [(String, String)] {
        var o = [(queue.rawValue, name)]
        if let q = queue2 { o.append((q.rawValue, name2)) }
        if let q = queue3 { o.append((q.rawValue, name3)) }
        if let q = queue4 { o.append((q.rawValue, name4)) }
        return o
    }
}

private let cacheKey = "widget.doc"
/// Кілька віджетів і кнопка в Пункті керування оновлюються разом: графік, узятий щойно (до 2 хв тому),
/// беремо зі сховища. Кнопка «↻» завжди качає новий сама (RefreshWidget).
func loadDoc() async -> (Doc?, Bool) {
    let ud = UserDefaults.standard
    let cached: () -> Doc? = { ud.data(forKey: cacheKey).flatMap { try? JSONDecoder().decode(Doc.self, from: $0) } }
    if let at = widgetGot() {
        let age = Date().timeIntervalSince(at)
        if age >= 0 && age < 120, let d = cached() { return (d, false) }
    }
    if let d = try? await Sched.fetch(saved: cached()) {
        if let data = try? JSONEncoder().encode(d) {
            ud.set(data, forKey: cacheKey)
            ud.set(Date().timeIntervalSince1970, forKey: "widget.at")
        }
        return (d, false)
    }
    return (cached(), true)
}
/// коли графік востаннє справді взято з мережі
func widgetGot() -> Date? {
    let t = UserDefaults.standard.double(forKey: "widget.at")
    return t > 0 ? Date(timeIntervalSince1970: t) : nil
}

/// Стан датчика вдома (лише з кодом): «Вдома світла немає з 18:20»; nil — коду немає або стан невідомий
func loadHome(_ key: String) async -> String? {
    let key = key.trimmingCharacters(in: .whitespaces)
    guard !key.isEmpty else { return nil }
    struct P: Decodable { var configured: Bool?; var on: Bool?; var since: Double? }
    guard let d = await Net.power(key), let p = try? JSONDecoder().decode(P.self, from: d), p.configured == true else { return nil }
    guard let on = p.on, let since = p.since else { return "Вдома: датчик не на зв’язку" }
    return homeText(on: on, since: since)
}

struct Provider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> Entry { sample(2) }
    func snapshot(for c: PickQueue, in context: Context) async -> Entry {
        if context.isPreview { return sample(context.family == .systemSmall ? 1 : c.list.count) }
        async let h = loadHome(c.powerKey)      // обидва запити разом: iOS дає віджету мало часу
        let (doc, s) = await loadDoc()
        let home = await h
        let (sel, key) = widgetSel(c.list)
        var items = c.list.map { QState.at(doc, q: $0.0, name: $0.1, Date(), stale: s) }
        for i in items.indices { items[i].got = widgetGot() }
        if !items.isEmpty { items[0].home = home }
        return Entry(date: Date(), items: items, sel: sel, key: key)
    }
    func timeline(for c: PickQueue, in context: Context) async -> Timeline<Entry> {
        async let h = loadHome(c.powerKey)      // обидва запити разом: iOS дає віджету мало часу
        let (doc, s) = await loadDoc()
        let home = await h
        reloadControls()
        return SvitloTimeline(doc, c.list, s, home: home, got: widgetGot(), steps: context.family != .accessoryInline)
    }
    func sample(_ n: Int) -> Entry {
        let now = Date(), k = K.minute(now)
        let a = [[max(0, k - 90), k + 102], [k + 400, min(1440, k + 640)]].filter { $0[1] > $0[0] }
        let one = QState(name: "Дім", q: "3.1", v: 0, since: now.addingTimeInterval(-3600),
                         next: Change(t: now.addingTimeInterval(6130), v: 1), today: [[0, 180], [k + 102, min(1440, k + 342)]],
                         tomorrow: [[360, 540]])
        let two = QState(name: "Батьки", q: "4.2", v: 1, since: now.addingTimeInterval(-5400),
                         next: Change(t: now.addingTimeInterval(1503), v: 0), today: a, tomorrow: nil)
        return Entry(date: now, items: Array([one, two, one, two].prefix(max(1, min(4, n)))))
    }
}

func SvitloTimeline(_ doc: Doc?, _ qs: [(String, String)], _ s: Bool, home: String?, got: Date?, steps: Bool) -> Timeline<Entry> {
    timeline(doc, qs, stale: s, home: home, got: got, steps: steps)
}

struct StatusWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "svitlo.one", intent: PickQueue.self, provider: Provider()) { e in
            WidgetRoot(e: e).widgetURL(e.url)
        }
        .configurationDisplayName("Світло")
        .description("Стан світла, відлік і графік на день. Черги — у «Змінити віджет»: середній покаже два графіки, великий — до чотирьох, а на малому їх перемикає кнопка.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .accessoryRectangular, .accessoryCircular, .accessoryInline])
        .contentMarginsDisabled()
    }
}

// MARK: - Live Activity: Динамічний острів і екран блокування

struct SvitloLive: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: SvitloAttributes.self) { ctx in
            LiveContent(a: ctx.attributes, s: ctx.state)
        } dynamicIsland: { ctx in
            SvitloLive.island(ctx)
        }
        .watchFamily()
    }

    static func island(_ ctx: ActivityViewContext<SvitloAttributes>) -> DynamicIsland {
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
                        .font(AppFont.manrope(13, .bold)).foregroundColor(.white.opacity(0.85)).lineLimit(s.v == -1 ? 2 : 1)
                    if let h = s.home {
                        Text(h).font(AppFont.manrope(13, .bold)).foregroundColor(.white.opacity(0.85)).lineLimit(1)
                    }
                    if let u = s.until, u > s.since {
                        ProgressView(timerInterval: s.since...u, countsDown: false) { EmptyView() } currentValueLabel: { EmptyView() }
                            .tint(tint)
                    }
                    if s.winter == true { LiveGarland(lit: s.v != 1).frame(height: 16) }
                }
                .padding(.horizontal, 4)
                .background { if s.winter == true { SnowLayer(seed: 5).snowFade().opacity(0.7) } }
            }
        } compactLeading: {
            HStack(spacing: 2) {
                Image(systemName: s.v == 0 ? "lightbulb.fill" : s.v == 1 ? "lightbulb.slash.fill" : "lightbulb")
                    .foregroundColor(tint)
                if s.winter == true { Text("❄︎").font(.system(size: 11)).foregroundColor(.white.opacity(0.8)) }
            }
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
            Image(systemName: s.v == 0 ? "lightbulb.fill" : s.v == 1 ? "lightbulb.slash.fill" : "lightbulb").foregroundColor(tint)
        }
        .keylineTint(tint)
    }
}

extension WidgetConfiguration {
    /// iOS 18+: окремий вигляд для Apple Watch (Smart Stack). Без цього годинник склеює
    /// дві крихітні частини острова. Різні типи в гілках дозволяє SE-0360.
    func watchFamily() -> some WidgetConfiguration {
        if #available(iOS 18.0, *) {
            return self.supplementalActivityFamilies([.small])
        } else {
            return self
        }
    }
}

struct LiveContent: View {
    let a: SvitloAttributes
    let s: SvitloAttributes.ContentState
    var body: some View {
        if #available(iOS 18.0, *) {
            LiveFamilyView(a: a, s: s)
        } else {
            LockView(a: a, s: s)
                .activityBackgroundTint(Theme.heroBG(s.v))
                .activitySystemActionForegroundColor(Theme.heroInk(s.v))
        }
    }
}

@available(iOS 18.0, *)
struct LiveFamilyView: View {
    @Environment(\.activityFamily) var family
    let a: SvitloAttributes
    let s: SvitloAttributes.ContentState

    var body: some View {
        if family == .small {
            WatchLiveView(a: a, s: s)
                .activityBackgroundTint(Color.black)
                .activitySystemActionForegroundColor(.white)
        } else {
            LockView(a: a, s: s)
                .activityBackgroundTint(Theme.heroBG(s.v))
                .activitySystemActionForegroundColor(Theme.heroInk(s.v))
        }
    }
}

/// Відлік на Apple Watch: значок у колі, стан, великий таймер і коли зміниться.
/// Системні шрифти: власні шрифти програми на годиннику недоступні.
struct WatchLiveView: View {
    let a: SvitloAttributes
    let s: SvitloAttributes.ContentState

    var tint: Color { s.v == 1 ? Color(hex: 0x86b6ff) : s.v == 0 ? Theme.y : .gray }
    var icon: String { s.v == 0 ? "lightbulb.fill" : s.v == 1 ? "lightbulb.slash.fill" : "lightbulb" }
    var short: String { s.v == 0 ? "Світло є" : s.v == 1 ? "Світла немає" : "Графіка немає" }

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            ZStack {
                Circle().fill(tint.opacity(0.22))
                if let u = s.until, u > s.since {
                    ProgressView(timerInterval: s.since...u, countsDown: false) { EmptyView() } currentValueLabel: { EmptyView() }
                        .progressViewStyle(.circular)
                        .tint(tint)
                }
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(tint)
            }
            .frame(width: 36, height: 36)

            VStack(alignment: .leading, spacing: 0) {
                Text(short)
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundColor(tint)
                    .lineLimit(1)
                if let u = s.until {
                    Text(timerInterval: Date()...max(u, Date()), countsDown: true)
                        .font(.system(size: 22, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundColor(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                Text(s.nextText)
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundColor(.white.opacity(0.65))
                    .lineLimit(s.v == -1 ? 2 : 1)
                    .minimumScaleFactor(0.7)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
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
                // без графіка датчик удома — найважливіше, тож більшим шрифтом
                if let h = s.home {
                    Text(h).font(AppFont.manrope(s.v == -1 ? 17 : 13, .bold)).opacity(s.v == -1 ? 1 : 0.85)
                        .lineLimit(1).minimumScaleFactor(0.7).padding(.top, s.v == -1 ? 4 : 0)
                }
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
        .padding(.top, s.winter == true ? 6 : 0)
        .background { if s.winter == true { SnowLayer(seed: 11).snowFade() } }
        .overlay(alignment: .top) {
            if s.winter == true { LiveGarland(lit: s.v != 1).frame(height: 18).padding(.horizontal, 6) }
        }
    }
}

/// Нерухома гірлянда для відліку (Live Activity не вміє анімацій): дріт провисає, лампочки світяться,
/// коли світло є; без світла — тьмяніші (як від павербанка в програмі).
struct LiveGarland: View {
    let lit: Bool
    private let C: [Color] = [Color(hex: 0xff5a5a), Color(hex: 0xffd23f), Color(hex: 0x45e08f), Color(hex: 0x5aa8ff), Color(hex: 0xff8ad8)]
    var body: some View {
        Canvas { g, size in
            let n = max(6, Int(size.width / 26)), step = size.width / CGFloat(n)
            var wire = Path()
            wire.move(to: CGPoint(x: 0, y: 2))
            for i in 0..<n {
                let xa = CGFloat(i) * step
                wire.addQuadCurve(to: CGPoint(x: xa + step, y: 2), control: CGPoint(x: xa + step / 2, y: 12))
            }
            g.stroke(wire, with: .color(.black.opacity(0.45)), lineWidth: 1.2)
            for i in 0..<n {
                let x = CGFloat(i) * step + step / 2, y: CGFloat = 7
                let c = C[i % C.count]
                if lit {
                    g.fill(Path(ellipseIn: CGRect(x: x - 7, y: y - 3, width: 14, height: 14)), with: .color(c.opacity(0.35)))
                }
                g.fill(Path(CGRect(x: x - 1.8, y: y - 1, width: 3.6, height: 3)), with: .color(.gray))
                g.fill(Path(ellipseIn: CGRect(x: x - 3.2, y: y + 1.5, width: 6.4, height: 8.5)), with: .color(c.opacity(lit ? 1 : 0.45)))
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
