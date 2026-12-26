import SwiftUI
import Combine

// Верхній блок (header#hero): графіки-«пігулки», стан, відлік, лампочка, смужка доби, гірлянда й сніг.

/// Зимове оформлення (грудень–лютий); вимикається в «Налаштуваннях» → «Оформлення»
func isWinter(_ d: Date = Date()) -> Bool {
    !UserDefaults.standard.bool(forKey: "winterOff") && [12, 1, 2].contains(K.parts(d).month ?? 0)
}

struct Hero: View {
    @EnvironmentObject var store: Store
    let safeTop: CGFloat
    let width: CGFloat
    @State private var flip = 0
    @State private var lastS: Int? = nil
    @State private var swapOn = true
    @State private var heroSize: CGSize = .zero
    @State private var flash: Double = 0     // спалах (дали світло) або затемнення (вимкнули)
    @State private var flashOn = true
    @Environment(\.scenePhase) private var phase   // повернулися в програму — одразу перерахувати

    var body: some View {
        let _ = phase
        // весь блок — раз на хвилину; щосекунди змінюється лише відлік (CountdownLive)
        TimelineView(Beat(60)) { ctx in
            content(now: ctx.date.live)
        }
    }

    @ViewBuilder
    private func content(now: Date) -> some View {
        let p = store.cur
        let map = store.dayMap(p.q)
        let tr = store.track(p.q)
        let v = tr.v(now)
        let n: Change? = v == -1 ? nil : tr.next(now)
        let since = tr.prev(now)
        let ink = Theme.heroInk(v), bg = Theme.heroBG(v)
        let winter = isWinter(now)
        let pt = max(14, safeTop) + (winter ? 28 : 0)

        VStack(alignment: .leading, spacing: 0) {
            TopRow(v: v)
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 0) {
                    Text("\(store.pname(p)) · черга \(p.q)")
                        .font(AppFont.manrope(15, .bold)).opacity(0.85)
                        .accessibilityIdentifier("heroName")   // для автоперевірки свайпу
                    Text(waiting ? "Завантаження…" : label(v))
                        .font(AppFont.unbounded(min(54, max(34, width * 0.095))))
                        .lineSpacing(-4)
                        .lineLimit(waiting ? 1 : nil).minimumScaleFactor(waiting ? 0.5 : 1)   // одне слово: не розривати на два рядки
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 4)
                        .modifier(FlipRise(tick: flip))
                        .accessibilityAddTraits(.isHeader)
                    if v == -1 {
                        WaitDots(width: width, idle: store.heroHidden).padding(.top, 12)
                    } else {
                        CountdownLive(to: n?.t, width: width, on: !store.heroHidden)
                            .id(store.clock)
                            .padding(.top, 12)
                    }
                    Text(nxText(v, n, now))
                        .font(AppFont.manrope(17, .bold))
                        .padding(.top, 8)
                    let fr = fresh(now)
                    if !fr.isEmpty {
                        Text(fr).font(AppFont.manrope(13, .medium)).monospacedDigit().opacity(0.72).padding(.top, 6)
                    }
                    PowerPill(now: now, ink: ink)
                    if let ny = nyText(now) {
                        Text(ny)
                            .font(AppFont.manrope(13, .bold))
                            .padding(.horizontal, 11).padding(.top, 4).padding(.bottom, 5)
                            .background(Capsule().fill(ink.opacity(0.13)))
                            .padding(.top, 8)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Orb(v: v, frac: frac(since, n, now), flip: flip, idle: store.heroHidden)
                    .frame(width: min(168, max(112, width * 0.32)), height: min(168, max(112, width * 0.32)))
            }
            .opacity(swapOn ? 1 : 0)
            .offset(x: swapOn ? 0 : store.swapDir)

            VStack(spacing: 0) {
                HStack {
                    Text("Сьогодні")
                    Spacer()
                    Text(K.fdate(now))
                }
                .font(AppFont.manrope(14, .bold))
                .padding(.bottom, 6)
                Bar(m: map[K.key(now)], size: .hero, showNow: true, ring: ink, drift: !store.heroHidden)
                Ticks()
            }
            .padding(.top, 20)

            if let b = store.banner {
                HStack(spacing: 10) {
                    Text(b).font(AppFont.manrope(16, .bold)).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button("Добре") { withAnimation(.easeOut(duration: 0.2)) { store.banner = nil } }
                        .font(AppFont.manrope(16, .bold))
                        .padding(.horizontal, 16).frame(minHeight: 36)
                        .background(Color.white.opacity(0.2), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .buttonStyle(Press())
                }
                .foregroundColor(.white)
                .padding(.horizontal, 14).padding(.vertical, 10)
                .background(Theme.red, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .padding(.top, 14)
                .transition(.asymmetric(insertion: .offset(y: -12).combined(with: .scale(scale: 0.97)).combined(with: .opacity), removal: .opacity))
            }
        }
        .foregroundColor(ink)
        .animation(.easeInOut(duration: 0.5), value: v)
        .padding(.horizontal, 16)
        .padding(.top, pt)
        .padding(.bottom, winter ? 40 : 22)
        .background {
            ZStack {
                bg
                if winter {
                    Snow(dark: v == 1, idle: store.heroHidden)
                    Garland(v: v, pb: v == 1 ? max(0, 4 - Int(now.timeIntervalSince(since) / 3600)) : 4,
                            padTop: pt, ink: ink, idle: store.heroHidden)
                }
                // зміна стану: світло дали — біле сяйво розходиться від лампочки; вимкнули — коротке затемнення
                if flash > 0 {
                    if flashOn {
                        RadialGradient(colors: [.white.opacity(0.85), .white.opacity(0)],
                                       center: UnitPoint(x: 0.8, y: 0.35), startRadius: 0, endRadius: 520 * (1.6 - flash * 0.8))
                            .opacity(flash)
                    } else {
                        Color.black.opacity(0.45 * flash)
                    }
                }
            }
            .animation(.easeInOut(duration: 0.5), value: v)
            .allowsHitTesting(false)
        }
        .clipped()
        .onChange(of: v) { nv in
            let same = Date().timeIntervalSince(store.lastSwitch) > 1.5   // щойно перемкнули графік — не спалах
            if let l = lastS, l != nv {
                flip += 1
                // лише справжня зміна світла в цьому графіку, не перемикання між графіками
                if same && l != -1 && nv != -1 {
                    flashOn = nv == 0
                    flash = 1
                    withAnimation(.easeOut(duration: nv == 0 ? 1.1 : 0.8)) { flash = 0 }
                    if nv == 0 { Haptic.on() } else { Haptic.off() }
                }
            }
            lastS = nv
        }
        .onAppear { lastS = v }
        .onChange(of: store.S.active) { _ in
            swapOn = false
            withAnimation(.timingCurve(0.2, 0.8, 0.2, 1, duration: 0.42)) { swapOn = true }
        }
    }

    /// перше завантаження: графіка ще немає, але й помилки немає
    private var waiting: Bool { store.S.data == nil && store.loadErr == nil }

    private func label(_ v: Int) -> String { v == 0 ? "Світло є" : v == 1 ? "Світла немає" : "Графіка немає" }

    private func nxText(_ v: Int, _ n: Change?, _ now: Date) -> String {
        if let n {
            let dd = K.dayDiff(n.t, now)
            if n.v == -1 {
                return n.t.timeIntervalSince(K.day0(now)) > 36 * 3600 && dd > 1
                    ? "Відключень до кінця завтра не заплановано"
                    : (dd > 1 ? "Відключень до кінця завтра не заплановано" : "До кінця доби. Графік на завтра ще не опубліковано")
            }
            return (n.v == 0 ? "Увімкнуть " : "Відключення ") + (dd > 0 ? "завтра о " : "о ") + K.tm(n.t)
        }
        if v == -1 {
            if waiting { return "Беру свіжий графік" }
            if store.loadErr == nil, store.S.data?.notAnnounced(now) != nil { return "Обленерго не оголошувало відключень на сьогодні." }
            return store.loadErr != nil && store.S.data == nil ? "Не вдалося завантажити графік. Перевірте інтернет." : "На сьогодні графік ще не опубліковано."
        }
        return "Змін за графіком більше немає"
    }

    private func fresh(_ now: Date) -> String {
        guard store.S.data != nil else { return "" }
        if store.loadErr != nil { return "Немає зв’язку · збережений графік" }
        let f = store.S.fetchedAt
        guard f > 0 else { return "" }
        let mi = Int((now.timeIntervalSince1970 * 1000 - f) / 60000)
        return mi < 1 ? "Оновлено щойно" : mi < 60 ? "Оновлено \(mi) хв тому" : "Оновлено о " + K.tm(Date(timeIntervalSince1970: f / 1000))
    }

    private func nyText(_ now: Date) -> String? {
        let p = K.parts(now), m = p.month ?? 0, d = p.day ?? 0
        if m == 12 {
            let n = 32 - d
            let w = n % 10 == 1 && n % 100 != 11 ? "день" : ([2, 3, 4].contains(n % 10) && ![12, 13, 14].contains(n % 100) ? "дні" : "днів")
            return n == 1 ? "🎄 Завтра Новий рік!" : "🎄 До Нового року \(n) \(w)"
        }
        if m == 1 && d <= 7 { return "🎉 З Новим роком!" }
        return nil
    }

    private func frac(_ st: Date, _ n: Change?, _ now: Date) -> Double {
        guard let n else { return 0 }
        let tot = n.t.timeIntervalSince(st)
        return tot > 0 ? min(1, max(0, now.timeIntervalSince(st) / tot)) : 0
    }
}

/// #st: при зміні стану текст «підіймається»
struct FlipRise: ViewModifier {
    let tick: Int
    @State private var on = true
    func body(content: Content) -> some View {
        content.opacity(on ? 1 : 0).offset(y: on ? 0 : 12)
            .onChange(of: tick) { _ in
                on = false
                withAnimation(.timingCurve(0.2, 0.8, 0.2, 1, duration: 0.5)) { on = true }
            }
    }
}

// MARK: - Пігулки графіків і пошук

struct TopRow: View {
    @EnvironmentObject var store: Store
    let v: Int

