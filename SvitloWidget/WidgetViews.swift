import WidgetKit
import SwiftUI
import AppIntents

// Вигляд віджетів (спільний із програмою — для перегляду в симуляторі)

// MARK: - Стан черги на момент часу

struct QState {
    let name: String
    let q: String
    let v: Int                 // 0 — світло є, 1 — немає, -1 — графіка немає
    let since: Date
    let next: Change?
    let today: [[Int]]?        // відключення сьогодні, хвилини
    let tomorrow: [[Int]]?     // nil — графік на завтра ще не опубліковано
    var at: Date = Date()
    var stale = false
    var none = false           // ні мережі, ні збереженого графіка
    var got: Date? = nil       // коли графік справді взято з мережі (для «↻ 12:43»)
    var home: String? = nil    // датчик удома (перший графік, лише з кодом у налаштуваннях віджета)
    var said: Date? = nil      // графіка на сьогодні немає: коли перевірено, що обленерго його не оголошувало

    static func at(_ doc: Doc?, q: String, name: String, _ t: Date, stale: Bool) -> QState {
        let map = Sched.dayMap(doc, q)
        var s = at(map, Track(map), q: q, name: name, t, stale: stale, none: doc == nil)
        s.said = doc?.notAnnounced(t)
        return s
    }

    /// те саме, коли графік уже розібрано: у розкладі віджета десятки моментів для однієї черги
    static func at(_ map: [String: DayM], _ tr: Track, q: String, name: String, _ t: Date, stale: Bool, none: Bool) -> QState {
        let v = tr.v(t)
        let srt: ([[Int]]?) -> [[Int]]? = { $0?.sorted { $0[0] < $1[0] } }
        return QState(name: name, q: q, v: v, since: tr.prev(t),
                      next: v == -1 ? nil : tr.next(t),
                      today: srt(map[K.key(t)]?.off), tomorrow: srt(map[K.key(K.addDays(t, 1))]?.off),
                      at: t, stale: stale, none: none)
    }

    var label: String { none ? "Немає зв'язку" : v == 1 ? "Світла немає" : v == 0 ? "Світло є" : "Графіка немає" }
    /// дотик до віджета відкриває в програмі саме цей графік
    var url: URL? {
        var c = URLComponents(string: "svitlo://open")
        c?.queryItems = [URLQueryItem(name: "q", value: q), URLQueryItem(name: "name", value: name)]
        return c?.url
    }
    var who: String { (name.isEmpty ? "" : name + " · ") + "черга " + q }
    var whoShort: String { (name.isEmpty ? "" : name + " · ") + q }

    /// графіка на сьогодні немає: не порожнє місце, а чому так
    func emptyText(short: Bool = false) -> String? {
        v == -1 && !none ? Sched.emptyText(said, short: short) : nil
    }

    func nextText(short: Bool = false) -> String {
        guard let n = next else { return emptyText(short: short) ?? "" }
        if n.v == -1 { return short ? "далі невідомо" : "до кінця опублікованого графіка" }
        let tmr = K.dayDiff(n.t, at) > 0 ? " завтра" : ""
        return (short ? "до " : n.v == 0 ? "дадуть о " : "вимкнуть о ") + K.tm(n.t) + tmr
    }

    /// «≈ через 1 год 20 хв» — як на сайті; перераховується з кожним записом розкладу
    var timer: String? {
        guard let n = next, n.v != -1 else { return nil }
        let m = Int(ceil(n.t.timeIntervalSince(at) / 60))
        let h = abs(m) / 60, r = abs(m) % 60
        let len = h > 0 ? "\(h) год" + (r > 0 ? " \(r) хв" : "") : "\(max(1, r)) хв"
        return m > 0 ? "≈ через " + len : "щойно змінилося"
    }

    /// яка частка поточного періоду ще лишилася (для круглого віджета)
    var ringLeft: Double {
        guard let n = next else { return 0 }
        let tot = n.t.timeIntervalSince(since)
        return tot > 0 ? min(1, max(0, n.t.timeIntervalSince(at) / tot)) : 0
    }
}

struct Entry: TimelineEntry {
    let date: Date
    let items: [QState]
    var sel = 0          // який графік показує малий віджет (перемикається кнопкою)
    var key = ""         // ключ збереженого вибору для цього набору черг
    var snow = true      // зимове оформлення ввімкнено в програмі
    var url: URL? { (items.indices.contains(sel) ? items[sel] : items.first)?.url }
}

/// Ключ і поточний вибір графіка для набору черг віджета
func widgetSel(_ qs: [(String, String)]) -> (Int, String) {
    let key = "wsel." + qs.map { $0.0 + "=" + $0.1 }.joined(separator: "|")
    return (UserDefaults.standard.integer(forKey: key) % max(1, qs.count), key)
}

