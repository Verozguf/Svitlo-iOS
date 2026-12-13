import SwiftUI

// Вкладка «Журнал» (section#v-log): позапланові відключення і підсумок за 7 днів.

typealias Iv = [Double]   // [початок, кінець] у секундах від 1970

func mergeIv(_ L: [Iv]) -> [Iv] {
    var o: [Iv] = []
    for x in L.filter({ $0[1] > $0[0] }).sorted(by: { $0[0] < $1[0] }) {
        if let l = o.last, x[0] <= l[1] { o[o.count - 1][1] = max(l[1], x[1]) } else { o.append(x) }
    }
    return o
}
func lenIv(_ L: [Iv]) -> Double { L.reduce(0) { $0 + $1[1] - $1[0] } }
func subIv(_ A: [Iv], _ B: [Iv]) -> [Iv] {
    var out = A
    for b in B {
        var n: [Iv] = []
        for a in out {
            if b[1] <= a[0] || b[0] >= a[1] { n.append(a); continue }
            if b[0] > a[0] { n.append([a[0], b[0]]) }
            if b[1] < a[1] { n.append([b[1], a[1]]) }
        }
        out = n
    }
    return out
}
func clipIv(_ L: [Iv], _ a: Double, _ b: Double) -> [Iv] {
    L.map { [max($0[0], a), min($0[1], b)] }.filter { $0[1] > $0[0] }
}

struct LogView: View {
    @EnvironmentObject var store: Store
    @State private var openId: Double? = nil
    @State private var enterTick = 0

    struct SegIv { let iv: Iv; let u: Bool }
    struct DayRow {
        let d: Date; let a: Double; let known: Bool; let Sv: [Iv]; let U: [Iv]; let all: [Iv]
        var segs: [SegIv] { Sv.map { SegIv(iv: $0, u: false) } + U.map { SegIv(iv: $0, u: true) } }
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { ctx in
            content(ctx.date)
        }
        .onAppear { enterTick += 1; Task { await store.loadHist() } }
    }

    private func schedDay(_ q: String, _ k: String) -> [[Int]]? {
        if let m = store.dayMap(q)[k] { return m.off }
        return store.S.hist[k]?[q]
    }

