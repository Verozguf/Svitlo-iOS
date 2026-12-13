import SwiftUI

// Головний екран у стилі сайту: жовта / синя верхня картка, смужка доби, підсумки, список відрізків.
struct ContentView: View {
    @EnvironmentObject var store: Store
    @Environment(\.scenePhase) private var scenePhase
    @State private var showSettings = false
    @State private var tomorrow = false

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                Hero(data: store.data, queue: store.queue, error: store.needsSetup ? nil : store.error,
                     loading: store.loading && store.data == nil) { showSettings = true }

                VStack(alignment: .leading, spacing: 0) {
                    if store.needsSetup {
                        SetupCard { showSettings = true }
                    } else if let d = store.data {
                        if d.checked?.mayBeInaccurate == true {
                            Disp(title: "Графік може бути неточним",
                                 text: "Джерела розходяться щодо годин для вашої черги.", ok: false)
                        } else if d.checked?.correctedFromOblenergo == true {
                            Disp(title: "Звірено з сайтом обленерго",
                                 text: d.checked?.byAI == true ? "Графік уточнено за дописом обленерго (ШІ)." : "Графік уточнено за сайтом обленерго.",
                                 ok: true)
                        }
                        Seg(tomorrow: $tomorrow)
                        DayView(outages: tomorrow ? d.tomorrow : d.today, isToday: !tomorrow)
                            .id(tomorrow)
                        FooterCard(data: d, lastLoad: store.lastLoad, loading: store.loading) {
                            Task { await store.load() }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 22)
                .padding(.bottom, 40)
            }
        }
        .background(Theme.bg.ignoresSafeArea())
        .foregroundColor(Theme.ink)
        .refreshable { await store.load() }
        .sheet(isPresented: $showSettings, onDismiss: { Task { await store.load() } }) {
            SettingsView().environmentObject(store)
        }
        // Оновлення: щодві хвилини або одразу після наступної зміни, що раніше.
        .task(id: store.queue + store.key) {
            guard !store.needsSetup else { return }
            while !Task.isCancelled {
                await store.load()
                var wait: TimeInterval = 120
                if let at = store.data?.next?.date, at.timeIntervalSinceNow > 0, store.error == nil {
                    wait = min(wait, at.timeIntervalSinceNow + 5)
                }
                try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            }
        }
        .onChange(of: scenePhase) { phase in
            if phase == .active, !store.needsSetup { Task { await store.load() } }
        }
    }
}

// MARK: - Верхня картка

struct Hero: View {
    let data: NowResponse?
    let queue: String
    let error: String?
    let loading: Bool
    let openSettings: () -> Void

    private var light: Bool? { data?.light }
    private var ink: Color { Theme.heroInk(light) }
    private var bg: Color { Theme.heroBG(light) }

    private var title: String {
        guard data != nil else { return loading ? "Завантаження…" : "Світло" }
        switch light {
        case .some(true): return "Світло є"
        case .some(false): return "Світла немає"
        case .none: return "Графіка ще немає"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                Button(action: openSettings) {
                    HStack(spacing: 6) {
                        Text("Черга").font(AppFont.manrope(16, .extraBold))
                        Text(queue).font(AppFont.manrope(13, .bold))
                    }
                    .foregroundColor(bg)
                    .padding(.horizontal, 14)
                    .frame(height: 40)
                    .background(Capsule().fill(ink))
                }
                Spacer()
                Button(action: openSettings) {
                    Image(systemName: "gearshape").font(.system(size: 18, weight: .semibold))
                        .frame(width: 40, height: 40)
                        .overlay(Circle().stroke(ink, lineWidth: 2))
                        .opacity(0.85)
                }
                .accessibilityLabel("Налаштування")
            }
            .padding(.bottom, 12)

            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Черга \(queue)").font(AppFont.manrope(15, .bold)).opacity(0.85)
                    Text(title)
                        .font(AppFont.unbounded(38))
                        .lineLimit(2)
                        .minimumScaleFactor(0.6)
                        .padding(.top, 4)
                    if let n = data?.next, let at = n.date {
                        TimelineView(.periodic(from: .now, by: 1)) { ctx in
                            Text(Sched.clock(Int(at.timeIntervalSince(ctx.date).rounded(.up))))
                                .font(AppFont.unbounded(52, .medium).monospacedDigit())
                                .tracking(-1.5)
                                .lineLimit(1)
                                .minimumScaleFactor(0.5)
                        }
                        .padding(.top, 12)
                        Text(nextText(n))
                            .font(AppFont.manrope(17, .bold))
                            .padding(.top, 8)
                    } else if data?.light != nil {
                        Text("Змін за графіком не очікується")
                            .font(AppFont.manrope(17, .bold)).padding(.top, 12)
                    }
                    if let u = data?.updated, let d = APIDates.parse(u) {
                        Text("Графік оновлено о " + Sched.time(d))
                            .font(AppFont.manrope(13, .medium)).opacity(0.72).padding(.top, 6)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Orb(light: light, progress: progress)
                    .frame(width: 120, height: 120)
            }

            if let e = error {
                Label(e, systemImage: "wifi.exclamationmark")
                    .font(AppFont.manrope(15, .bold))
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(Theme.red, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .padding(.top, 14)
            }

            if let d = data {
                HStack {
                    Text("Сьогодні")
                    Spacer()
                    Text(Sched.dayTitle(Date()))
                }
                .font(AppFont.manrope(14, .bold))
                .padding(.top, 20).padding(.bottom, 6)
                DayBar(outages: d.today, showNow: true, height: 34, outline: ink)
            }
        }
        .foregroundColor(ink)
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 22)
        .background(bg.ignoresSafeArea(edges: .top))
        .animation(.easeInOut(duration: 0.5), value: light)
    }

    private func nextText(_ n: NextChange) -> String {
        let when = (n.tomorrow ? "завтра " : "") + "о " + n.time
        switch n.light {
        case .some(true): return "Увімкнуть " + when
        case .some(false): return "Відключення " + when
        case .none: return "Зміна " + when
        }
    }

    /// Яку частку поточного відрізка вже минуло — для кільця навколо лампочки.
    private var progress: Double {
        guard let d = data, let today = d.today, let at = d.next?.date else { return 0 }
        let now = Sched.nowMinute()
        guard let p = Sched.periods(today).first(where: { Double($0.from) <= now && now < Double($0.to) }) else { return 0 }
        let start = Sched.kyiv.startOfDay(for: Date()).addingTimeInterval(Double(p.from) * 60)
        let total = at.timeIntervalSince(start)
        return total > 0 ? min(1, max(0, Date().timeIntervalSince(start) / total)) : 0
    }
}