// Дії кнопок віджета існують ЛИШЕ в розширенні віджета (WIDGET_EXT). Якщо той самий AppIntent є і в програмі,
// iOS виконує його в процесі програми (коли вона висить у фоні) — і віджет не бачить змін у своїх UserDefaults.
#if WIDGET_EXT
/// Кнопка на малому віджеті: показати наступний графік із вибраних у налаштуваннях віджета
@available(iOS 17.0, *)
struct NextQueue: AppIntent {
    static var title: LocalizedStringResource = "Наступний графік"
    static var isDiscoverable: Bool = false
    @Parameter(title: "Ключ") var key: String
    @Parameter(title: "Кількість") var count: Int
    init() {}
    init(key: String, count: Int) { self.key = key; self.count = count }
    func perform() async throws -> some IntentResult {
        let d = UserDefaults.standard
        d.set((d.integer(forKey: key) + 1) % max(1, count), forKey: key)
        return .result()
    }
}

/// Кнопка «↻» на віджеті: підтягнути свіжий графік, не відкриваючи програму.
/// Після будь-якої дії з віджета iOS сама перебудовує його (timeline → loadDoc).
@available(iOS 17.0, *)
struct RefreshWidget: AppIntent {
    static var title: LocalizedStringResource = "Оновити графік"
    static var isDiscoverable: Bool = false
    init() {}
    func perform() async throws -> some IntentResult {
        // той самий кеш, що й у loadDoc() віджета (цей файл збирається і в програму, тож без loadDoc)
        let old = UserDefaults.standard.data(forKey: "widget.doc").flatMap { try? JSONDecoder().decode(Doc.self, from: $0) }
        if let d = try? await Sched.fetch(saved: old), let data = try? JSONEncoder().encode(d) {
            UserDefaults.standard.set(data, forKey: "widget.doc")
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "widget.at")
        }
        return .result()
    }
}
#endif

/// Кнопка-дія віджета; у самій програмі (прев'ю для знімків) — лише картинка, без дії.
enum WAct { case refresh, next(String, Int) }
@available(iOS 17.0, *)
struct WButton<L: View>: View {
    let act: WAct
    @ViewBuilder let label: () -> L
    var body: some View {
        #if WIDGET_EXT
        switch act {
        case .refresh: Button(intent: RefreshWidget(), label: label).buttonStyle(.plain)
        case .next(let k, let n): Button(intent: NextQueue(key: k, count: n), label: label).buttonStyle(.plain)
        }
        #else
        label()
        #endif
    }
}

/// «↻ 12:43» — коли віджет востаннє оновлювався; натискання оновлює
@available(iOS 17.0, *)
struct RefreshChip: View {
    let at: Date
    let color: Color
    var body: some View {
        WButton(act: .refresh) {
            HStack(spacing: 3) {
                Image(systemName: "arrow.clockwise").font(.system(size: 9, weight: .heavy))
                Text(K.tm(at)).font(.system(size: 10, weight: .semibold)).monospacedDigit()
            }
            .foregroundColor(color)
            .padding(.horizontal, 6).frame(height: 20)
            .background(Capsule().fill(color.opacity(0.14)))
        }
        .accessibilityLabel("Оновити графік")
    }
}

/// Записи на кожну зміну стану, кожні 5 хв на 2 год і далі кожні 10 хв до 6 год: колір, відлік і позначка «зараз»
/// оновлюються самі, навіть без інтернету. iOS малює всі записи наперед, тож зайвих не робимо.
/// steps: false — лише зміни стану (рядок над годинником відліку не має).
func timeline(_ doc: Doc?, _ qs: [(String, String)], stale: Bool, home: String? = nil, got: Date? = nil, steps: Bool = true, snow: Bool = true) -> Timeline<Entry> {
    let (sel, key) = widgetSel(qs)
    let now = Date()
    let plans = qs.map { x -> (q: String, name: String, map: [String: DayM], tr: Track) in
        let m = Sched.dayMap(doc, x.0)
        return (q: x.0, name: x.1, map: m, tr: Track(m))
    }
    var points: [Date] = [now]
    for p in plans { points += p.tr.ch.filter { $0.t > now }.prefix(8).map(\.t) }
    if steps {
        let m5 = (now.timeIntervalSince1970 / 300).rounded(.down) * 300
        for i in 1...72 where i <= 24 || i % 2 == 0 { points.append(Date(timeIntervalSince1970: m5 + Double(i) * 300)) }
    }
    if home != nil { points.append(now.addingTimeInterval(2 * 3600)) }   // мить, коли стан удома вже застарів
    let ts = Array(Set(points)).filter { $0 >= now }.sorted().prefix(100)
    let entries = ts.map { t -> Entry in
        var items: [QState] = []
        let said = doc?.notAnnounced(t)
        for p in plans {
            var x = QState.at(p.map, p.tr, q: p.q, name: p.name, t, stale: stale, none: doc == nil)
            x.got = got
            x.said = said
            items.append(x)
        }
        // стан удома — з мережі: якщо iOS понад 2 год не дала віджету оновитися, не показуємо застаріле як правду
        if !items.isEmpty && t.timeIntervalSince(now) < 2 * 3600 { items[0].home = home }
        return Entry(date: t, items: items, sel: sel, key: key, snow: snow)
    }
    // з датчиком оновлюємося частіше: стан удома приходить лише з мережі
    return Timeline(entries: entries, policy: .after(now.addingTimeInterval(stale ? 10 * 60 : home != nil ? 10 * 60 : 15 * 60)))
}