    var body: some View {
        let bg = Theme.heroBG(v)
        HStack(alignment: .top, spacing: 8) {
            ScrollViewReader { sr in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(store.S.profiles) { p in
                        let on = p.id == store.S.active
                        Button {
                            withAnimation(.easeInOut(duration: 0.3)) { store.selectProfile(p.id) }
                        } label: {
                            HStack(spacing: 6) {
                                Text(store.pname(p)).font(AppFont.manrope(16, .extraBold))
                                Text(p.q).font(AppFont.manrope(13, .bold))
                            }
                            .foregroundColor(on ? bg : Theme.heroInk(v))   // nil давав темний текст на синьому тлі
                            .padding(.horizontal, 14)
                            .frame(minHeight: 40)
                            .background(Capsule().fill(on ? Theme.heroInk(v) : .clear))
                            .overlay(Capsule().stroke(Theme.heroInk(v), lineWidth: 2))
                            .opacity(on ? 1 : 0.75)
                        }
                        .buttonStyle(Press())
                        .id(p.id as String?)
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                    Button { store.addProfile() } label: {
                        Text("+").font(AppFont.manrope(22, .bold))
                            .frame(width: 40, height: 40)
                            .overlay(Circle().stroke(Theme.heroInk(v), lineWidth: 2))
                            .opacity(0.75)
                    }
                    .buttonStyle(Press())
                    .accessibilityLabel("Додати графік")
                }
                .padding(.vertical, 4).padding(.horizontal, 2)
            }
            // вибраний графік завжди видно, навіть якщо їх багато й перемкнули свайпом
            .onAppear { sr.scrollTo(store.S.active, anchor: .center) }
            .onChange(of: store.S.active) { id in withAnimation(EASE) { sr.scrollTo(id, anchor: .center) } }
            }
            .padding(.bottom, 8)
            Button { store.addProfile(find: true) } label: {
                SVGIcon(d: Icons.search, width: 2.4)
                    .frame(width: 19, height: 19)
                    .frame(width: 40, height: 40)
                    .overlay(Circle().stroke(Theme.heroInk(v), lineWidth: 2))
                    .opacity(0.85)
            }
            .buttonStyle(Press(scale: 0.88))
            .padding(.top, 4)
            .accessibilityLabel("Знайти чергу за адресою")
        }
    }
}