// Лампочка в кільці, як на сайті.
struct Orb: View {
    let light: Bool?
    let progress: Double
    @State private var pulse = false

    var body: some View {
        ZStack {
            if light == true {
                Circle()
                    .fill(RadialGradient(colors: [.white.opacity(0.75), .white.opacity(0)], center: .center, startRadius: 0, endRadius: 80))
                    .scaleEffect(pulse ? 1.2 : 1.35)
                    .opacity(pulse ? 0.5 : 1)
                    .onAppear {
                        withAnimation(.easeInOut(duration: 1.7).repeatForever(autoreverses: true)) { pulse = true }
                    }
            }
            Circle().stroke(lineWidth: 6).opacity(0.18)
            Circle()
                .trim(from: 0, to: progress)
                .stroke(style: StrokeStyle(lineWidth: 6, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.easeInOut(duration: 0.6), value: progress)
            Image(systemName: light == true ? "lightbulb.fill" : light == false ? "lightbulb.slash" : "lightbulb")
                .font(.system(size: 50, weight: .semibold))
                .opacity(light == false ? 0.8 : 1)
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Смужка доби: жовте — світло є, синє — немає; кожні 3 години поділка.

struct DayBar: View {
    let outages: [Outage]?
    var showNow = false
    var height: CGFloat = 50
    var outline: Color? = nil

    private var radius: CGFloat { height > 40 ? 14 : 10 }

    var body: some View {
        VStack(spacing: 5) {
            GeometryReader { g in
                let w = g.size.width
                ZStack(alignment: .leading) {
                    if let o = outages {
                        Theme.y
                        ForEach(o) { x in
                            let a = CGFloat(Sched.minutes(x.from)) / 1440 * w
                            let b = CGFloat(Sched.minutes(x.to)) / 1440 * w
                            Theme.b.frame(width: max(1, b - a)).offset(x: a)
                        }
                        ForEach(1..<8, id: \.self) { i in
                            Color.black.opacity(0.22).frame(width: 1).offset(x: w * CGFloat(i) / 8 - 1)
                        }
                    } else {
                        Stripes()
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
                .overlay {
                    if let c = outline {
                        RoundedRectangle(cornerRadius: radius, style: .continuous).stroke(c, lineWidth: 2)
                    }
                }
                .overlay(alignment: .leading) {
                    if showNow, outages != nil {
                        TimelineView(.periodic(from: .now, by: 30)) { ctx in
                            RoundedRectangle(cornerRadius: 2)
                                .fill(Color(hex: 0x111111))
                                .frame(width: 4, height: height + 4)
                                .overlay(RoundedRectangle(cornerRadius: 2).stroke(Color.white, lineWidth: 2))
                                .offset(x: CGFloat(Sched.nowMinute(ctx.date)) / 1440 * w - 2)
                        }
                    }
                }
            }
            .frame(height: height)
            HStack(spacing: 0) {
                ForEach(Array(stride(from: 0, through: 24, by: 3)), id: \.self) { h in
                    Text(String(format: "%02d", h))
                        .font(AppFont.manrope(13, .medium).monospacedDigit())
                        .opacity(0.7)
                    if h < 24 { Spacer(minLength: 0) }
                }
            }
        }
        .accessibilityHidden(true)
    }
}

struct Stripes: View {
    var body: some View {
        Canvas { ctx, size in
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.gray.opacity(0.08)))
            var x: CGFloat = -size.height
            while x < size.width {
                var p = Path()
                p.move(to: CGPoint(x: x, y: size.height))
                p.addLine(to: CGPoint(x: x + size.height, y: 0))
                p.addLine(to: CGPoint(x: x + size.height + 8, y: 0))
                p.addLine(to: CGPoint(x: x + 8, y: size.height))
                ctx.fill(p, with: .color(.gray.opacity(0.2)))
                x += 16
            }
        }
    }
}

// MARK: - Сьогодні / Завтра

struct Seg: View {
    @Binding var tomorrow: Bool
    @Namespace private var ns

    var body: some View {
        HStack(spacing: 4) {
            item("Сьогодні", selected: !tomorrow) { tomorrow = false }
            item("Завтра", selected: tomorrow) { tomorrow = true }
        }
        .padding(4)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .padding(.vertical, 10)
    }

    private func item(_ t: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button {
            withAnimation(.spring(response: 0.45, dampingFraction: 0.75)) { action() }
        } label: {
            Text(t)
                .font(AppFont.manrope(16, .bold))
                .foregroundColor(Theme.ink)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background {
                    if selected {
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(Theme.card2)
                            .shadow(color: .black.opacity(0.16), radius: 3, y: 1)
                            .matchedGeometryEffect(id: "th", in: ns)
                    }
                }
        }
        .buttonStyle(.plain)
    }
}

struct DayView: View {
    let outages: [Outage]?
    let isToday: Bool

    private var day: Date {
        isToday ? Date() : (Sched.kyiv.date(byAdding: .day, value: 1, to: Date()) ?? Date())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(Sched.dayTitle(day))
                .font(AppFont.manrope(14, .medium)).foregroundColor(Theme.mute)
                .padding(.bottom, 8)
            DayBar(outages: outages, showNow: isToday)

            if let o = outages {
                let off = o.reduce(0) { $0 + $1.minutes }
                HStack(spacing: 8) {
                    SumTile(minutes: off, label: "без світла", bg: Theme.b, fg: .white)
                    SumTile(minutes: 1440 - off, label: "зі світлом", bg: Theme.y, fg: Color(hex: 0x111111))
                }
                .padding(.top, 16).padding(.bottom, 6)
                PeriodList(periods: Sched.periods(o), isToday: isToday)
                Legend().padding(.vertical, 16)
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "calendar.badge.clock").font(.system(size: 40)).opacity(0.55)
                    Text("Графік ще не опубліковано").font(AppFont.unbounded(17, .bold))
                    Text(isToday ? "Щойно обленерго його оприлюднить, він з'явиться тут." : "Графік на завтра зазвичай з'являється ввечері.")
                        .font(AppFont.manrope(15, .medium)).foregroundColor(Theme.mute)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 22).padding(.bottom, 8)
            }
        }
    }
}

struct SumTile: View {
    let minutes: Int
    let label: String
    let bg: Color
    let fg: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text("\(minutes / 60)").font(AppFont.unbounded(30, .medium))
                Text("год").font(AppFont.unbounded(16, .medium))
                if minutes % 60 > 0 {
                    Text("\(minutes % 60)").font(AppFont.unbounded(30, .medium)).padding(.leading, 4)
                    Text("хв").font(AppFont.unbounded(16, .medium))
                }
            }
            .lineLimit(1).minimumScaleFactor(0.6)
            Text(label).font(AppFont.manrope(14, .medium)).opacity(0.8)
        }
        .foregroundColor(fg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14).padding(.vertical, 12)
        .background(bg, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

struct PeriodList: View {
    let periods: [Period]
    let isToday: Bool

    private func contains(_ p: Period, _ now: Double) -> Bool { Double(p.from) <= now && now < Double(p.to) }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { ctx in
            let now = isToday ? Sched.nowMinute(ctx.date) : -1
            VStack(spacing: 0) {
                ForEach(Array(periods.enumerated()), id: \.element) { pair in
                    let i = pair.offset, p = pair.element
                    let isNow = contains(p, now)
                    let prevNow = i > 0 && contains(periods[i - 1], now)
                    PeriodRow(p: p, isNow: isNow, past: Double(p.to) <= now,
                              left: isNow ? Int((Double(p.to) - now).rounded()) : nil,
                              topLine: i > 0 && !isNow && !prevNow)
                }
            }
        }
    }
}