// MARK: - Кольори: світла і темна тема (як pal() на сайті)

func dyn(_ l: UInt32, _ la: Double = 1, _ d: UInt32, _ da: Double = 1) -> Color {
    Color(UIColor { t in
        let dark = t.userInterfaceStyle == .dark
        let h = dark ? d : l, a = dark ? da : la
        return UIColor(red: CGFloat((h >> 16) & 0xff) / 255, green: CGFloat((h >> 8) & 0xff) / 255,
                       blue: CGFloat(h & 0xff) / 255, alpha: a)
    })
}

struct Pal {
    let bg: [Color], tile: Color, ink: Color, sub: Color
    static func of(_ v: Int) -> Pal {
        if v == 1 { return Pal(bg: [dyn(0x1a66d1, 1, 0x10264a), dyn(0x0b3f99, 1, 0x081429)], tile: dyn(0x0057b7, 1, 0x14315f),
                               ink: .white, sub: dyn(0xffffff, 0.75, 0xffffff, 0.65)) }
        if v == 0 { return Pal(bg: [dyn(0xffe24a, 1, 0x2e2810), dyn(0xffc800, 1, 0x1a160a)], tile: dyn(0xffd400, 1, 0x3a3210),
                               ink: dyn(0x111111, 1, 0xffd400), sub: dyn(0x111111, 0.62, 0xffffff, 0.65)) }
        return Pal(bg: [dyn(0xeef0f4, 1, 0x26282d), dyn(0xd9dde5, 1, 0x16171a)], tile: dyn(0xffffff, 1, 0x2c2c2e),
                   ink: dyn(0x111111, 1, 0xffffff), sub: dyn(0x111111, 0.6, 0xffffff, 0.6))
    }
    static let neutral = Pal(bg: [dyn(0xf4f5f8, 1, 0x1c1c1e), dyn(0xe3e6ec, 1, 0x0f0f10)], tile: .clear,
                             ink: dyn(0x111111, 1, 0xffffff), sub: dyn(0x111111, 0.55, 0xffffff, 0.55))
    var gradient: LinearGradient { LinearGradient(colors: bg, startPoint: .topLeading, endPoint: .bottomTrailing) }
}

let SNOW: Bool = [12, 1, 2].contains(K.parts(Date()).month ?? 0)

/// Чи не вимкнули в програмі зимове оформлення (сніг на смузі дня)
private struct SnowKey: EnvironmentKey { static let defaultValue = true }
extension EnvironmentValues {
    var snowLook: Bool {
        get { self[SnowKey.self] }
        set { self[SnowKey.self] = newValue }
    }
}

/// детермінований «випадковий» ряд, як rnd() на сайті (зерно змінюється раз на 10 хв)
struct Rnd {
    var s: Int
    init(_ seed: Int) { s = max(1, seed % 2147483646) }
    mutating func next() -> Double { s = (s * 16807) % 2147483647; return Double(s - 1) / 2147483646 }
}
func wseed(_ t: Date) -> Int { Int(t.timeIntervalSince1970 / 600) % 100000 + 7 }

// MARK: - Віджет: вибір вигляду

@available(iOS 17.0, *)
struct WidgetRoot: View {
    @Environment(\.widgetFamily) var fam
    @Environment(\.showsWidgetContainerBackground) var showsBG
    let e: Entry

    var body: some View {
        let s0 = (e.items.indices.contains(e.sel) ? e.items[e.sel] : e.items.first) ?? QState(name: "", q: "3.1", v: -1, since: e.date, next: nil, today: nil, tomorrow: nil, none: true)
        switch fam {
        case .accessoryInline:
            Text(s0.label + (s0.next.map { $0.v != -1 ? " · до " + K.tm($0.t) : "" } ?? ""))
                .containerBackground(for: .widget) { Color.clear }
        case .accessoryCircular:
            CircleView(s: s0).containerBackground(for: .widget) { AccessoryWidgetBackground() }
        case .accessoryRectangular:
            RectView(s: s0).containerBackground(for: .widget) { Color.clear }
        default:
            if fam == .systemSmall && !showsBG {
                // режим очікування (StandBy) і прозорі місця без фону: великий стан і живий відлік
                StandByView(s: s0).containerBackground(for: .widget) { Color.clear }
            } else {
            let many = e.items.count > 1 && (fam == .systemMedium || fam == .systemLarge)
            let list = many ? Array(e.items.prefix(fam == .systemLarge ? 4 : 2)) : [s0]
            let pal = many ? Pal.neutral : Pal.of(s0.none ? -1 : s0.v)
            GeometryReader { g in
                let P: CGFloat = fam == .systemSmall ? 13 : many ? 10 : 15
                Group {
                    if many { MultiView(items: list, large: fam == .systemLarge, w: g.size.width - 2 * P) }
                    else { SingleView(s: s0, fam: fam, w: g.size.width - 2 * P) }
                }
                .padding(.horizontal, P).padding(.top, P).padding(.bottom, many ? P : P - 2)
                .frame(width: g.size.width, height: g.size.height, alignment: .topLeading)
                .overlay(alignment: .bottomTrailing) {
                    // малий віджет: «↻» над смугою дня
                    if fam == .systemSmall {
                        WButton(act: .refresh) {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 10, weight: .heavy))
                                .foregroundColor(pal.ink)
                                .frame(width: 22, height: 22)
                                .background(Circle().fill(pal.ink.opacity(0.14)))
                        }
                        .padding(.trailing, 8).padding(.bottom, 36)
                        .accessibilityLabel("Оновити графік")
                    }
                }
                .overlay(alignment: .topTrailing) {
                    // кілька графіків, а показано один (малий віджет) — кнопка «наступний»
                    if !many && e.items.count > 1 && !e.key.isEmpty {
                        WButton(act: .next(e.key, e.items.count)) {
                            Image(systemName: "arrow.left.arrow.right")
                                .font(.system(size: 11, weight: .heavy))
                                .foregroundColor(pal.ink)
                                .frame(width: 26, height: 26)
                                .background(Circle().fill(pal.ink.opacity(0.14)))
                        }
                        .padding(8)
                        .accessibilityLabel("Наступний графік")
                    }
                }
            }
            .environment(\.snowLook, e.snow)
            .containerBackground(for: .widget) {
                ZStack { pal.gradient; if SNOW && e.snow { SnowLayer(seed: wseed(e.date)).snowFade() } }
            }
            }
        }
    }
}

