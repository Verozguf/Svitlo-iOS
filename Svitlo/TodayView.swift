import SwiftUI
import UIKit

// Вкладка «Графік» (section#v-today)
struct TodayView: View {
    @EnvironmentObject var store: Store
    @State private var shareItems: [Any]? = nil
    @State private var refState = 0      // 0 звичайна, 1 оновлюю, 2 оновлено, 3 немає зв'язку

    var body: some View {
        TimelineView(Beat(60)) { ctx in
            content(ctx.date.live)
        }
        .sheet(isPresented: Binding(get: { shareItems != nil }, set: { if !$0 { shareItems = nil } })) {
            ShareSheet(items: shareItems ?? [])
        }
    }

    @ViewBuilder
    private func content(_ now: Date) -> some View {
        let p = store.cur
        let map = store.dayMap(p.q)
        let d = K.addDays(now, store.selDay)
        // вчора: з графіка, а якщо його там уже немає — зі збереженої історії
        let m = map[K.key(d)] ?? (store.selDay == -1 ? store.S.hist[K.key(d)]?[p.q].map { DayM(off: $0, was: [], shifted: false) } : nil)

        VStack(alignment: .leading, spacing: 0) {
            DispView(p: p, d: d)
            Seg(items: [(-1, "Вчора"), (0, "Сьогодні"), (1, "Завтра")], sel: $store.selDay,
                dot: store.selDay != 1 && store.tomorrowIsNew(p.q) ? 1 : nil) { _ in store.animTick += 1 }
                .padding(.vertical, 10)
                // відкрили «Завтра» (або графік оновився, поки вона відкрита) — цей графік уже бачили
                .task(id: "\(store.selDay) \(p.q) \(store.tomorrowKey(p.q) ?? "")") {
                    if store.selDay == 1 { store.markTomorrowSeen(p.q) }
                }
            Mute(t: K.fdate(d) + (m?.shifted == true ? " · графік змінено" : ""))
            if let src = store.sourceLabel(p.q, K.key(d)) {
                Text(src).font(AppFont.manrope(13, .bold)).foregroundColor(Theme.mute)
                    .fixedSize(horizontal: false, vertical: true).padding(.top, 2)
            }
            VStack(spacing: 0) {
                Bar(m: m, size: .big, showNow: store.selDay == 0)
                    .snowCap(10)
                    .overlay { if let m { BarScrub(m: m, day: d) } }
                Ticks()
            }
            .padding(.top, 10)

            if let m {
                let P = store.periods(m)
                let off = P.filter { $0[2] == 1 }.reduce(0) { $0 + $1[1] - $1[0] }
                HStack(spacing: 8) {
                    SumTile(min: off, label: "без світла", bg: Theme.b, fg: .white, sub: Color.white.opacity(0.8))
                        .accessibilityElement(children: .combine)
                    SumTile(min: 1440 - off, label: "зі світлом", bg: Theme.y, fg: Color(hex: 0x111111), sub: Color.black.opacity(0.65))
                        .accessibilityElement(children: .combine)
                }
                .padding(.top, 16).padding(.bottom, 6)
                DayNotes(m: m, today: store.selDay == 1 ? map[K.key(now)] : nil,
                         left: store.selDay == 0 ? Sched.leftText(m, from: K.minute(now)) : nil)
                DayList(P: P, nm: store.selDay == 0 ? K.minute(now) : store.selDay < 0 ? 1440 : -1, today: store.selDay == 0,
                        over: Sched.overnight(m, next: map[K.key(K.addDays(d, 1))]))
                HStack(spacing: 16) {
                    KeyItem(fill: Theme.y, t: "світло є")
                    KeyItem(fill: Theme.b, t: "відключення")
                    if !m.was.isEmpty { KeyItem(fill: nil, t: "було до зміни") }
                }
                .accessibilityHidden(true)   // легенда кольорів — лише для очей
                .padding(.vertical, 16)
            } else {
                EmptyDay(tomorrow: store.selDay == 1, yesterday: store.selDay == -1)
            }

            BigButton(action: shareImage) {
                HStack(spacing: 8) { SVGIcon(d: Icons.share, width: 2.2).frame(width: 20, height: 20); Text("Поділитися картинкою") }
            }
            .padding(.top, 14)
            Button { shareItems = [store.shareText()] } label: {
                Text("або поділитися текстом")
                    .font(AppFont.manrope(15, .bold)).underline()
                    .foregroundColor(Theme.mute)
                    .frame(maxWidth: .infinity, minHeight: 40)
            }
            .buttonStyle(.plain)
            .padding(.top, 6)

            if let att = store.S.data?.today?.attention?.text, !att.isEmpty {
                Card { Text(att.replacingOccurrences(of: "\u{200B}", with: "")).font(AppFont.manrope(15, .medium)) }
                    .padding(.top, 12)
            }
            SrcCard(refState: $refState)
                .padding(.top, 12)
        }
    }