struct PeriodRow: View {
    let p: Period
    let isNow: Bool
    let past: Bool
    let left: Int?
    let topLine: Bool

    var body: some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 4)
                .fill(p.off ? Theme.b : Theme.y)
                .frame(width: 8)
                .opacity(past ? 0.35 : 1)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(Sched.hm(p.from))–\(Sched.hm(p.to))")
                    .font(AppFont.unbounded(21, .medium).monospacedDigit())
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .foregroundColor(past ? Theme.mute : Theme.ink)
                HStack(spacing: 6) {
                    Text(p.off ? "Немає світла" : "Світло є")
                        .font(AppFont.manrope(15, .bold))
                        .foregroundColor(past ? Theme.mute : p.off ? Theme.bInk : Theme.ink)
                    if isNow {
                        Text("зараз")
                            .font(AppFont.manrope(12, .extraBold))
                            .foregroundColor(Theme.bg)
                            .padding(.horizontal, 7)
                            .background(Theme.ink, in: RoundedRectangle(cornerRadius: 6))
                    }
                }
            }
            Spacer(minLength: 4)
            Text(left.map { "ще " + Sched.dur($0) } ?? Sched.dur(p.minutes))
                .font(AppFont.manrope(16, .extraBold))
                .foregroundColor(past ? Theme.mute : Theme.ink)
                .lineLimit(1)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 12)
        .padding(.horizontal, isNow ? 12 : 0)
        .background {
            if isNow { RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.card) }
        }
        .overlay(alignment: .top) {
            if topLine { Theme.line.frame(height: 1) }
        }
    }
}