// MARK: - Відлік

/// Єдине, що змінюється щосекунди. Поки блок за екраном, стоїть.
struct CountdownLive: View {
    let to: Date?
    let width: CGFloat
    let on: Bool
    var body: some View {
        if let to {
            TimelineView(Beat(1, on: on)) { ctx in
                Countdown(text: CountdownLive.text(to, ctx.date.live), width: width)
            }
        } else {
            Countdown(text: "—", width: width)
        }
    }
    static func text(_ to: Date, _ now: Date) -> String {
        let s = max(0, Int(to.timeIntervalSince(now).rounded(.up)))
        return "\(s / 3600):\(pad((s / 60) % 60)):\(pad(s % 60))"
    }
}

/// кожна цифра, що змінилась, «падає» згори
struct Countdown: View {
    let text: String
    let width: CGFloat

    var body: some View {
        let long = text.count > 7
        let size = long ? min(56, max(34, width * 0.10)) : min(68, max(42, width * 0.125))
        HStack(spacing: 0) {
            ForEach(Array(text.enumerated()), id: \.offset) { i, c in
                Text(String(c))
                    .id("\(i)-\(c)")
                    .transition(.asymmetric(insertion: .offset(y: -size * 0.4).combined(with: .opacity), removal: .identity))
            }
        }
        .font(AppFont.unbounded(size, .medium).monospacedDigit())
        .tracking(-size * 0.03)
        .lineLimit(1)
        .animation(.timingCurve(0.2, 0.8, 0.2, 1, duration: 0.4), value: text)
        .accessibilityElement()
        .accessibilityLabel(text == "—" ? "" : "Залишилося " + text)
    }
}

// MARK: - Графіка немає: програма «чекає»

