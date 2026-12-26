import SwiftUI
import UIKit

// Спільні елементи сторінки: смужка доби, перемикач-сегменти, вимикач, кнопки, тост, нижнє меню.

let EASE = Animation.timingCurve(0.2, 0.8, 0.2, 1, duration: 0.45)
func spring(_ d: Double = 0.45) -> Animation { .spring(response: d, dampingFraction: 0.68) }

/// Годинник для екранів: б'є рівно на початку хвилини (або секунди). Світло за графіком змінюється лише
/// на рівних хвилинах, тож усе перемикається вчасно й разом, а не щосекунди про всяк випадок.
/// on: false — завмирає (наприклад, коли блок за екраном).
struct Beat: TimelineSchedule {
    let step: TimeInterval
    let on: Bool
    init(_ step: TimeInterval, on: Bool = true) { self.step = step; self.on = on }

    struct Entries: Sequence, IteratorProtocol {
        var t: TimeInterval
        let step: TimeInterval
        let on: Bool
        var done = false
        mutating func next() -> Date? {
            if done { return nil }
            let d = Date(timeIntervalSince1970: t)
            t += step
            done = !on
            return d
        }
    }
    func entries(from start: Date, mode: TimelineScheduleMode) -> Entries {
        Entries(t: (start.timeIntervalSince1970 / step).rounded(.down) * step, step: step, on: on)
    }
}

extension Date {
    /// Час для екрана. TimelineView після повернення в програму може ще раз віддати старий момент — беремо справжній;
    /// якщо ж він на мить випередив годинник (будильник рівно на початку хвилини) — його
    var live: Date {
        let d = Date()
        return self > d && timeIntervalSince(d) < 1 ? self : d
    }
}

// MARK: - Смужка доби

enum BarSize { case hero, big, sm, normal
    var h: CGFloat { switch self { case .big: return 50; case .sm: return 20; default: return 34 } }
    var r: CGFloat { switch self { case .big: return 14; case .sm: return 6; default: return 10 } }
}

struct Bar: View {
    @EnvironmentObject var store: Store
    let m: DayM?
    var size: BarSize = .normal
    var showNow = false
    var ring: Color? = nil
    var drift: Bool? = nil      // верхній блок: смуга без графіка повільно рухається
    @State private var grown = true
    @State private var shimmer = false
    @State private var fill: CGFloat = 1     // графік щойно з'явився: жовте заповнює смугу зліва направо
    @State private var filling = false
    @Environment(\.accessibilityReduceMotion) private var reduce

    var body: some View {
        GeometryReader { g in
            let w = g.size.width
            ZStack(alignment: .topLeading) {
                if let m {
                    if filling { Stripes() }
                    Theme.y.scaleEffect(x: fill, y: 1, anchor: .leading)
                    ForEach(Array(m.was.enumerated()), id: \.offset) { _, o in
                        RoundedRectangle(cornerRadius: 4)
                            .strokeBorder(Theme.red, style: StrokeStyle(lineWidth: 2, dash: [4, 3]))
                            .frame(width: max(1, CGFloat(o[1] - o[0]) / 1440 * w), height: size.h)
                            .offset(x: CGFloat(o[0]) / 1440 * w)
                    }
                    ForEach(Array(m.off.enumerated()), id: \.offset) { _, o in
                        Theme.b
                            .frame(width: max(1, CGFloat(o[1] - o[0]) / 1440 * w), height: size.h)
                            .scaleEffect(x: grown ? 1 : 0.001, y: 1, anchor: .leading)
                            .offset(x: CGFloat(o[0]) / 1440 * w)
                            .animation(reduce ? nil : EASE, value: o)   // інший день чи графік: відключення переїжджає на нове місце
                            .transition(.opacity)
                    }
                    if size != .sm {
                        ForEach(1..<8, id: \.self) { i in
                            Color.black.opacity(0.22).frame(width: 1, height: size.h)
                                .offset(x: w * CGFloat(i) / 8 - 1)
                        }
                    }
                } else {
                    if let drift { DriftStripes(on: drift).frame(width: w + 16, height: size.h).offset(x: -16) } else { Stripes() }
                    if store.S.data == nil && store.loadErr == nil {
                        LinearGradient(colors: [.gray.opacity(0.12), .gray.opacity(0.25), .gray.opacity(0.12)], startPoint: .leading, endPoint: .trailing)
                            .offset(x: shimmer ? w : -w)
                            .onAppear { withAnimation(.linear(duration: 1.2).repeatForever(autoreverses: false)) { shimmer = true } }
                    }
                }
            }
            .frame(width: w, height: size.h, alignment: .topLeading)
            .clipShape(RoundedRectangle(cornerRadius: size.r, style: .continuous))
            .overlay {
                if let ring { RoundedRectangle(cornerRadius: size.r, style: .continuous).stroke(ring, lineWidth: 2) }
            }
            .overlay(alignment: .topLeading) {
                if showNow, m != nil {
                    TimelineView(Beat(60)) { ctx in
                        RoundedRectangle(cornerRadius: 2)
                            .fill(Color(hex: 0x111111))
                            .frame(width: 4, height: size.h + 4)
                            .overlay(RoundedRectangle(cornerRadius: 2).stroke(Color.white, lineWidth: 2))
                            .offset(x: CGFloat(K.minute(ctx.date.live)) / 1440 * w - 2, y: -2)
                            .animation(.easeInOut(duration: 0.6), value: K.minute(ctx.date.live))
                    }
                }
            }
        }
        .frame(height: size.h)
        .onChange(of: m == nil) { none in
            if none || reduce { return }
            if store.justArrived { arrive() } else { grow() }
        }
        .onAppear { grow() }
        .accessibilityElement()
        .accessibilityLabel(label)
    }