struct Legend: View {
    var body: some View {
        HStack(spacing: 16) {
            item(Theme.y, "світло є")
            item(Theme.b, "відключення")
        }
        .font(AppFont.manrope(14, .medium))
        .foregroundColor(Theme.mute)
    }
    private func item(_ c: Color, _ t: String) -> some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 4).fill(c).frame(width: 14, height: 14)
            Text(t)
        }
    }
}

// MARK: - Дрібниці

/// Жовта (попередження) або зелена (звірено) плашка, як .disp на сайті.
struct Disp: View {
    let title: String
    let text: String
    let ok: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(AppFont.unbounded(15, .bold))
            Text(text).font(AppFont.manrope(15, .medium))
        }
        .foregroundColor(ok ? Color.ld(0x14532d, 0xb7f0cb) : Color.ld(0x5c4300, 0xffe4a3))
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16).padding(.vertical, 14)
        .background(ok ? Color.ld(0xe3f4ea, 0x12351f) : Color.ld(0xfff4d6, 0x3a2f0b),
                    in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .padding(.bottom, 14)
    }
}

struct SetupCard: View {
    let open: () -> Void
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "key.fill").font(.system(size: 40)).opacity(0.55)
            Text("Потрібен API-ключ").font(AppFont.unbounded(17, .bold))
            Text("Вставте ключ (секрет API_KEY з Cloudflare) і виберіть свою чергу.")
                .font(AppFont.manrope(15, .medium)).foregroundColor(Theme.mute)
                .multilineTextAlignment(.center)
            Button(action: open) {
                Text("Відкрити налаштування")
                    .font(AppFont.manrope(15, .bold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 20).padding(.vertical, 11)
                    .background(Theme.b, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .padding(.top, 6)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 22)
    }
}

struct FooterCard: View {
    let data: NowResponse
    let lastLoad: Date?
    let loading: Bool
    let refresh: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(status).font(AppFont.manrope(14, .medium))
            Button(action: refresh) {
                HStack(spacing: 10) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 19, weight: .bold))
                    Text(loading ? "Оновлюю…" : "Оновити зараз").font(AppFont.manrope(17, .bold))
                }
                .foregroundColor(.white)
                .frame(maxWidth: .infinity, minHeight: 52)
                .background(Theme.b, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .shadow(color: Theme.b.opacity(0.5), radius: 9, y: 6)
                .opacity(loading ? 0.85 : 1)
            }
            .buttonStyle(.plain)
            .disabled(loading)
            if let s = data.source {
                Text("Дані: \(s). Офіційне джерело — сайт Хмельницькобленерго.")
                    .font(AppFont.manrope(14, .medium)).foregroundColor(Theme.mute)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .padding(.top, 12)
    }

    private var status: String {
        var s: [String] = []
        if let u = data.updated, let d = APIDates.parse(u) { s.append("Графік оновлено о \(Sched.time(d)).") }
        if let l = lastLoad { s.append("Перевірено о \(Sched.time(l)).") }
        return s.joined(separator: " ")
    }
}