    private func shareImage() {
        if let img = ShareImage.make(store, tomorrow: store.selDay == 1 && store.dayMap(store.cur.q)[K.key(K.addDays(Date(), 1))] != nil) { shareItems = [img] } else { shareItems = [store.shareText()] }
    }
}

/// Під підсумком дня: завтра проти сьогодні і що саме змінилося в графіку
struct DayNotes: View {
    let m: DayM
    let today: DayM?      // є лише на вкладці «Завтра»
    var left: String? = nil   // скільки ще без світла — лише «Сьогодні»

    var body: some View {
        let cmp = today.map { Sched.tomorrowText(today: $0.off, tomorrow: m.off) }
        let diff = Sched.diffText(was: m.was, off: m.off)
        VStack(alignment: .leading, spacing: 4) {
            if let left { line(left) }
            if let cmp { line(cmp) }
            if let diff { line("Графік змінено. " + diff) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, cmp == nil && diff == nil && left == nil ? 0 : 6)
    }

    private func line(_ t: String) -> some View {
        Text(t + ".").font(AppFont.manrope(15, .bold)).foregroundColor(Theme.ink)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Проміжки дня. Окремо від сторінки: так компілятору легше, а минуле сьогодні згорнуто, щоб одразу бачити «зараз»
struct DayList: View {
    @EnvironmentObject var store: Store
    let P: [[Int]]
    let nm: Int           // хвилина «зараз»; 1440 — день минув, -1 — ще не почався
    let today: Bool
    let over: Int?
    @State private var showPast = false

    private struct Row: Identifiable {
        let id: Int, a: Int, b: Int
        let off: Bool, isNow: Bool, line: Bool
        let left: Int?, over: Int?
    }

    private var past: Int { today ? P.filter { $0[1] <= nm }.count : 0 }

    private var rows: [Row] {
        var out: [Row] = []
        let cut = past >= 2 && !showPast ? past : 0
        for i in cut..<max(cut, P.count) {
            let x = P[i]
            let last = i == P.count - 1
            let isNow = nm >= x[0] && nm < x[1]
            let prevNow = i > 0 && nm >= P[i - 1][0] && nm < P[i - 1][1]
            var left: Int? = nil
            if isNow { left = x[1] - nm + (last ? (over ?? 0) : 0) }
            out.append(Row(id: i, a: x[0], b: x[1], off: x[2] == 1, isNow: isNow, line: !isNow && !prevNow, left: left, over: last ? over : nil))
        }
        return out
    }

    var body: some View {
        VStack(spacing: 0) {
            if past >= 2 { PastToggle(count: past, open: $showPast) }
            ForEach(rows) { r in
                PeriodRow(a: r.a, b: r.b, off: r.off, isNow: r.isNow, past: nm >= r.b, left: r.left, line: r.line, over: r.over)
                    .rise(r.id, tick: store.animTick)
                    .accessibilityElement(children: .combine)
            }
        }
    }
}

/// «Що вже минуло · 4» — розгортає минулі проміжки дня
struct PastToggle: View {
    let count: Int
    @Binding var open: Bool
    var body: some View {
        Button { Haptic.tap(); withAnimation(EASE) { open.toggle() } } label: {
            HStack(spacing: 6) {
                Text(open ? "Сховати, що вже минуло" : "Що вже минуло · \(count)").font(AppFont.manrope(15, .bold))
                Image(systemName: "chevron.down").font(.system(size: 12, weight: .bold)).rotationEffect(.degrees(open ? 180 : 0))
                Spacer(minLength: 0)
            }
            .foregroundColor(Theme.mute)
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("pastToggle")
    }
}

struct SumTile: View {
    let min: Int
    let label: String
    let bg: Color
    let fg: Color
    let sub: Color

    var body: some View {
        let h = min / 60, m = min % 60
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                if h > 0 || m == 0 {
                    Text("\(h)").font(AppFont.unbounded(30, .medium)).contentTransition(.numericText())
                    Text("год").font(AppFont.unbounded(16.5, .medium)).padding(.leading, 1.5).padding(.trailing, 4)
                }
                if m > 0 {
                    Text("\(m)").font(AppFont.unbounded(30, .medium)).contentTransition(.numericText())
                    Text("хв").font(AppFont.unbounded(16.5, .medium)).padding(.leading, 1.5)
                }
            }
            .monospacedDigit()
            .lineLimit(1).minimumScaleFactor(0.6)
            Text(label).font(AppFont.manrope(14, .medium)).foregroundColor(sub)
        }
        .foregroundColor(fg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14).padding(.vertical, 12)
        .background(bg, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .animation(.easeOut(duration: 0.3), value: min)
        .snowCap()
    }
}

struct PeriodRow: View {
    let a: Int, b: Int
    let off: Bool
    let isNow: Bool
    let past: Bool
    let left: Int?
    let line: Bool
    var over: Int? = nil      // триває й після півночі: до котрої хвилини наступного дня

    var body: some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 4).fill(off ? Theme.b : Theme.y).frame(width: 8).opacity(past ? 0.35 : 1)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(fm(a))–\(fm(b))")
                    .font(AppFont.unbounded(21, .medium).monospacedDigit())
                    .lineLimit(1).minimumScaleFactor(0.75)
                    .foregroundColor(past ? Theme.mute : Theme.ink)
                HStack(spacing: 6) {
                    Text(off ? "Немає світла" : "Світло є")
                        .font(AppFont.manrope(15, .bold))
                        .foregroundColor(past ? Theme.mute : off ? Theme.bInk : Theme.ink)
                    if isNow {
                        Text("зараз").font(AppFont.manrope(12, .extraBold))
                            .foregroundColor(Theme.bg).padding(.horizontal, 7)
                            .background(Theme.ink, in: RoundedRectangle(cornerRadius: 6))
                    }
                }
                if let over {
                    Text(over >= 1440 ? "і весь наступний день" : "і далі, до " + fm(over) + " наступного дня")
                        .font(AppFont.manrope(14, .medium)).foregroundColor(Theme.mute)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 4)
            Text(left.map { "ще " + durM($0) } ?? durM(b - a))
                .font(AppFont.manrope(16, .extraBold))
                .foregroundColor(past ? Theme.mute : Theme.ink)
                .lineLimit(1)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 12)
        .padding(.horizontal, isNow ? 12 : 0)
        .background { if isNow { RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.card) } }
        .overlay(alignment: .top) { if line { Theme.line.frame(height: 1) } }
    }
}