    private var label: String {
        guard let m else { return store.S.data == nil ? "Графік завантажується" : "Графік ще не опубліковано" }
        return m.off.isEmpty ? "Відключень немає" : "Без світла " + m.off.map { fm($0[0]) + "–" + fm($0[1]) }.joined(separator: ", ")
    }

    /// спершу жовте, потім виростають відключення
    private func arrive() {
        filling = true
        fill = 0.001
        grown = false
        DispatchQueue.main.async {
            withAnimation(.timingCurve(0.4, 0.1, 0.3, 1, duration: 0.9)) { fill = 1 }
            withAnimation(.timingCurve(0.2, 0.8, 0.2, 1, duration: 0.6).delay(0.65)) { grown = true }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { filling = false }
    }

    private func grow() {
        grown = false
        withAnimation(.timingCurve(0.2, 0.8, 0.2, 1, duration: 0.7)) { grown = true }
    }
}

struct Ticks: View {
    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(stride(from: 0, through: 24, by: 3)), id: \.self) { h in
                Text(pad(h))
                if h < 24 { Spacer(minLength: 0) }
            }
        }
        .font(AppFont.manrope(13, .medium).monospacedDigit())
        .opacity(0.7)
        .padding(.top, 5)
        .accessibilityHidden(true)
    }
}

struct Stripes: View {
    var body: some View {
        Canvas { ctx, size in
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color.gray.opacity(0.08)))
            var x: CGFloat = -size.height
            while x < size.width + size.height {
                var p = Path()
                p.move(to: CGPoint(x: x, y: size.height))
                p.addLine(to: CGPoint(x: x + size.height, y: 0))
                p.addLine(to: CGPoint(x: x + size.height + 8, y: 0))
                p.addLine(to: CGPoint(x: x + 8, y: size.height))
                p.closeSubpath()
                ctx.fill(p, with: .color(Color.gray.opacity(0.2)))
                x += 16
            }
        }
    }
}

/// смуги, що повільно їдуть праворуч: крок візерунка — 16
struct DriftStripes: View {
    let on: Bool
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var calm = isCalm()
    @State private var go = false
    var body: some View {
        Stripes()
            .offset(x: go ? 16 : 0)
            .modifier(Loop(on: on && !reduce && !calm, anim: .linear(duration: 2.4).repeatForever(autoreverses: false), go: $go))
            .modifier(CalmWatch(calm: $calm))
    }
}

// MARK: - Сегменти з «повзунком», що переїжджає пружиною

struct Seg<T: Hashable>: View {
    let items: [(T, String)]
    @Binding var sel: T
    var dot: T? = nil      // крапка «нове» на цьому пункті
    var onChange: ((T) -> Void)? = nil
    @Namespace private var ns