    @ViewBuilder
    private func content(_ nowD: Date) -> some View {
        let p = store.cur, q = p.q
        let now = nowD.timeIntervalSince1970
        let M = store.S.log.filter { $0.q == nil || $0.q == q }
        let days: [DayRow] = (0..<7).map { i in
            let d = K.day0(K.addDays(nowD, i - 6)), k = K.key(d)
            let a = d.timeIntervalSince1970, b = K.day0(K.addDays(d, 1)).timeIntervalSince1970, end = min(b, now)
            let sd = schedDay(q, k)
            let Sv = sd.map { mergeIv(clipIv($0.map { [K.at(k, $0[0]).timeIntervalSince1970, K.at(k, $0[1]).timeIntervalSince1970] }, a, end)) } ?? []
            let Mv = mergeIv(clipIv(M.map { [$0.s / 1000, ($0.e ?? now * 1000) / 1000] }, a, end))
            return DayRow(d: d, a: a, known: sd != nil || !Mv.isEmpty, Sv: Sv, U: subIv(Mv, Sv), all: mergeIv(Sv + Mv))
        }
        let all = mergeIv(days.flatMap(\.all))
        let tot = lenIv(all), un = days.reduce(0) { $0 + lenIv($1.U) }
        let longest = all.reduce(0) { max($0, $1[1] - $1[0]) }

        VStack(alignment: .leading, spacing: 0) {
            H2(t: "Журнал")
            Mute(t: "Відключення за графіком журнал рахує сам. Кнопку натискайте, лише якщо світла немає, хоча за графіком воно має бути.")
            LNow(p: p, M: M, now: nowD)
                .padding(.vertical, 14)
            HStack(spacing: 8) {
                Stat(v: tot, f: { durS($0) }, label: "без світла за 7 днів", tick: enterTick)
                Stat(v: Double(all.count), f: { String(Int($0.rounded())) }, label: "відключень", tick: enterTick)
                Stat(v: longest, f: { durS($0) }, label: "найдовше", tick: enterTick)
            }
            .padding(.top, 8).padding(.bottom, 20)
            Group {
                if un > 0 { Text("з них позапланово: ") + Text(durMs(un)).foregroundColor(Theme.red).font(AppFont.manrope(14, .extraBold)) }
                else { Text("позапланових відключень не було") }
            }
            .font(AppFont.manrope(14, .medium)).foregroundColor(Theme.mute)
            .padding(.top, -12).padding(.bottom, 18)
            HStack(spacing: 14) {
                lk(Theme.b, "за графіком"); lk(Theme.red, "позапланово")
            }
            .padding(.top, -4).padding(.bottom, 6)
            VStack(spacing: 6) {
                ForEach(days, id: \.a) { x in
                    HStack(spacing: 8) {
                        Text("\(K.dn(x.d)), \(K.parts(x.d).day ?? 0)").frame(width: 60, alignment: .leading)
                            .foregroundColor(x.known ? Theme.ink : Theme.mute)
                        GeometryReader { g in
                            ZStack(alignment: .leading) {
                                Theme.card
                                ForEach(x.segs.indices, id: \.self) { j in
                                    let it = x.segs[j]
                                    (it.u ? Theme.red : Theme.b)
                                        .frame(width: max(1, CGFloat((it.iv[1] - it.iv[0]) / 86400) * g.size.width))
                                        .offset(x: CGFloat((it.iv[0] - x.a) / 86400) * g.size.width)
                                }
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 7))
                        }
                        .frame(height: 14)
                        .opacity(x.known ? 1 : 0.45)
                        Text(x.known ? durS(lenIv(x.all)) : "—")
                            .font(AppFont.manrope(14, .bold).monospacedDigit())
                            .frame(width: 60, alignment: .trailing)
                    }
                    .font(AppFont.manrope(14, .medium))
                }
            }
            H3(t: "Позапланові відключення")
            if M.isEmpty {
                Text("Позапланових відключень не було. Відключення за графіком журнал рахує сам.")
                    .font(AppFont.manrope(16, .medium)).foregroundColor(Theme.mute)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .padding(20)
                    .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(M.reversed().prefix(60)), id: \.s) { x in
                        LogRow(x: x, now: nowD, open: openId == x.s) {
                            withAnimation(EASE) { openId = openId == x.s ? nil : x.s }
                        } close: { openId = nil }
                    }
                }
            }
        }
    }

    private func lk(_ c: Color, _ t: String) -> some View {
        HStack(spacing: 5) { RoundedRectangle(cornerRadius: 3).fill(c).frame(width: 10, height: 10); Text(t) }
            .font(AppFont.manrope(13, .medium)).foregroundColor(Theme.mute)
    }
}

/// число плавно «набігає» до нового значення (countTo)
struct Stat: View {
    let v: Double
    let f: (Double) -> String
    let label: String
    let tick: Int
    @State private var shown: Double = 0
    @State private var anim: Task<Void, Never>? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(f(shown)).font(AppFont.unbounded(24, .medium).monospacedDigit()).lineLimit(1).minimumScaleFactor(0.6)
            Text(label).font(AppFont.manrope(13, .medium)).foregroundColor(Theme.mute).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .padding(12)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .onAppear { count(from: 0) }
        .onChange(of: tick) { _ in count(from: 0) }
        .onChange(of: v) { _ in count(from: shown) }
    }

    private func count(from: Double) {
        anim?.cancel()
        let to = v
        anim = Task { @MainActor in
            let t0 = Date(), d = 0.65
            while !Task.isCancelled {
                let k = min(1, Date().timeIntervalSince(t0) / d)
                let e = 1 - pow(1 - k, 3)
                shown = from + (to - from) * e
                if k >= 1 { break }
                try? await Task.sleep(nanoseconds: 16_000_000)
            }
        }
    }
}

/// #lnow: стан зараз і кнопка «Світла немає, хоча має бути» / «Світло дали»
struct LNow: View {
    @EnvironmentObject var store: Store
    let p: Profile
    let M: [LogEntry]
    let now: Date
    @State private var fill: (CGPoint, Color)? = nil
    @State private var fillScale: CGFloat = 0
    @State private var swap = 0
    @State private var glow = false
    @State private var size: CGSize = .zero