struct KeyItem: View {
    let fill: Color?
    let t: String
    var body: some View {
        HStack(spacing: 6) {
            if let fill { RoundedRectangle(cornerRadius: 4).fill(fill).frame(width: 14, height: 14) }
            else { RoundedRectangle(cornerRadius: 4).strokeBorder(Theme.red, style: StrokeStyle(lineWidth: 2, dash: [3, 2])).frame(width: 14, height: 14) }
            Text(t)
        }
        .font(AppFont.manrope(14, .medium)).foregroundColor(Theme.mute)
    }
}

struct EmptyDay: View {
    @EnvironmentObject var store: Store
    let tomorrow: Bool
    var yesterday = false
    var body: some View {
        // графіка взагалі ще немає на телефоні: це не «не опубліковано»
        if store.S.data == nil { nothing } else { notYet }
    }

    private var nothing: some View {
        let wait = store.loadErr == nil
        return VStack(spacing: 8) {
            if wait { ProgressView().frame(height: 44) }
            Text(wait ? "Завантажую графік…" : "Не вдалося завантажити графік")
                .font(AppFont.unbounded(17, .bold)).multilineTextAlignment(.center)
            if !wait {
                Text("Перевірте інтернет. Щойно зв’язок з’явиться, програма спробує ще раз сама.")
                    .font(AppFont.manrope(15, .medium)).foregroundColor(Theme.mute)
                    .multilineTextAlignment(.center).frame(maxWidth: 280)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 22).padding(.horizontal, 12).padding(.bottom, 8)
    }

    private func noneText(_ at: Date) -> String {
        "На сайті обленерго графіка на сьогодні немає, перевірено о " + K.tm(at) + ". Він ще може з’явитися протягом дня."
    }
    private func hint(_ notified: Bool) -> String {
        if yesterday { return "Програма не встигла його зберегти." }
        if !tomorrow { return "Спробуйте оновити трохи пізніше." }
        return "Обленерго зазвичай публікує його ввечері." + (notified ? " Щойно з’явиться — прийде сповіщення." : "")
    }
    private var notYet: some View {
        let n = store.S.notif
        let none = tomorrow || yesterday || store.loadErr != nil ? nil : store.S.data?.notAnnounced(Date())
        return VStack(spacing: 8) {
            if tomorrow { WaitMoon() } else { SVGIcon(d: Icons.moon, width: 1.8).frame(width: 44, height: 44).opacity(0.55) }
            Text(yesterday ? "Графіка за вчора немає" : tomorrow ? "Графік на завтра ще не опубліковано" : none != nil ? "Відключень на сьогодні не оголошено" : "Графік на сьогодні ще не опубліковано")
                .font(AppFont.unbounded(17, .bold)).multilineTextAlignment(.center)
            Text(none.map(noneText) ?? hint(n.on && n.tmr))
                .font(AppFont.manrope(15, .medium)).foregroundColor(Theme.mute)
                .multilineTextAlignment(.center).frame(maxWidth: 280)
            if tomorrow && !(n.on && n.tmr) {
                Button { store.show("notif") } label: {
                    Text("Сповістити, коли з’явиться").font(AppFont.manrope(15, .bold)).foregroundColor(.white)
                        .padding(.horizontal, 20).padding(.vertical, 11)
                        .background(Theme.b, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(Press())
                .padding(.top, 6)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 22).padding(.horizontal, 12).padding(.bottom, 8)
    }
}

/// .disp — попередження «може бути неточним» або «уточнено за сайтом обленерго»
struct DispView: View {
    @EnvironmentObject var store: Store
    let p: Profile
    let d: Date

    var body: some View {
        let dk = K.key(d)
        let X = store.S.data?.disputed
        if let hq = (X?.date == dk ? X?.queues?[p.q] : nil), !DispView.same(hq, store.dayMap(p.q)[dk]?.off ?? []) {
            let w = dk == K.key(Date()) ? "сьогодні" : "завтра"
            let iv = hq.isEmpty ? "відключень немає" : hq.map { fm($0.first ?? 0) + "–" + fm($0.last ?? 0) }.joined(separator: ", ")
            box(ok: false, title: "Графік може бути неточним",
                text: "На сайті обленерго для черги \(p.q) на \(w): \(iv). Програма показує інший графік. Перевірте на hoe.com.ua.")
        } else if let F = store.S.data?.fixed, F.date == dk, F.queues?.contains(p.q) == true {
            let ai = F.ai?.contains(p.q) == true
            box(ok: true, title: "Графік уточнено за сайтом обленерго",
                text: ai ? "Основне джерело показувало для черги \(p.q) інші години. ШІ прочитав дописи обленерго і підтвердив години з сайту — їх програма і показує."
                         : "Основне джерело пропустило частину годин для черги \(p.q), тому програма показує години з сайту обленерго.")
        }
    }

    /// Чи збігаються години сайту обленерго з тими, що програма вже показує.
    /// Якщо так — розбіжності немає (сервер міг лишити стару позначку), і попередження не потрібне.
    static func same(_ a: [[Int]], _ b: [[Int]]) -> Bool {
        func norm(_ x: [[Int]]) -> [[Int]] {
            var rs: [[Int]] = []
            for v in x where v.count >= 2 {
                let a: Int = max(0, v[0])
                let b: Int = min(1440, v[v.count - 1])
                if b > a { rs.append([a, b]) }
            }
            rs.sort { (p: [Int], q: [Int]) -> Bool in p[0] < q[0] }
            var out: [[Int]] = []
            for r in rs {
                if let l = out.last, r[0] <= l[1] {
                    out[out.count - 1][1] = max(l[1], r[1])
                } else {
                    out.append(r)
                }
            }
            return out
        }
        return norm(a) == norm(b)
    }

    private func box(ok: Bool, title: String, text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(AppFont.unbounded(15, .bold))
            Text(text).font(AppFont.manrope(15, .medium)).lineSpacing(2)
        }
        .foregroundColor(ok ? Color.ld(0x14532d, 0xb7f0cb) : Color.ld(0x5c4300, 0xffe4a3))
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16).padding(.vertical, 14)
        .background(ok ? Color.ld(0xe3f4ea, 0x12351f) : Color.ld(0xfff4d6, 0x3a2f0b), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .padding(.bottom, 14)
        .transition(.offset(y: 12).combined(with: .opacity))
    }
}

/// #src: коли оновлено, кнопка «Оновити зараз», джерело даних
struct SrcCard: View {
    @EnvironmentObject var store: Store
    @Binding var refState: Int
    @State private var spin = false
    @State private var popAngle: Double = 0

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    if store.loadErr != nil {
                        Text("Немає зв’язку — показано збережений графік.").font(AppFont.manrope(14, .extraBold)).foregroundColor(Theme.red)
                    }
                    if let st = stale() {
                        Text(st).font(AppFont.manrope(14, .extraBold)).foregroundColor(Theme.red)
                    }
                    (Text(updText()) + Text(store.S.data?.via == "pixel" ? " Сайт обленерго зараз не відповідає, тому графік — із запасного джерела." : "").foregroundColor(Theme.mute))
                        .font(AppFont.manrope(14, .medium))
                }
                Button(action: refresh) {
                    HStack(spacing: 10) {
                        SVGIcon(d: Icons.refresh, width: 2.4).frame(width: 21, height: 21)
                            .rotationEffect(.degrees(spin ? 360 : 0))
                            .rotationEffect(.degrees(popAngle))
                        Text(refState == 1 ? "Оновлюю…" : refState == 2 ? "Оновлено" : refState == 3 ? "Немає зв’язку" : "Оновити зараз")
                    }
                    .font(AppFont.manrope(17, .bold))
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity, minHeight: 58)
                    .background(Theme.b, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .shadow(color: Theme.b.opacity(0.7), radius: 9, y: 6)
                    .opacity(refState == 1 ? 0.85 : 1)
                }
                .buttonStyle(Press(scale: 0.97))
                .disabled(refState == 1)
                Text(srcText()).font(AppFont.manrope(14, .medium)).foregroundColor(Theme.mute).tint(Theme.mute)
            }
            .font(AppFont.manrope(14, .medium))
        }
    }

    private func srcText() -> AttributedString {
        var s = (try? AttributedString(markdown: "Дані: [hoe.com.ua](https://hoe.com.ua/page/pogodinni-vidkljuchennja), офіційний сайт Хмельницькобленерго. Якщо він не відповідає, графік береться з відкритого проєкту [Pixel-Svitla](https://github.com/KUB-Corporation/Pixel-Svitla).")) ?? AttributedString("")
        for r in s.runs where r.link != nil { s[r.range].underlineStyle = .single }
        return s
    }

    private func updText() -> String {
        guard let D = store.S.data, let u = parseISO(D.updatedAt ?? D.checkedAt) else { return "" }
        let other = K.dayDiff(u, Date()) != 0
        return "Графік оновлено о \(K.tm(u))\(other ? ", " + K.dm(u) : ""). Перевірено о \(K.tm(Date(timeIntervalSince1970: store.S.fetchedAt / 1000)))."
    }

    private func stale() -> String? {
        guard store.loadErr == nil, let ok = parseISO(store.S.data?.okAt), Date().timeIntervalSince(ok) > 90 * 60 else { return nil }
        let other = K.dayDiff(ok, Date()) != 0
        return "Графік не вдається оновити з \(K.tm(ok))\(other ? ", " + K.dm(ok) : ""). Перевіряйте сайт обленерго."
    }

    private func refresh() {
        refState = 1
        withAnimation(.linear(duration: 0.8).repeatForever(autoreverses: false)) { spin = true }
        let t0 = Date()
        Task {
            await store.load(force: true)
            let rest = max(0, 0.6 - Date().timeIntervalSince(t0))
            try? await Task.sleep(nanoseconds: UInt64(rest * 1e9))
            withAnimation(.linear(duration: 0)) { spin = false }
            if store.loadErr != nil {
                refState = 3
                store.toast("Не вдалося оновити — перевірте інтернет")
            } else {
                refState = 2
                popAngle = -120
                withAnimation(.spring(response: 0.45, dampingFraction: 0.5)) { popAngle = 0 }
            }
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            refState = 0
        }
    }
}

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}