    var body: some View {
        HStack(spacing: 4) {
            ForEach(items.indices, id: \.self) { idx in
                let it = items[idx]
                Button {
                    guard sel != it.0 else { return }
                    withAnimation(.spring(response: 0.45, dampingFraction: 0.65)) { sel = it.0 }
                    onChange?(it.0)
                } label: {
                    Text(it.1)
                        .font(AppFont.manrope(16, .bold))
                        .foregroundColor(Theme.ink)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .overlay(alignment: .topTrailing) {
                            if dot == it.0 { Circle().fill(Theme.y).frame(width: 9, height: 9).padding(7) }
                        }
                        .background {
                            if sel == it.0 {
                                RoundedRectangle(cornerRadius: 11, style: .continuous)
                                    .fill(Theme.card2)
                                    .shadow(color: .black.opacity(0.16), radius: 3, y: 1)
                                    .matchedGeometryEffect(id: "th", in: ns)
                            }
                        }
                }
                .buttonStyle(Press())
                .accessibilityLabel(dot == it.0 ? it.1 + ", новий графік" : it.1)
                .accessibilityAddTraits(sel == it.0 ? .isSelected : [])
            }
        }
        .padding(4)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

/// натискання: кнопка трохи зменшується (button:active{transform:scale(.96)})
struct Press: ButtonStyle {
    var scale: CGFloat = 0.96
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1)
            .animation(.timingCurve(0.2, 0.8, 0.2, 1, duration: 0.18), value: configuration.isPressed)
            .onChange(of: configuration.isPressed) { down in if down { Haptic.tap() } }
    }
}

/// Легка вібрація, як у системних програмах
enum Haptic {
    static func tap() { UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.7) }
    static func select() { UISelectionFeedbackGenerator().selectionChanged() }
    static func edge() { UIImpactFeedbackGenerator(style: .rigid).impactOccurred(intensity: 0.5) }
    static func done() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    static func on() { UIImpactFeedbackGenerator(style: .medium).impactOccurred() }
    static func off() { UIImpactFeedbackGenerator(style: .soft).impactOccurred() }
}

/// Свайп убік перемикає графіки («Дім» ↔ «Батьки»). Не заважає прокрутці сторінки:
/// спрацьовує лише на чітко горизонтальний рух.
struct ProfileSwipe: ViewModifier {
    @EnvironmentObject var store: Store
    func body(content: Content) -> some View {
        content
            .contentShape(Rectangle())
            .simultaneousGesture(
                DragGesture(minimumDistance: 24)
                    .onEnded { g in
                        let dx = g.translation.width, dy = g.translation.height
                        guard abs(dx) > 70, abs(dx) > abs(dy) * 1.8, store.S.profiles.count > 1 else { return }
                        if store.stepProfile(dx < 0 ? 1 : -1) { Haptic.select() } else { Haptic.edge() }
                    }
            )
    }
}

enum BigKind { case plain, primary, blue, danger }

/// .big кнопка сайту: на всю ширину, 58 pt, радіус 18
struct BigButton<Label: View>: View {
    var kind: BigKind = .plain
    var height: CGFloat = 58
    let action: () -> Void
    @ViewBuilder let label: () -> Label