/// Малий віджет у режимі очікування: iPhone заряджається лежачи — видно здалеку
@available(iOS 17.0, *)
struct StandByView: View {
    let s: QState
    var body: some View {
        let tint: Color = s.none ? .white : s.v == 1 ? Color(hex: 0x86b6ff) : s.v == 0 ? Color(hex: 0xffd400) : .white
        VStack(alignment: .leading, spacing: 2) {
            Text(s.whoShort).font(.system(size: 13, weight: .semibold)).opacity(0.7).lineLimit(1)
            Text(s.label).font(.system(size: 26, weight: .heavy)).lineLimit(1).minimumScaleFactor(0.5)
                .widgetAccentable()
            if let n = s.next, n.v != -1, n.t > s.at {
                Text(timerInterval: s.at...n.t, countsDown: true)
                    .font(.system(size: 34, weight: .bold, design: .rounded)).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.5)
                Text(s.nextText(short: true)).font(.system(size: 13, weight: .semibold)).opacity(0.8).lineLimit(1)
            } else if let t = s.emptyText() {
                Text(t).font(.system(size: 15, weight: .semibold)).opacity(0.8).lineLimit(3).minimumScaleFactor(0.7)
            }
        }
        .foregroundColor(tint)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}

// MARK: - Один графік на весь віджет

struct SingleView: View {
    let s: QState
    let fam: WidgetFamily
    let w: CGFloat