    var body: some View {
        let open = M.first(where: { $0.e == nil })
        let mp = store.dayMap(p.q), v = store.valAt(mp, now)
        let nx = v == -1 ? nil : store.nextChange(mp, now)
        let red = open != nil, sch = !red && v == 1
        let bg: Color = red ? Theme.red : sch ? Theme.b : Theme.card
        VStack(alignment: .leading, spacing: 0) {
            Group {
                if let o = open {
                    HStack(spacing: 8) {
                        Circle().fill(.white).frame(width: 10, height: 10)
                            .scaleEffect(glow ? 0.7 : 1).opacity(glow ? 0.25 : 1)
                        Text("Позапланове відключення")
                    }
                    .font(AppFont.unbounded(19, .bold))
                    sub("Світла немає з \(K.tm(Date(timeIntervalSince1970: o.s / 1000))) · \(durMs(now.timeIntervalSince1970 - o.s / 1000))", red: true)
                    tog(start: false)
                } else if v == 1 {
                    Text("Відключення за графіком").font(AppFont.unbounded(19, .bold))
                    sub((nx?.v == 0 ? "Світло мають дати о \(K.tm(nx!.t)). " : "") + "Журнал рахує його сам.", red: true)
                } else {
                    Text(v == 0 ? "За графіком світло є" : "Графіка на зараз немає").font(AppFont.unbounded(19, .bold))
                    sub("\(store.pname(p)) · черга \(p.q)" + (v == 0 && nx?.v == 1 ? " · відключення о \(K.tm(nx!.t))" : ""), red: false)
                    tog(start: true)
                }
            }
            .rise(0, tick: swap, step: 0)
        }
        .foregroundColor(red || sch ? .white : Theme.ink)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background {
            ZStack(alignment: .topLeading) {
                bg
                if let f = fill {
                    Circle().fill(f.1).frame(width: 40, height: 40)
                        .scaleEffect(fillScale)
                        .position(f.0)
                }
            }
            .animation(.timingCurve(0.2, 0.8, 0.2, 1, duration: 0.5), value: bg)
        }
        .background(GeometryReader { g in Color.clear.onAppear { size = g.size }.onChange(of: g.size) { size = $0 } })
        .coordinateSpace(name: "lnowCard")
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .onAppear { withAnimation(.easeInOut(duration: 0.7).repeatForever(autoreverses: true)) { glow = true } }
    }

    private func sub(_ t: String, red: Bool) -> some View {
        Text(t).font(AppFont.manrope(14, .medium))
            .foregroundColor(red ? Color.white.opacity(0.85) : Theme.mute)
            .padding(.top, 4)
    }

    private func tog(start: Bool) -> some View {
        TogButton(start: start, glow: glow) { pt in act(start: start, at: pt) }
            .padding(.top, 12)
    }

    private func act(start: Bool, at pt: CGPoint) {
        let q = p.q, nowMs = Date().timeIntervalSince1970 * 1000
        // колір нового стану розтікається по картці від місця натискання
        let far = hypot(max(pt.x, size.width - pt.x), max(pt.y, size.height - pt.y))
        fill = (pt, start ? Theme.red : Theme.card)
        fillScale = 0
        withAnimation(.timingCurve(0.2, 0.7, 0.2, 1, duration: 0.6)) { fillScale = far / 20 + 0.5 }
        if !start {
            if let i = store.S.log.lastIndex(where: { ($0.q == nil || $0.q == q) && $0.e == nil }) {
                store.S.log[i].e = nowMs
                let o = store.S.log[i]
                if nowMs - o.s < 60000 { store.S.log.remove(at: i); store.toast("Запис скасовано") }
                else { store.toast("Світло повернулося. Позапланово без світла: \(durMs((nowMs - o.s) / 1000))") }
            }
        } else {
            store.S.log.append(LogEntry(s: nowMs, e: nil, q: q))
            store.toast("Записано: світла немає з \(K.tm(Date()))")
        }
        if store.S.log.count > 1000 { store.S.log.removeFirst(store.S.log.count - 1000) }
        store.save()
        swap += 1
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { fill = nil }
    }
}

struct TogButton: View {
    let start: Bool
    let glow: Bool
    let tap: (CGPoint) -> Void
    @State private var zap = false