    var body: some View {
        Button(action: action) {
            label()
                .font(AppFont.manrope(17, .bold))
                .foregroundColor(fg)
                .frame(maxWidth: .infinity, minHeight: height)
                .background(bg, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(Press())
    }
    private var fg: Color { kind == .primary ? Theme.bg : kind == .blue ? .white : kind == .danger ? Theme.danger : Theme.ink }
    private var bg: Color { kind == .primary ? Theme.ink : kind == .blue ? Theme.b : Theme.card }
}

// MARK: - Вимикач (.sw)

struct Toggle2: View {
    @Binding var on: Bool
    var disabled = false
    var body: some View {
        ZStack(alignment: on ? .trailing : .leading) {
            Capsule().fill(on ? Color(hex: 0x2fb84f) : Color.ld(0xd5d9e0, 0x3a404c))
            Circle().fill(.white).frame(width: 26, height: 26).shadow(color: .black.opacity(0.3), radius: 1.5, y: 1).padding(3)
        }
        .frame(width: 52, height: 32)
        .opacity(disabled ? 0.4 : 1)
        .animation(.easeInOut(duration: 0.2), value: on)
    }
}

struct SwRow: View {
    let title: String
    var sub: String? = nil
    @Binding var on: Bool
    var top = true
    var disabled = false
    var changed: (() -> Void)? = nil

    var body: some View {
        Button {
            guard !disabled else { return }
            on.toggle(); changed?()
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(title).font(AppFont.manrope(16, .medium))
                    if let sub { Text(sub).font(AppFont.manrope(13, .medium)).foregroundColor(Theme.mute) }
                }
                .padding(.vertical, 8)   // пояснення на два рядки не торкається лінії між рядками
                .frame(maxWidth: .infinity, alignment: .leading)
                Toggle2(on: $on, disabled: disabled)
            }
            .frame(minHeight: 56)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(on ? "увімкнено" : "вимкнено")   // вимикач намальований, сам VoiceOver його стану не знає
        .overlay(alignment: .top) { if top { Theme.line.frame(height: 1) } }
    }
}

struct Dot: View {
    let v: Int
    var size: CGFloat = 12
    var body: some View {
        Circle().fill(v == 1 ? Theme.b : v == -1 ? Theme.mute : Theme.y)
            .frame(width: size, height: size)
            .overlay(Circle().stroke(Color.black.opacity(0.12), lineWidth: 2))
    }
}

struct Card<C: View>: View {
    var pad: CGFloat = 16
    @ViewBuilder let content: () -> C
    var body: some View {
        VStack(alignment: .leading, spacing: 0, content: content)
            .padding(.horizontal, pad).padding(.vertical, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

struct H2: View {
    let t: String
    var body: some View { Text(t).font(AppFont.unbounded(26)).padding(.bottom, 6) }
}
struct H3: View {
    let t: String
    var body: some View { Text(t).font(AppFont.unbounded(18)).padding(.top, 26).padding(.bottom, 10) }
}
/// Розділ, який розгортають дотиком: довгі інструкції не заважають гортати налаштування
struct Fold<C: View>: View {
    let t: String
    @ViewBuilder let content: () -> C
    @State private var open = false
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { Haptic.tap(); withAnimation(EASE) { open.toggle() } } label: {
                HStack(spacing: 8) {
                    Text(t).font(AppFont.unbounded(18)).multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.down").font(.system(size: 15, weight: .bold)).rotationEffect(.degrees(open ? 180 : 0))
                }
                .foregroundColor(Theme.ink)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(open ? "Згорнути" : "Розгорнути")
            if open { content().padding(.top, 6).transition(.opacity) }
        }
        .padding(.top, 16)
    }
}
struct Mute: View {
    let t: String
    var size: CGFloat = 14
    var body: some View { Text(t).font(AppFont.manrope(size, .medium)).foregroundColor(Theme.mute) }
}

/// поява знизу з затримкою (анімація rise)
struct Rise: ViewModifier {
    let i: Int
    var step = 0.04
    let tick: Int
    @State private var on = true
    func body(content: Content) -> some View {
        content
            .opacity(on ? 1 : 0)
            .offset(y: on ? 0 : 12)
            .onChange(of: tick) { _ in run() }
            .onAppear { run() }
    }
    private func run() {
        on = false
        withAnimation(EASE.delay(Double(i) * step)) { on = true }
    }
}
extension View {
    func rise(_ i: Int, tick: Int, step: Double = 0.04) -> some View { modifier(Rise(i: i, step: step, tick: tick)) }
}

// MARK: - Тост

struct ToastView: View {
    @EnvironmentObject var store: Store
    var body: some View {
        if let msg = store.toastMsg {
            HStack(spacing: 10) {
                Text(msg).font(AppFont.manrope(16, .bold)).fixedSize(horizontal: false, vertical: true)
                if let u = store.toastUndo {
                    Button {
                        u(); store.toastUndo = nil
                        withAnimation { store.toastMsg = nil }
                    } label: {
                        Text("Повернути").font(AppFont.manrope(16, .bold)).underline().padding(.horizontal, 8).frame(minHeight: 36)
                    }
                    .buttonStyle(.plain)
                }
            }
            .foregroundColor(Theme.bg)
            .padding(.leading, 16).padding(.trailing, 8).padding(.vertical, 8)
            .frame(minHeight: 44)
            .background(Theme.ink, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .shadow(color: .black.opacity(0.25), radius: 12, y: 8)
            .padding(.horizontal, 16)
            .transition(.asymmetric(insertion: .offset(y: 24).combined(with: .scale(scale: 0.96)).combined(with: .opacity),
                                    removal: .opacity))
            .id(store.toastID)
        }
    }
}

// MARK: - Нижнє меню

struct NavBar: View {
    @EnvironmentObject var store: Store
    @Namespace private var ns
    var safeBottom: CGFloat = 0
    let scrollTop: () -> Void
    // «Вдома» — лише коли підключено розетку (з кодом доступу)
    private var items: [(String, String, String)] {
        var a: [(String, String, String)] = [("today", Icons.bulb, "Графік"), ("profs", Icons.home, "Мої графіки")]
        if store.power != nil { a.append(("power", Icons.plug, "Вдома")) }
        a.append(("notif", Icons.gear, "Налаштування"))
        return a
    }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(items.indices, id: \.self) { idx in
                let it = items[idx]
                let on = store.view == it.0
                Button {
                    store.show(it.0)
                    scrollTop()
                } label: {
                    VStack(spacing: 2) {
                        SVGIcon(d: it.1).frame(width: 24, height: 24)
                        Text(it.2).font(AppFont.manrope(12, .bold)).lineLimit(1).minimumScaleFactor(0.8)
                    }
                    .foregroundColor(on ? Theme.ink : Theme.mute)
                    .frame(maxWidth: .infinity, minHeight: 58)
                    .background(alignment: .top) {
                        if on {
                            RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.card)
                                .frame(height: 48).padding(.top, 5)
                                .matchedGeometryEffect(id: "nav", in: ns)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(Press())
                .accessibilityAddTraits(on ? .isSelected : [])
                .accessibilityIdentifier("tab-" + it.0)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 2)
        // фон тягнеться під смужку «додому» сам — без ручного відступу, який на деяких iPhone подвоювався
        .background {
            ZStack { Theme.bg.opacity(0.86); Rectangle().fill(.ultraThinMaterial) }
                .overlay(alignment: .top) { Theme.line.frame(height: 1) }
                .ignoresSafeArea(edges: .bottom)
        }
    }
}

// Сніжна шапка над смугою й плитками взимку (як .winter ::before на сайті)
struct SnowCap: ViewModifier {
    var inset: CGFloat = 6
    static let d = "M0 10C0 7 1 5 3 4 7 1 11 1 15 5 20 0 28 0 33 5 37 0 44 0 49 4 55-2 64-1 69 5 74 0 81 0 85 5 90-1 99-1 104 4 108 1 114 1 117 4 119 5 120 7 120 10 120 14 116 15 112 13 107 11 103 12 99 14 94 16 89 14 85 12 80 11 76 13 72 14 66 16 60 15 56 13 51 11 47 12 43 14 38 16 32 15 28 13 23 11 19 12 15 13 10 15 1 15 0 10Z"
    func body(content: Content) -> some View {
        content.overlay(alignment: .top) {
            if isWinter() {
                GeometryReader { g in
                    let w = max(0, g.size.width - inset * 2)
                    SVGPath.path(SnowCap.d)
                        .applying(CGAffineTransform(scaleX: w / 120, y: 15 / 16))
                        .fill(Color.white)
                        // тонкий обідок: у світлій темі сніг інакше зливається з тлом, і смуга здається обрізаною
                        .shadow(color: Color(hex: 0x32558c).opacity(0.6), radius: 0.7)
                        .shadow(color: .black.opacity(0.18), radius: 0.5, y: 1)
                        .frame(width: w, height: 15)
                        .offset(x: inset, y: -7)
                }
                .frame(height: 15)
                .allowsHitTesting(false)
            }
        }
    }
}
extension View {
    func snowCap(_ inset: CGFloat = 6) -> some View { modifier(SnowCap(inset: inset)) }
}