    var body: some View {
        let small = fam == .systemSmall, large = fam == .systemLarge
        let th = Pal.of(s.none ? -1 : s.v)
        let nm = K.minute(s.at)
        // середній віджет із датчиком: «≈ через…» — праворуч, інакше смуга «Завтра» впирається в нижній край
        let timerRight = !small && !large && !s.none && s.home != nil
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 6) {
                        // довга назва: «Батьки · 4.2» замість обрізаного «Батьки · черга…»
                        ViewThatFits(in: .horizontal) {
                            Text(s.who).fixedSize()
                            Text(s.whoShort).lineLimit(1)
                        }
                        .font(.system(size: 12, weight: .semibold)).foregroundColor(th.sub)
                        if !small, #available(iOS 17.0, *) { RefreshChip(at: s.got ?? s.at, color: th.sub) }
                    }
                    .padding(.trailing, small ? 26 : 0)
                    Text(s.label).font(.system(size: small ? 21 : large ? 30 : 24, weight: .heavy)).foregroundColor(th.ink)
                        .lineLimit(1).minimumScaleFactor(0.6).padding(.top, 2)
                        .widgetAccentable()
                    if s.next != nil {
                        Text(s.nextText()).font(.system(size: small ? 13 : large ? 17 : 15, weight: .bold)).foregroundColor(th.ink)
                            .lineLimit(1).minimumScaleFactor(0.7).padding(.top, 3)
                        if let t = s.timer, !timerRight {
                            Text(t).font(.system(size: small ? 13 : large ? 16 : 14, weight: .bold)).foregroundColor(th.sub)
                                .lineLimit(1).minimumScaleFactor(0.7).padding(.top, 1)
                        }
                    } else if let t = s.emptyText() {
                        Text(t).font(.system(size: small ? 13 : large ? 17 : 15, weight: .bold)).foregroundColor(th.ink)
                            .lineLimit(small ? 3 : 2).minimumScaleFactor(0.7).padding(.top, 3)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    // без графіка датчик — єдине, що відомо напевно: пігулка більша
                    if let h = s.home { HomePill(h: h, th: th, small: small, big: s.v == -1 && !small, tight: !large && s.today != nil).padding(.top, s.v == -1 ? 8 : 4) }
                }
                // без графіка на сьогодні праворуч писати нічого: самотнє «Сьогодні» лише збивало з пантелику
                if !small && !large && !s.none && s.today != nil {
                    Spacer(minLength: 6)
                    let rest = (s.today ?? []).filter { $0[1] > nm }
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(rest.isEmpty ? "Сьогодні більше" : "Сьогодні без світла")
                            .font(.system(size: 11, weight: .semibold)).foregroundColor(th.sub)
                        if rest.isEmpty {
                            Text("без відключень").font(.system(size: 14, weight: .bold)).foregroundColor(th.ink)
                        }
                        ForEach(Array(rest.prefix(3).enumerated()), id: \.offset) { _, o in
                            Text(fm(o[0]) + "–" + fmx(o[1])).font(.system(size: 14, weight: .bold, design: .monospaced))
                                .foregroundColor(th.ink).opacity(o[0] <= nm ? 0.75 : 1)
                        }
                        if timerRight, let t = s.timer {
                            Text(t).font(.system(size: 13, weight: .bold)).foregroundColor(th.sub)
                                .lineLimit(1).minimumScaleFactor(0.7).padding(.top, 2)
                        }
                    }
                }
            }
            if large, let today = s.today {
                Text("Сьогодні").font(.system(size: 12, weight: .semibold)).foregroundColor(th.sub).padding(.top, 14).padding(.bottom, 4)
                let rest = wperiods(today).filter { $0[1] > nm }.prefix(5)
                ForEach(Array(rest.enumerated()), id: \.offset) { _, p in
                    let now = p[0] <= nm
                    HStack(spacing: 8) {
                        Text(p[2] == 1 ? "●" : "○").font(.system(size: 10)).foregroundColor(th.ink)
                        Text(fm(p[0]) + "–" + fmx(p[1])).font(.system(size: 15, weight: .bold, design: .monospaced)).foregroundColor(th.ink)
                        Spacer(minLength: 4)
                        Text((p[2] == 1 ? "немає світла" : "світло є") + (now ? " · зараз" : ""))
                            .font(.system(size: 13, weight: .semibold)).foregroundColor(now ? th.ink : th.sub).lineLimit(1)
                    }
                    .padding(.bottom, 3)
                }
            }
            Spacer(minLength: 0)
            if let today = s.today {
                DayBar(off: today, v: s.v, w: w, H: large ? 14 : 12, nowMin: nm, seed: wseed(s.at))
                WTicks(color: th.sub, w: w).padding(.top, 3)
            }
            if large && !s.none {
                Text(s.tomorrow.map { "Завтра" + ($0.isEmpty ? " — без відключень" : " без світла: " + ranges($0)) } ?? "Графік на завтра ще не опубліковано")
                    .font(.system(size: 12, weight: .semibold)).foregroundColor(th.sub).lineLimit(2).minimumScaleFactor(0.8).padding(.top, 12)
                if let tm = s.tomorrow {
                    DayBar(off: tm, v: 0, w: w, H: 12, nowMin: nil, seed: wseed(s.at) + 3).padding(.top, 6)
                    WTicks(color: th.sub, w: w).padding(.top, 3)
                }
            } else if !small && !s.none {
                if let tm = s.tomorrow, !tm.isEmpty {
                    // графік на завтра вже є — тонка смуга завтрашнього дня
                    HStack(spacing: 6) {
                        Text("Завтра").font(.system(size: 10, weight: .bold)).foregroundColor(th.sub).fixedSize()
                        DayBar(off: tm, v: 0, w: w - 44, H: 7, nowMin: nil, seed: wseed(s.at) + 3)
                    }
                    .padding(.top, 4)
                } else {
                    Text(s.tomorrow.map { "Завтра: " + ($0.isEmpty ? "без відключень" : ranges($0)) } ?? "Графік на завтра ще не опубліковано")
                        .font(.system(size: 11, weight: .semibold)).foregroundColor(th.sub).lineLimit(1).minimumScaleFactor(0.75).padding(.top, 2)
                }
            }
            if s.stale {
                Text("немає зв'язку — збережений графік").font(.system(size: 9)).foregroundColor(th.sub).padding(.top, 2)
            }
        }
    }
}

func fmx(_ m: Int) -> String { m >= 1440 ? "24:00" : fm(m) }
func ranges(_ L: [[Int]]) -> String { L.map { fm($0[0]) + "–" + fmx($0[1]) }.joined(separator: ", ") }
func wperiods(_ off: [[Int]]) -> [[Int]] {
    var p: [[Int]] = [], c = 0
    for o in off { if o[0] > c { p.append([c, o[0], 0]) }; p.append([o[0], o[1], 1]); c = max(c, o[1]) }
    if c < 1440 { p.append([c, 1440, 0]) }
    return p
}

// MARK: - Кілька графіків: плитка на кожен

struct MultiView: View {
    let items: [QState]
    let large: Bool
    let w: CGFloat

    var body: some View {
        if large {
            VStack(spacing: 8) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, s in TileLink(s: s) { TileView(s: s, row: true, w: w) } }
                WTicks(color: Pal.neutral.sub, w: w - 20).padding(.horizontal, 10).padding(.top, -4)
                if let s0 = items.first {
                    if #available(iOS 17.0, *) { HStack { Spacer(); RefreshChip(at: s0.got ?? s0.at, color: Pal.neutral.sub) } }
                }
            }
        } else {
            HStack(spacing: 8) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, s in TileLink(s: s) { TileView(s: s, row: false, w: (w - 8) / 2) } }
            }
        }
    }
}