/// Торкнулися смуги дня або ведуть по ній пальцем — над ним видно час і стан: «16:30 · світла немає до 18:00».
/// Свайп поза смугою, як і раніше, перемикає графіки (PullObserver смугу пропускає).
struct BarScrub: View {
    let m: DayM
    let day: Date
    @State private var pos: CGFloat? = nil     // місце риски: 0 — північ, 1 — кінець доби
    @State private var dragging = false
    @State private var lastHalf = -1           // легенька вібрація раз на пів години, а не на кожні 5 хв
    @State private var hideTick = 0

    static func tip(_ m: DayM, _ t: Int) -> String {
        let p = Sched.periods(m).first(where: { t >= $0[0] && t < $0[1] }) ?? [t, 1440, 0]
        return fm(t) + " · " + (p[2] == 1 ? "світла немає до " : "світло є до ") + fm(min(p[1], 1440))
    }

    /// Торкання — на найближчі пів години (пальцем точніше не влучити); рух — риска точно під пальцем, час з кроком 5 хв
    private func touch(_ part: CGFloat, _ phase: ScrubArea.Phase) {
        hideTick += 1
        switch phase {
        case .tap:
            let p = CGFloat(scrubMinute(part, step: 30)) / 1440
            Haptic.tap()
            withAnimation(.easeOut(duration: 0.15)) { pos = pos.map { abs($0 - p) < 0.001 } == true ? nil : p }
        case .move:
            let half = scrubMinute(part, step: 30)
            if dragging { pos = part } else {
                dragging = true
                withAnimation(.easeOut(duration: 0.15)) { pos = part }
            }
            if half != lastHalf { lastHalf = half; Haptic.select() }
            return   // поки палець на смузі, підказка не ховається
        case .end: dragging = false
        }
        let tick = hideTick
        DispatchQueue.main.asyncAfter(deadline: .now() + (phase == .tap ? 6 : 3)) {
            if tick == hideTick { withAnimation(.easeIn(duration: 0.2)) { pos = nil } }
        }
    }