/// Рух без кінця, який справді зупиняється: `on` стає false — анімацію прибрано, а не лише сховано.
/// Починаємо на наступному кроці, коли розміри вже відомі, інакше разом із рухом «поїхало» б і місце на екрані.
struct Loop: ViewModifier {
    let on: Bool
    let anim: Animation
    @Binding var go: Bool
    @State private var turn = 0     // увімкнули й одразу вимкнули: відкладений старт уже не потрібен
    func body(content: Content) -> some View {
        content
            .onAppear { set(on) }
            .onChange(of: on) { set($0) }
    }
    private func set(_ a: Bool) {
        var t = Transaction()
        t.disablesAnimations = true
        withTransaction(t) { go = false }
        turn += 1
        let mine = turn
        if a { DispatchQueue.main.async { if mine == turn { withAnimation(anim) { go = true } } } }
    }
}

/// три крапки замість відліку: підстрибують одна за одною
struct WaitDots: View {
    let width: CGFloat
    var idle = false
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var calm = isCalm()

    var body: some View {
        let h = min(68, max(42, width * 0.125))   // як у відліку: блок не змінює висоти
        // рух короткий і повільний: 30 кадрів досить
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduce || calm || idle)) { ctx in
            HStack(spacing: h * 0.2) {
                ForEach(0..<3, id: \.self) { i in
                    let k: Double = (reduce || calm) ? 0 : WaitDots.wave(ctx.date.timeIntervalSinceReferenceDate - Double(i) * 0.2)
                    Circle().frame(width: h * 0.22, height: h * 0.22)
                        .opacity(0.35 + 0.65 * k)
                        .offset(y: -h * 0.14 * CGFloat(k))
                }
            }
        }
        .frame(height: h * 1.2, alignment: .center)
        .modifier(CalmWatch(calm: $calm))
        .accessibilityHidden(true)
    }
    /// 0 → 1 → 0 за перші 0,9 с, далі пауза до 1,5 с
    static func wave(_ t: Double) -> Double {
        var x = t.truncatingRemainder(dividingBy: 1.5)
        if x < 0 { x += 1.5 }
        return x < 0.9 ? (1 - cos(x / 0.9 * 2 * .pi)) / 2 : 0
    }
}

/// промінь із хвостом, що йде по кільцю
struct SeekRing: View {
    let line: CGFloat
    let on: Bool
    let ink: Color
    @State private var go = false
    var body: some View {
        Circle()
            .trim(from: 0, to: 0.28)
            .stroke(AngularGradient(gradient: Gradient(colors: [ink.opacity(0), ink]), center: .center,
                                    startAngle: .degrees(0), endAngle: .degrees(0.28 * 360)),
                    style: StrokeStyle(lineWidth: line, lineCap: .butt))
            .rotationEffect(.degrees(go ? 169 : -191))   // починає й закінчує вгорі
            .modifier(Loop(on: on, anim: .linear(duration: 4).repeatForever(autoreverses: false), go: $go))
    }
}

/// «Завтра» ще не опубліковано: маленьке кільце з променем навколо місяця
struct WaitMoon: View {
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var calm = isCalm()
    var body: some View {
        ZStack {
            Circle().stroke(lineWidth: 3).opacity(0.18).padding(1.5)
            SeekRing(line: 3, on: !reduce && !calm, ink: Theme.ink).padding(1.5)
            SVGIcon(d: Icons.moon, width: 1.8).frame(width: 25, height: 25)
        }
        .frame(width: 56, height: 56)
        .opacity(0.7)
        .modifier(CalmWatch(calm: $calm))
        .accessibilityHidden(true)
    }
}

/// «Вдома»: крапка стану пульсує, поки датчик на зв'язку
struct BeatDot: View {
    let color: Color
    let on: Bool
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var calm = isCalm()
    @State private var go = false
    var body: some View {
        Circle().fill(color).frame(width: 10, height: 10)
            .background {
                Circle().fill(color)
                    .scaleEffect(go ? 2.8 : 1)
                    .opacity(go ? 0 : 0.55)
                    .modifier(Loop(on: on && !reduce && !calm, anim: .easeOut(duration: 2.2).repeatForever(autoreverses: false), go: $go))
            }
            .modifier(CalmWatch(calm: $calm))
            .accessibilityHidden(true)
    }
}

// MARK: - Лампочка в кільці

struct SVGShape: Shape {
    let d: String
    let box: CGRect
    func path(in rect: CGRect) -> Path {
        let s = min(rect.width / box.width, rect.height / box.height)
        let t = CGAffineTransform(translationX: -box.minX, y: -box.minY).concatenating(CGAffineTransform(scaleX: s, y: s))
        return SVGPath.path(d).applying(t)
    }
}