/// плитка віджета на кілька графіків: дотик відкриває саме її графік
struct TileLink<C: View>: View {
    let s: QState
    @ViewBuilder let content: () -> C
    var body: some View {
        if let u = s.url { Link(destination: u, label: content) } else { content() }
    }
}

struct TileView: View {
    let s: QState
    let row: Bool
    let w: CGFloat

    var body: some View {
        let th = Pal.of(s.none ? -1 : s.v)
        VStack(alignment: .leading, spacing: 0) {
            if row {
                HStack(alignment: .center) {
                    Text(s.label).font(.system(size: 17, weight: .heavy)).foregroundColor(th.ink).lineLimit(1).minimumScaleFactor(0.7)
                    Spacer(minLength: 4)
                    Text(s.nextText(short: true)).font(.system(size: 13, weight: .bold)).foregroundColor(th.ink).lineLimit(1)
                }
                HStack {
                    Text(s.whoShort).font(.system(size: 11, weight: .semibold)).foregroundColor(th.sub).lineLimit(1)
                    Spacer(minLength: 4)
                    if let t = s.timer { Text(t).font(.system(size: 11, weight: .bold)).foregroundColor(th.sub).lineLimit(1).minimumScaleFactor(0.7) }
                }
            } else {
                Text(s.whoShort).font(.system(size: 11, weight: .semibold)).foregroundColor(th.sub).lineLimit(1)
                Text(s.label).font(.system(size: 16, weight: .heavy)).foregroundColor(th.ink).lineLimit(1).minimumScaleFactor(0.65).padding(.top, 1)
                if s.next != nil {
                    Text(s.nextText(short: true)).font(.system(size: 12, weight: .bold)).foregroundColor(th.ink).lineLimit(1).minimumScaleFactor(0.8).padding(.top, 2)
                    if let t = s.timer { Text(t).font(.system(size: 11, weight: .bold)).foregroundColor(th.sub).lineLimit(1).minimumScaleFactor(0.7) }
                } else if let t = s.emptyText() {
                    Text(t).font(.system(size: 12, weight: .bold)).foregroundColor(th.ink).lineLimit(3).minimumScaleFactor(0.8).padding(.top, 2)
                }
            }
            Spacer(minLength: 2)
            if let today = s.today {
                if !row { Text(rest(today)).font(.system(size: 11, weight: .bold)).foregroundColor(th.ink).lineLimit(1).minimumScaleFactor(0.7).padding(.bottom, 2) }
                DayBar(off: today, v: s.v, w: w - 20, H: row ? 11 : 12, nowMin: K.minute(s.at), seed: wseed(s.at) + s.q.unicodeScalars.reduce(0) { $0 + Int($1.value) })
            }
        }
        .padding(.top, 9).padding(.horizontal, 10).padding(.bottom, 8)
        .frame(width: w, alignment: .topLeading)
        .frame(maxHeight: .infinity)
        .background(th.tile, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    /// відключення, що ще попереду сьогодні: «19:19–23:19»
    private func rest(_ today: [[Int]]) -> String {
        let nm = K.minute(s.at)
        let L = today.filter { $0[1] > nm }
        return L.isEmpty ? "далі без відключень" : "без світла " + ranges(Array(L.prefix(2))) + (L.count > 2 ? "…" : "")
    }
}

// MARK: - Смуга дня (barImage на сайті): відключення, минуле притемнене, позначка «зараз», сніжна шапка

struct DayBar: View {
    let off: [[Int]]
    let v: Int
    let w: CGFloat
    let H: CGFloat
    let nowMin: Int?
    let seed: Int
    @Environment(\.widgetRenderingMode) private var rm
    @Environment(\.snowLook) private var look

    var body: some View {
        // тонований / прозорий початковий екран (iOS 18): кольорів немає, тож світло — напівпрозоре, відключення — суцільне
        let acc = rm != .fullColor
        let snowOn = SNOW && look && !acc
        let k = min(1, H / 12), O: CGFloat = snowOn ? (6 * k).rounded() : 0   // місце для снігу НАД смугою
        Canvas { cx, size in
            let w = size.width, R = H / 2
            let light: Color = acc ? .white.opacity(0.3) : v == 0 ? .white : Color(hex: 0xffd400)
            let offC: Color = acc ? .white : v == 1 ? Color(hex: 0x7fa9f2) : Color(hex: 0x0057b7)
            cx.fill(Path(roundedRect: CGRect(x: 0, y: O, width: w, height: H), cornerRadius: R), with: .color(light))
            for o in off {
                let x0 = w * CGFloat(o[0]) / 1440, x1 = w * CGFloat(min(o[1], 1440)) / 1440
                let r: CGFloat = (o[0] == 0 || o[1] >= 1440) ? R : 1.5
                cx.fill(Path(roundedRect: CGRect(x: x0, y: O, width: max(0, x1 - x0), height: H), cornerRadius: r), with: .color(offC))
            }
            if let nm = nowMin {
                let nx = w * CGFloat(nm) / 1440
                if !acc { cx.fill(Path(roundedRect: CGRect(x: 0, y: O, width: max(nx, H), height: H), cornerRadius: R), with: .color(.black.opacity(0.22))) }
                let x = min(max(nx - 2.5, 0), w - 5)
                cx.fill(Path(roundedRect: CGRect(x: x, y: O - 1.5, width: 5, height: H + 3), cornerRadius: 2.5), with: .color(.black.opacity(0.45)))
                cx.fill(Path(roundedRect: CGRect(x: x + 1, y: O - 0.5, width: 3, height: H + 1), cornerRadius: 1.5), with: .color(.white))
            }
            if snowOn {
                var rnd = Rnd(seed)
                let snow = Color.white.opacity(0.96)
                cx.fill(Path(roundedRect: CGRect(x: 2, y: O - 1.5 * k, width: w - 4, height: 2 * k), cornerRadius: k), with: .color(snow))
                var x: CGFloat = 3
                while x < w - 4 {
                    let r = (1.8 + rnd.next() * 2.4) * k
                    if x + r > w - 3 { break }
                    cx.fill(Path(ellipseIn: CGRect(x: x, y: O + 0.5 - 1.4 * r, width: 2 * r, height: 1.4 * r)), with: .color(snow))
                    x += r * (1.2 + rnd.next() * 1.6)
                }
                if k >= 1 {
                    for _ in 0..<Int((w / 90).rounded()) {
                        let ix = 8 + rnd.next() * (w - 16), il = 2 + rnd.next() * 3
                        var p = Path()
                        p.move(to: CGPoint(x: ix - 1.3, y: O + 1.5)); p.addLine(to: CGPoint(x: ix + 1.3, y: O + 1.5))
                        p.addLine(to: CGPoint(x: ix, y: O + 1.5 + il)); p.closeSubpath()
                        cx.fill(p, with: .color(.white.opacity(0.85)))
                    }
                }
            }
        }
        .frame(width: w, height: O + H)
        .widgetAccentable()
    }
}

struct WTicks: View {
    let color: Color
    let w: CGFloat
    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(["00", "06", "12", "18", "24"].enumerated()), id: \.offset) { i, t in
                if i > 0 { Spacer(minLength: 0) }
                Text(t).font(.system(size: 9, weight: .semibold)).foregroundColor(color)
            }
        }
        .frame(width: w)
    }
}