    var body: some View {
        GeometryReader { g in
            let w = g.size.width
            ZStack(alignment: .topLeading) {
                ScrubArea(on: touch)
                    .accessibilityElement()
                    .accessibilityIdentifier("dayBar")
                    .accessibilityLabel("Смуга дня")
                    .accessibilityHint("Торкніться або проведіть пальцем, щоб побачити час і стан у цьому місці")
                    .accessibilityAddTraits(.isButton)
                if let p = pos {
                    let x = p * w, t = scrubMinute(p, step: 5)
                    Rectangle().fill(Color.white).frame(width: 2, height: g.size.height)
                        .shadow(color: .black.opacity(0.4), radius: 1)
                        .offset(x: x - 1)
                        .allowsHitTesting(false)
                    let txt = BarScrub.tip(m, t)
                    Text(txt)
                        .font(AppFont.manrope(14, .bold)).monospacedDigit().foregroundColor(Theme.ink)
                        .lineLimit(1).fixedSize()
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(Theme.card, in: Capsule())
                        .overlay(Capsule().stroke(Theme.mute.opacity(0.3), lineWidth: 1))
                        .shadow(color: .black.opacity(0.18), radius: 6, y: 2)
                        .alignmentGuide(.leading) { d in
                            // центр над пальцем, але не за краями смуги
                            -(min(max(x - d.width / 2, 0), max(0, w - d.width)))
                        }
                        .frame(width: w, alignment: .leading)
                        .offset(y: -44)
                        .accessibilityIdentifier("barTip")
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }
            }
        }
    }
}