struct Orb: View {
    let v: Int
    let frac: Double
    let flip: Int
    var idle = false
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var pulse = false
    @State private var pop = false
    @State private var sway = false
    @State private var calm = isCalm()

    private let B = CGRect(x: -34, y: -18, width: 188, height: 196)
    private let glass = "M60 22c-25 0-42 19-42 42 0 16 8 26 16 35 5 6 8 11 8 18v6h36v-6c0-7 3-12 8-18 8-9 16-19 16-35 0-23-17-42-42-42z"

    /// лампочка «дихає», лише коли світло є і її видно
    private var alive: Bool { v == 0 && !idle && !reduce && !calm }
    /// графіка немає: по кільцю йде промінь, лампочка похитується
    private var waits: Bool { v == -1 && !idle && !reduce && !calm }
    private func beat(_ a: Bool) {
        if a { withAnimation(.easeInOut(duration: 1.7).repeatForever(autoreverses: true)) { pulse = true } }
        else { withAnimation(.easeOut(duration: 0.3)) { pulse = false } }
    }

    var body: some View {
        GeometryReader { g in
            let w = g.size.width
            let s = w / 188
            ZStack {
                // кільце: скільки минуло від попередньої зміни до наступної
                Circle().stroke(lineWidth: 7 * w / 160).opacity(0.18).padding(6 * w / 160)
                Circle()
                    .trim(from: 0, to: frac)
                    .stroke(style: StrokeStyle(lineWidth: 7 * w / 160, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .padding(6 * w / 160)
                    .animation(.easeInOut(duration: 0.6), value: frac)
                if v == -1 {
                    SeekRing(line: 7 * w / 160, on: waits, ink: Theme.heroInk(v)).padding(6 * w / 160)
                }
                // лампочка
                ZStack {
                    if v == 0 {
                        SVGShape(d: "M60 4v12M18 22l9 9M102 22l-9 9M4 64h12M116 64h-12", box: B)
                            .stroke(style: StrokeStyle(lineWidth: 6 * s, lineCap: .round))
                            .scaleEffect(pulse ? 1.07 : 1, anchor: UnitPoint(x: 94 / 188, y: 82 / 196))
                            .opacity(pulse ? 0.75 : 1)
                    }
                    SVGShape(d: glass, box: B).fill(v == 0 ? Color(hex: 0xfff8c4) : v == 1 ? Color(hex: 0x9fb3cf) : Color(hex: 0xe6e6e6))
                    SVGShape(d: glass, box: B).stroke(lineWidth: 5 * s)
                    SVGShape(d: "M38 52c3-10 10-16 19-18", box: B)
                        .stroke(Color.white, style: StrokeStyle(lineWidth: 6 * s, lineCap: .round))
                    SVGShape(d: "M50 123V96l10-14 10 14v27", box: B)
                        .stroke(style: StrokeStyle(lineWidth: 4 * s, lineJoin: .round))
                    SVGShape(d: "M44 123h32a4 4 0 0 1 4 4v2a4 4 0 0 1-4 4H44a4 4 0 0 1-4-4v-2a4 4 0 0 1 4-4z", box: B)
                    SVGShape(d: "M46 136h28a4 4 0 0 1 4 4v1a4 4 0 0 1-4 4H46a4 4 0 0 1-4-4v-1a4 4 0 0 1 4-4z", box: B).opacity(0.8)
                    SVGShape(d: "M50 148h20l-4 8H54z", box: B)
                }
                .frame(width: w, height: w)
                .animation(.easeInOut(duration: 0.5), value: v)
                .scaleEffect(pop ? 0.7 : 1)
                .rotationEffect(.degrees(pop ? -8 : 0))
                .rotationEffect(.degrees(waits ? (sway ? 5 : -5) : 0), anchor: UnitPoint(x: 0.5, y: 0.88))
                .modifier(Loop(on: waits, anim: .easeInOut(duration: 1.8).repeatForever(autoreverses: true), go: $sway))
            }
            .frame(width: w, height: w)
            .background {
                // сяйво (не впливає на розмір)
                Circle()
                    .fill(RadialGradient(colors: [.white.opacity(0.75), .white.opacity(0)], center: .center, startRadius: 0, endRadius: w * 0.8))
                    .frame(width: w * 1.6, height: w * 1.6)
                    .scaleEffect(v == 0 && pulse ? 0.9 : 1)
                    .opacity(v == 0 ? (pulse ? 0.5 : 1) : waits ? (sway ? 0.3 : 0.05) : 0)
                    .animation(.easeInOut(duration: 0.6), value: v)
                    .allowsHitTesting(false)
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .onAppear { beat(alive) }
        .onChange(of: alive) { a in beat(a) }
        .modifier(CalmWatch(calm: $calm))
        .onChange(of: flip) { _ in
            pop = true
            withAnimation(.spring(response: 0.5, dampingFraction: 0.45)) { pop = false }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Сніг (грудень — лютий)

/// Прикраси спиняємо в режимі енергозбереження (можна вимкнути в «Налаштуваннях» → «Оформлення») і коли телефон гріється
func isCalm() -> Bool {
    let p = ProcessInfo.processInfo
    return calmNow(lowPower: p.isLowPowerModeEnabled, hot: p.thermalState == .serious || p.thermalState == .critical,
                   keepMoving: UserDefaults.standard.bool(forKey: KEEP_MOVING))
}
func calmNow(lowPower: Bool, hot: Bool, keepMoving: Bool) -> Bool { hot || (lowPower && !keepMoving) }
/// true — анімації йдуть і в енергозбереженні; ключа немає — спиняються, як і було
let KEEP_MOVING = "keepMoving"
let calmChanged = Notification.Name("svitlo.calm")
/// стежить за енергозбереженням, нагріванням і вимикачем у «Налаштуваннях»
struct CalmWatch: ViewModifier {
    @Binding var calm: Bool
    func body(content: Content) -> some View {
        content
            .onReceive(NotificationCenter.default.publisher(for: calmChanged)) { _ in calm = isCalm() }
            .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange).receive(on: DispatchQueue.main)) { _ in calm = isCalm() }
            .onReceive(NotificationCenter.default.publisher(for: ProcessInfo.thermalStateDidChangeNotification).receive(on: DispatchQueue.main)) { _ in calm = isCalm() }
    }
}

final class Flakes {
    struct F { var x, y, r, v, sw, sa, ss, a: CGFloat }
    var f: [F] = []
    var size: CGSize = .zero
    var last: Date? = nil

    func mk(_ y: CGFloat?) -> F {
        let r = 0.6 + pow(CGFloat.random(in: 0...1), 2.4) * 2.8
        return F(x: CGFloat.random(in: 0...max(1, size.width)), y: y ?? CGFloat.random(in: 0...max(1, size.height)), r: r,
                 v: 12 + r * 11 + CGFloat.random(in: 0...8), sw: CGFloat.random(in: 0...6.28),
                 sa: 0.4 + CGFloat.random(in: 0...1.2), ss: 0.4 + CGFloat.random(in: 0...0.9), a: 0.45 + CGFloat.random(in: 0...0.5))
    }
    func resize(_ s: CGSize) {
        guard s != size else { return }
        size = s
        let n = Int(min(90, s.width * s.height / 2600))
        while f.count < n { f.append(mk(nil)) }
        if f.count > n { f.removeLast(f.count - n) }
    }
    func step(_ t: Date) {
        let dt = CGFloat(min(0.05, t.timeIntervalSince(last ?? t)))
        last = t
        for i in f.indices {
            f[i].y += f[i].v * dt
            f[i].sw += f[i].ss * dt
            f[i].x += sin(f[i].sw) * f[i].sa * dt * 10
            if f[i].y - f[i].r > size.height { f[i] = mk(-4) }
            if f[i].x < -4 { f[i].x = size.width + 4 } else if f[i].x > size.width + 4 { f[i].x = -4 }
        }
    }
}

struct Snow: View {
    let dark: Bool
    var idle = false
    @State private var fl = Flakes()
    @Environment(\.accessibilityReduceMotion) private var reduce

    @State private var calm = isCalm()

    var body: some View {
        if !reduce {
            // 30 кадрів на секунду досить для снігу; в режимі енергозбереження сніг зупиняється (isCalm)
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: calm || idle)) { ctx in
                Canvas { g, size in
                    fl.resize(size)
                    fl.step(ctx.date)
                    // сніжинки однакової яскравості — одним малюванням: 5 на кадр замість 90
                    var L = [Path](repeating: Path(), count: 5)
                    for f in fl.f {
                        let k = min(4, max(0, Int((f.a - 0.45) * 10)))
                        L[k].addEllipse(in: CGRect(x: f.x - f.r, y: f.y - f.r, width: f.r * 2, height: f.r * 2))
                    }
                    for k in 0..<5 {
                        g.opacity = (0.5 + Double(k) * 0.1) * (dark ? 0.75 : 1)
                        g.fill(L[k], with: .color(.white))
                    }
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .modifier(CalmWatch(calm: $calm))
        }
    }
}

// MARK: - Гірлянда: світиться, коли світло є; від павербанка — коли немає

struct Garland: View {
    let v: Int
    let pb: Int        // заряд павербанка, 0…4
    let padTop: CGFloat
    let ink: Color
    var idle = false
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var calm = isCalm()

    private let C: [Color] = [Color(hex: 0xff5a5a), Color(hex: 0xffd23f), Color(hex: 0x45e08f), Color(hex: 0x5aa8ff), Color(hex: 0xff8ad8)]

    var body: some View {
        // блимає повільно: 15 кадрів досить; вимкнена гірлянда не малюється зовсім
        let still = v == -1 || (v == 1 && pb == 0)
        TimelineView(.animation(minimumInterval: 1.0 / 15, paused: reduce || calm || idle || still)) { ctx in
            Canvas { g, size in draw(g, size, ctx.date.timeIntervalSinceReferenceDate) }
        }
        .modifier(CalmWatch(calm: $calm))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private struct Run { let path: Path; let yAt: (CGFloat) -> CGFloat }

    private func run(_ xa: CGFloat, _ xb: CGFloat, _ Y: CGFloat) -> Run {
        let y0: CGFloat = 4, sg: CGFloat = 10
        let len = xb - xa, n = max(1, Int((len / 86).rounded())), seg = len / CGFloat(n)
        var p = Path()
        p.move(to: CGPoint(x: xa, y: Y + y0))
        for i in 0..<n {
            p.addQuadCurve(to: CGPoint(x: xa + CGFloat(i + 1) * seg, y: Y + y0),
                           control: CGPoint(x: xa + (CGFloat(i) + 0.5) * seg, y: Y + y0 + 2 * sg))
        }
        let yAt: (CGFloat) -> CGFloat = { x in
            let k = min(CGFloat(n - 1), floor((x - xa) / seg))
            let t = (x - xa - k * seg) / seg
            return Y + y0 + sg * 4 * t * (1 - t)
        }
        return Run(path: p, yAt: yAt)
    }

    /// хвилі з CSS: tw (0.95↔0.35), tw2 (1↔0.7), twd (0.42↔0.15)
    private func wave(_ t: Double, _ period: Double, _ delay: Double, _ hi: Double, _ lo: Double) -> Double {
        let ph = (t + delay).truncatingRemainder(dividingBy: period) / period
        let k = (1 - cos(ph * 2 * .pi)) / 2      // 0 → 1 → 0
        return hi + (lo - hi) * k
    }

    /// Форма гірлянди: рахуємо, лише коли змінився розмір, а не в кожному кадрі
    final class Geo {
        var size: CGSize = .zero, padTop: CGFloat = -1
        var wire = Path(), sockets = Path(), shines = Path()
        var bulbs: [Path] = [], halos: [Path] = [], centers: [CGPoint] = []
    }
    @State private var geo = Geo()

    private func build(_ size: CGSize) {
        guard geo.size != size || geo.padTop != padTop else { return }
        geo.size = size; geo.padTop = padTop
        let W = size.width, H = size.height
        let E = W - 34, L: CGFloat = 3, step: CGFloat = 25, y0: CGFloat = 4
        let T = max(0, padTop - 28), B = H - 36
        let top = run(L, W + 6, T), bot = run(L, E, B)
        var wire = top.path
        wire.move(to: CGPoint(x: L, y: T + y0))
        wire.addCurve(to: CGPoint(x: L, y: B + y0), control1: CGPoint(x: L - 3, y: T + y0 + 30), control2: CGPoint(x: L + 3, y: B + y0 - 30))
        wire.addPath(bot.path)
        wire.move(to: CGPoint(x: E, y: B + y0))
        wire.addCurve(to: CGPoint(x: E + 12, y: B + y0 + 14), control1: CGPoint(x: E + 8, y: B + y0), control2: CGPoint(x: E + 6, y: B + y0 + 12))
        geo.wire = wire

        var pts: [CGPoint] = []
        var x = W - step / 2
        while x > L + 8 { pts.append(CGPoint(x: x, y: top.yAt(x))); x -= step }
        x = L + step / 2
        while x < E - 6 { pts.append(CGPoint(x: x, y: bot.yAt(x))); x += step }

        var sockets = Path(), shines = Path()
        var bulbs: [Path] = [], halos: [Path] = [], centers: [CGPoint] = []
        let r: CGFloat = 15
        for (i, p) in pts.enumerated() {
            let rot = CGFloat((i * 37) % 17 - 8) * .pi / 180
            let t = CGAffineTransform(translationX: p.x, y: p.y).rotated(by: rot)
            sockets.addPath(Path(roundedRect: CGRect(x: -2.2, y: 0, width: 4.4, height: 4.4), cornerRadius: 1).applying(t))
            shines.addPath(Path(ellipseIn: CGRect(x: -1.3 - 1.1, y: 8.4 - 2, width: 2.2, height: 4)).applying(t))
            bulbs.append(Path(ellipseIn: CGRect(x: -4.2, y: 10.5 - 6.4, width: 8.4, height: 12.8)).applying(t))
            let c = CGPoint(x: p.x, y: p.y + 10)
            centers.append(c)
            halos.append(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)))
        }
        geo.sockets = sockets; geo.shines = shines
        geo.bulbs = bulbs; geo.halos = halos; geo.centers = centers
    }

    private func draw(_ g: GraphicsContext, _ size: CGSize, _ time: Double) {
        build(size)
        let E = size.width - 34, B = size.height - 36, y0: CGFloat = 4
        g.stroke(geo.wire, with: .color(ink.opacity(0.45)), lineWidth: 1.4)

        // ореоли
        let grads = C.map { c in
            Gradient(stops: [.init(color: c.opacity(0.9), location: 0), .init(color: c.opacity(0.35), location: 0.45), .init(color: c.opacity(0), location: 1)])
        }
        for i in geo.halos.indices {
            let d = -((Double(i) * 0.37).truncatingRemainder(dividingBy: 2.6))
            var a: Double
            switch v {
            case 0: a = reduce ? 0.95 : wave(time, 2.6, -d, 0.95, 0.35)
            case 1:
                a = reduce ? 0.4 : wave(time, pb == 1 ? 6 : 4.6, -d, 0.42, 0.15)
                if pb == 2 { a = min(a, 0.3) } else if pb == 1 { a = min(a, 0.2) } else if pb == 0 { a = 0 }
            default: a = 0
            }
            if a <= 0.01 { continue }
            var gg = g
            gg.opacity = a
            gg.fill(geo.halos[i], with: .radialGradient(grads[i % C.count], center: geo.centers[i], startRadius: 0, endRadius: 15))
        }
        // лампочки: цоколі й відблиски однакові в усіх, тож по одному малюванню на всі
        g.fill(geo.sockets, with: .color(ink.opacity(0.55)))
        for i in geo.bulbs.indices {
            let d = -((Double(i) * 0.37).truncatingRemainder(dividingBy: 2.6))
            var c = C[i % C.count]
            var a: Double = 1
            switch v {
            case 0: a = reduce ? 1 : wave(time, 2.6, -d, 1, 0.7)
            case 1: a = pb == 0 ? 0.55 : pb == 1 ? 0.55 : 0.72; if pb == 0 { c = Color(hex: 0x6e7686) }
            default: c = Color(hex: 0x8a91a0); a = 0.7
            }
            g.fill(geo.bulbs[i], with: .color(c.opacity(a)))
        }
        g.fill(geo.shines, with: .color(.white.opacity(0.55)))
        // розетка або павербанк
        let X = E + 12, Y = B + y0 + 8
        if v != 1 {
            var s = g
            s.translateBy(x: X, y: Y)
            s.fill(Path(roundedRect: CGRect(x: 0, y: 0, width: 18, height: 18), cornerRadius: 5), with: .color(Color(hex: 0x1b1e24)))
            s.stroke(Path(roundedRect: CGRect(x: 0, y: 0, width: 18, height: 18), cornerRadius: 5), with: .color(.white.opacity(0.75)), lineWidth: 1.3)
            s.fill(Path(roundedRect: CGRect(x: 2.5, y: 2.5, width: 13, height: 13), cornerRadius: 6.5), with: .color(Color(hex: 0x3a3f49)))
            for cx in [6.0, 12.0] {
                s.fill(Path(ellipseIn: CGRect(x: cx - 1.7, y: 9 - 1.7, width: 3.4, height: 3.4)), with: .color(Color(hex: 0x050608)))
            }
        } else {
            var s = g
            s.translateBy(x: X, y: Y - 1)
            s.fill(Path(roundedRect: CGRect(x: 0, y: 0, width: 19, height: 20), cornerRadius: 4), with: .color(Color(hex: 0x2a3242)))
            s.stroke(Path(roundedRect: CGRect(x: 0, y: 0, width: 19, height: 20), cornerRadius: 4), with: .color(.white.opacity(0.5)), lineWidth: 1)
            s.fill(SVGPath.path("M10.5 4 7 10.5h3l-1 5 3.8-6.8H9.6z"), with: .color(pb == 0 ? Color(hex: 0x5b6475) : Color(hex: 0xffd23f)))
            let blink = reduce ? false : Int(time / 0.7) % 2 == 0
            for i in 1...4 {
                var col = Color(hex: 0x45e08f), op = 1.0
                if i > pb { col = Color(hex: 0x5b6475); op = 0.6 }
                if pb == 2 && i <= 2 { col = Color(hex: 0xffd23f) }
                if pb == 1 && i == 1 { col = Color(hex: 0xff5a5a) }
                if i == pb && blink { op = 0.15 }
                var l = s
                l.opacity = op
                l.fill(Path(roundedRect: CGRect(x: 3.2 + CGFloat(i - 1) * 3.4, y: 16, width: 2.4, height: 2), cornerRadius: 0.6), with: .color(col))
            }
        }
    }
}