extension View {
    /// сніг блідне ліворуч, де написи, щоб сніжинки не зливалися з літерами
    func snowFade() -> some View {
        mask(LinearGradient(stops: [.init(color: .black.opacity(0.22), location: 0), .init(color: .black.opacity(0.28), location: 0.6),
                                    .init(color: .black, location: 1)], startPoint: .leading, endPoint: .trailing))
    }
}

/// прозорий шар зі сніжинками (snowLayer на сайті)
struct SnowLayer: View {
    let seed: Int
    var body: some View {
        Canvas { cx, size in
            var rnd = Rnd(seed)
            let n = Int((size.width * size.height / 900).rounded())
            for _ in 0..<n {
                let r = 0.7 + pow(rnd.next(), 2.2) * 2.6, x = rnd.next() * size.width, y = rnd.next() * size.height
                cx.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)), with: .color(.white.opacity(0.4 + rnd.next() * 0.45)))
            }
            for _ in 0..<(size.width > 200 ? 6 : 4) {
                let f = 9 + rnd.next() * 9, x = rnd.next() * (size.width - f), y = rnd.next() * (size.height - f)
                cx.draw(Text("❄︎").font(.system(size: f)).foregroundColor(.white.opacity(0.45)), at: CGPoint(x: x + f / 2, y: y + f / 2))
            }
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Apple Watch (відлік у «Стосі» годинника, окрема програма не потрібна)

/// Три рядки: стан і назва графіка, великий таймер, смужка часу й коли зміниться. Кольори темні, з теплим чи синім
/// відтінком: яскраве жовте тло на зап'ясті сліпило б і садило батарею. З опущеною рукою (Always On) — чорне тло без снігу.
/// Системні шрифти: власні шрифти програми на годиннику недоступні.
struct WatchLiveView: View {
    @Environment(\.isLuminanceReduced) var dim
    let a: SvitloAttributes
    let s: SvitloAttributes.ContentState
    var stale = false

    static func ground(_ v: Int) -> Color { Color(hex: v == 0 ? 0x2e2600 : v == 1 ? 0x062457 : 0x1b1e26) }