    var body: some View {
        HStack(spacing: 10) {
            SVGIcon(d: start ? Icons.zapOff : Icons.bulbOn, width: 2.2)
                .frame(width: 22, height: 22)
                .rotationEffect(.degrees(start && zap ? -12 : 0))
                .scaleEffect(zap ? 1.15 : 1)
            Text(start ? "Світла немає, хоча має бути" : "Світло дали")
        }
        .font(AppFont.manrope(17, .extraBold))
        .foregroundColor(start ? .white : Theme.red)
        .frame(maxWidth: .infinity, minHeight: 58)
        .background(start ? Theme.red : .white, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .background {
            if start {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(Theme.red.opacity(glow ? 0 : 0.4), lineWidth: glow ? 18 : 0)
            }
        }
        .contentShape(Rectangle())
        .simultaneousGesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("lnowCard")).onEnded { g in
            if abs(g.translation.width) < 10 && abs(g.translation.height) < 10 { tap(g.location) }
        })
        .task {
            while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 2_200_000_000)
                    withAnimation(.easeInOut(duration: 0.13)) { zap = true }
                    try? await Task.sleep(nanoseconds: 260_000_000)
                    withAnimation(.easeInOut(duration: 0.13)) { zap = false }
            }
        }
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { tap(.zero) }
    }
}

struct LogRow: View {
    @EnvironmentObject var store: Store
    let x: LogEntry
    let now: Date
    let open: Bool
    let toggle: () -> Void
    let close: () -> Void
    @State private var s = Date()
    @State private var e = Date()
    @State private var hasE = false

    var body: some View {
        let d = Date(timeIntervalSince1970: x.s / 1000)
        VStack(alignment: .leading, spacing: 8) {
            Button(action: toggle) {
                HStack(spacing: 12) {
                    Text("\(K.dn(d)), \(K.dm(d)) · \(K.tm(d))–\(x.e.map { K.tm(Date(timeIntervalSince1970: $0 / 1000)) } ?? "зараз")")
                        .font(AppFont.manrope(16, .bold)).multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                    Text(durMs(((x.e ?? now.timeIntervalSince1970 * 1000) - x.s) / 1000))
                        .font(AppFont.manrope(14, .bold)).foregroundColor(Theme.mute)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if open {
                VStack(alignment: .leading, spacing: 8) {
                    DatePicker("Зникло", selection: $s).environment(\.timeZone, K.tz)
                    Toggle("Світло дали", isOn: $hasE.animation())
                    if hasE { DatePicker("Дали", selection: $e).environment(\.timeZone, K.tz) }
                    HStack(spacing: 8) {
                        Button(action: saveEdit) {
                            Text("Зберегти").font(AppFont.manrope(16, .bold)).foregroundColor(Theme.bg)
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .background(Theme.ink, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .buttonStyle(Press())
                        Button(action: del) {
                            Text("Видалити").font(AppFont.manrope(16, .bold)).foregroundColor(Theme.danger)
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .buttonStyle(Press())
                    }
                }
                .font(AppFont.manrope(14, .medium))
                .foregroundColor(Theme.mute)
                .tint(Theme.b)
                .transition(.opacity.combined(with: .offset(y: -6)))
                .onAppear {
                    s = d
                    hasE = x.e != nil
                    e = x.e.map { Date(timeIntervalSince1970: $0 / 1000) } ?? Date()
                }
            }
        }
        .padding(.vertical, 10)
        .overlay(alignment: .top) { Theme.line.frame(height: 1) }
    }

    private func saveEdit() {
        let sv = s.timeIntervalSince1970 * 1000, ev: Double? = hasE ? e.timeIntervalSince1970 * 1000 : nil
        if let ev, ev <= sv { store.toast("Час «дали» має бути пізніше, ніж «зникло»"); return }
        let old = store.S.log
        guard let i = store.S.log.firstIndex(where: { $0.s == x.s }) else { return }
        store.S.log[i].s = sv
        store.S.log[i].e = ev
        store.S.log.sort { $0.s < $1.s }
        close()
        store.save()
        store.toast("Збережено") { store.S.log = old; store.save() }
    }

    private func del() {
        let old = store.S.log
        store.S.log.removeAll { $0.s == x.s }
        close()
        store.save()
        store.toast("Запис видалено") { store.S.log = old; store.save() }
    }
}