    var body: some View {
        let t = WatchText(s, stale: stale)
        let tint: Color = t.v == 0 ? Theme.y : t.v == 1 ? Color(hex: 0x8dbbff) : Color(hex: 0xaab2c2)
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 4) {
                Image(systemName: t.v == 0 ? "lightbulb.fill" : t.v == 1 ? "lightbulb.slash.fill" : "lightbulb")
                    .font(.system(size: 13, weight: .semibold))
                Text(t.title).font(.system(size: 14, weight: .semibold, design: .rounded))
                    .lineLimit(1).minimumScaleFactor(0.8).layoutPriority(1)
                // назва: ціла, скорочена, а коли місця майже немає (41 мм, «Графіка немає») — жодної замість «…»
                let name = Text(a.name).font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundColor(.white.opacity(0.55)).lineLimit(1)
                ViewThatFits(in: .horizontal) {
                    name
                    name.frame(minWidth: 40, idealWidth: 40, maxWidth: .infinity, alignment: .trailing)
                    Color.clear.frame(width: 0, height: 0)
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .foregroundColor(tint)
            if let u = t.until {
                Text(timerInterval: Date()...max(u, Date()), countsDown: true)
                    .font(.system(size: 28, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundColor(dim ? tint : .white)
                    .lineLimit(1).minimumScaleFactor(0.6)
                if u > s.since {
                    ProgressView(timerInterval: s.since...u, countsDown: false) { EmptyView() } currentValueLabel: { EmptyView() }
                        .progressViewStyle(.linear).tint(tint)
                }
            } else if let m = t.main {
                Text(m).font(.system(size: 20, weight: .semibold, design: .rounded))
                    .foregroundColor(.white).lineLimit(1).minimumScaleFactor(0.6)
            }
            Text(t.note).font(.system(size: 12, weight: .medium, design: .rounded))
                .foregroundColor(.white.opacity(0.75))
                .lineLimit(t.until == nil && t.main == nil ? 3 : 1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background { if s.winter == true && !dim { SnowLayer(seed: 4).snowFade().opacity(0.45) } }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Екран блокування

struct CircleView: View {
    let s: QState
    var body: some View {
        let has = s.next != nil && s.next?.v != -1
        ZStack {
            if has {
                Circle().stroke(Color.white.opacity(0.25), lineWidth: 4.5).padding(3.5)
                Circle().trim(from: 0, to: s.ringLeft).stroke(Color.white, style: StrokeStyle(lineWidth: 4.5, lineCap: .round))
                    .rotationEffect(.degrees(-90)).padding(3.5)
            }
            VStack(spacing: 1) {
                Image(systemName: s.v == 1 ? "lightbulb.slash.fill" : s.v == 0 ? "lightbulb.fill" : "lightbulb")
                    .font(.system(size: has ? 15 : 22, weight: .semibold))
                if has, let n = s.next {
                    Text(K.tm(n.t)).font(.system(size: 14, weight: .bold, design: .rounded)).lineLimit(1).minimumScaleFactor(0.6)
                }
            }
            .padding(.horizontal, 8)
        }
        .foregroundColor(.white)
        .widgetAccentable()
    }
}

struct RectView: View {
    let s: QState
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text((s.v == 1 ? "🌑 " : s.v == 0 && !s.none ? "💡 " : "") + s.label)
                .font(.system(size: 15, weight: .bold)).lineLimit(1).minimumScaleFactor(0.8)
            if s.next != nil {
                Text(s.nextText()).font(.system(size: 13)).lineLimit(1).minimumScaleFactor(0.8)
                if s.home == nil, let t = s.timer { Text(t).font(.system(size: 13, weight: .bold)).lineLimit(1).minimumScaleFactor(0.7) }
            } else if let t = s.emptyText() {
                Text(t).font(.system(size: 13)).lineLimit(s.home == nil ? 2 : 1).minimumScaleFactor(0.7)
            }
            // справжній стан удома (з кодом датчика) — замість таймера, бо рядків лише три
            if let h = s.home {
                Text(h.replacingOccurrences(of: "Вдома світло є · з ", with: "🏠 є з ").replacingOccurrences(of: "Вдома світла немає · з ", with: "🏠 немає з ").replacingOccurrences(of: "Вдома: ", with: "🏠 "))
                    .font(.system(size: 13, weight: .bold)).lineLimit(1).minimumScaleFactor(0.7)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}


/// «● Вдома світло є · з вчора 17:31» — як пігулка вгорі програми: вогник і напівпрозоре тло
struct HomePill: View {
    let h: String, th: Pal, small: Bool
    var big = false
    var tight = false   // середній віджет: праворуч ще години, довгий напис не вміщався
    var body: some View {
        let brief = small || (tight && h.count > 26)
        let dot: Color = h.hasPrefix("Вдома світло є") ? Color(red: 0.2, green: 0.78, blue: 0.35)
            : h.hasPrefix("Вдома світла немає") ? Color(red: 0.3, green: 0.55, blue: 1) : Color.gray
        HStack(spacing: small ? 5 : 7) {
            Circle().fill(dot).frame(width: small ? 7 : big ? 10 : 9, height: small ? 7 : big ? 10 : 9)
            // де тісно — коротше, щоб час не обрізався: «Вдома є з вчора 19:23»
            Text(brief ? h.replacingOccurrences(of: "Вдома світло є · з ", with: "Вдома є з ").replacingOccurrences(of: "Вдома світла немає · з ", with: "Вдома немає з ") : h)
                .font(.system(size: small ? 11 : big ? 15 : 13, weight: small ? .semibold : .medium)).foregroundColor(th.ink)
                .lineLimit(small ? 2 : 1).minimumScaleFactor(0.7)
        }
        .padding(.horizontal, small ? 8 : 10).padding(.vertical, small ? 4 : 5)
        .background(Capsule().fill(th.ink.opacity(0.12)))
    }
}
