import SwiftUI
import UserNotifications
import Network

@main
struct SvitloApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var store = Store.shared

    init() {
        AppFont.register()
        UNUserNotificationCenter.current().delegate = NotifDelegate.shared
        Notifier.register()
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if UserDefaults.standard.integer(forKey: "shotWidgets") > 0 { WidgetsPreview() } else { Root() }
            }
                .environmentObject(store)
                .onOpenURL { AppLinks.handleURL($0, store) }
                .onAppear {
                    AppLinks.updateShortcuts(store)
                    if let t = AppLinks.pending { AppLinks.pending = nil; AppLinks.handleShortcut(t, store) }
                }
                .preferredColorScheme(store.colorScheme)
                // великий шрифт підтримуємо, але без найбільших розмірів, які ламають верхній блок
                .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                .tint(Theme.b)
        }
    }
}

struct Root: View {
    @EnvironmentObject var store: Store
    @Environment(\.scenePhase) private var phase
    @State private var pull: CGFloat = 0
    @State private var refreshing = false
    @State private var armed = true
    @State private var hinted = false
    private let PULL: CGFloat = 80
    @Environment(\.accessibilityReduceMotion) private var reduce

    private func onPull(_ y: CGFloat) {
        if abs(pull - y) > 0.5 { pull = y }
        if y < 4 { armed = true }
        // поріг пройдено — легенька вібрація; оновлення почнеться, коли палець відпустять
        if armed && !refreshing && y > PULL && !hinted { hinted = true; UIImpactFeedbackGenerator(style: .medium).impactOccurred() }
        if y < PULL { hinted = false }
    }

    private func onRelease(_ y: CGFloat) {
        guard armed, !refreshing, y > PULL else { return }
        armed = false
        hinted = false
        withAnimation(.spring(response: 0.4, dampingFraction: 0.75)) { refreshing = true }
        Task {
            let t0 = Date()
            await store.load(force: true)
            await store.loadHist(force: true)
            // щоб значок не блимнув, крутиться щонайменше 0,8 с
            let left = 0.8 - Date().timeIntervalSince(t0)
            if left > 0 { try? await Task.sleep(nanoseconds: UInt64(left * 1e9)) }
            if store.loadErr == nil { Haptic.done() } else {
                Haptic.edge()
                store.toast("Не вдалося оновити — перевірте інтернет")
            }
            withAnimation(.spring(response: 0.45, dampingFraction: 0.85)) { refreshing = false }
        }
    }

    /// нова вкладка в'їжджає з того боку, де її кнопка; стара швидко гасне
    private var tabSwitch: AnyTransition {
        let out = AnyTransition.opacity.animation(.easeOut(duration: 0.12))
        guard !reduce else { return .opacity.animation(.easeOut(duration: 0.2)) }
        return .asymmetric(insertion: .offset(x: store.tabDir).combined(with: .opacity).animation(EASE), removal: out)
    }

    /// для перевірки в симуляторі (-shotPull 1): запустити оновлення без пальця
    private func debugPull() {
        guard UserDefaults.standard.integer(forKey: "shotPull") == 1 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { armed = true; onRelease(PULL + 10) }
    }

    var body: some View {
        GeometryReader { g in
            let safeTop = g.safeAreaInsets.top, safeBottom = g.safeAreaInsets.bottom
            ZStack(alignment: .bottom) {
                ScrollViewReader { sr in
                    ScrollView {
                        VStack(spacing: 0) {
                            Hero(safeTop: safeTop, width: g.size.width).id("top")
                                .dynamicTypeSize(...DynamicTypeSize.xxLarge)   // великі цифри й так великі
                            // стара й нова вкладки під час переходу — одна над одною, а не одна під одною
                            ZStack(alignment: .top) {
                                Group {
                                    switch store.view {
                                    case "profs": ProfilesView()
                                    case "notif": NotifView()
                                    case "power":
                                        if store.power != nil { PowerView() } else { TodayView() }
                                    default: TodayView()
                                    }
                                }
                                .padding(.horizontal, 16)
                                .padding(.top, 22)
                                .padding(.bottom, 100 + safeBottom)
                                .id(store.view)
                                .transition(tabSwitch)
                            }
                            .background(Color.clear.frame(height: 1).id("content"), alignment: .top)
                            .background(Color.clear.frame(height: 1).id("end"), alignment: .bottom)
                        }
                        // скільки сторінку потягнули вниз понад верх; сама сторінка при цьому стоїть на місці
                        .background(alignment: .top) {
                            PullObserver(onPull: { y in onPull(y) }, onRelease: { y in onRelease(y) }, onSwipe: { d in
                                guard store.view == "today", store.S.profiles.count > 1 else { return }
                                if store.stepProfile(d) { Haptic.select() } else { Haptic.edge() }
                            }, onHeroHidden: { h in store.heroHidden = h }).frame(height: 1)
                        }
                        .offset(y: -max(0, pull))
                    }
                    .onChange(of: store.scrollTopTick) { _ in withAnimation { sr.scrollTo("top", anchor: .top) } }
                    .onAppear {
                        // для знімків екрана в CI: -shotScroll 1 прокручує до вмісту вкладки
                        let ss = UserDefaults.standard.integer(forKey: "shotScroll")
                        if ss == 1 || ss == 9 {  // 9 — до самого низу
                            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { sr.scrollTo(ss == 9 ? "end" : "content", anchor: ss == 9 ? .bottom : .top) }
                        }
                    }
                }
                .ignoresSafeArea(edges: [.top, .bottom])

                // смуга під годинником і значками: при прокрутці текст не налазить на статус-бар
                StatusShade(height: safeTop)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .ignoresSafeArea(edges: .top)
                    .allowsHitTesting(false)
                    .zIndex(4)

                // значок оновлення виїжджає згори, крутиться, поки йде оновлення, і заїжджає назад
                PullSpinner(pull: pull, spinning: refreshing)
                    .offset(y: refreshing ? safeTop + 8 : -48 + min(1, pull / PULL) * (safeTop + 56))
                    .opacity(refreshing ? 1 : min(1, pull / 30))
                    .frame(maxHeight: .infinity, alignment: .top)
                    .ignoresSafeArea(edges: .top)
                    .allowsHitTesting(false)
                    .zIndex(5)

                VStack(spacing: 10) {
                    ToastView()
                    NavBar(scrollTop: {})
                        .dynamicTypeSize(...DynamicTypeSize.xLarge)
                }

                if store.ob != nil {
                    Onboarding(safeTop: safeTop, safeBottom: safeBottom)
                        .ignoresSafeArea()
                        .transition(.offset(y: 40).combined(with: .opacity))
                        .zIndex(10)
                }
            }
            .background(Theme.bg.ignoresSafeArea())
            .foregroundColor(Theme.ink)
            .animation(.spring(response: 0.55, dampingFraction: 0.75), value: store.ob)
        }
        .onAppear { debugPull() }
        .task {
            await store.load()
            await store.loadHist()
            Notifier.scheduleBG()
            let s = await Notifier.shared.refreshStatus()
            store.notifStatus = s == .denied ? 2 : (s == .authorized || s == .provisional || s == .ephemeral) ? 1 : 0
        }
        // як на сайті: графік оновлюється, якщо він старший за 2 хв
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 15_000_000_000)
                // стан питаємо в UIApplication: phase у цьому довгому циклі може лишитися таким, як був під час запуску
                guard UIApplication.shared.applicationState == .active else { continue }
                if store.dayRolled() { await store.loadHist(force: true) }
                if store.sinceLoad > 120_000 { await store.load() }
                else if store.power != nil, abs(Date().timeIntervalSince1970 * 1000 - store.powerAt) >= 60_000 {
                    _ = await store.loadPower(background: false)   // датчик удома — щохвилини, як на сайті
                }
                Live.sync(store)
            }
        }
        .modifier(ClockWatch())
        .modifier(NetWatch())
        .onChange(of: phase) { p in
            // програма може жити в пам'яті кілька днів: історію («Вчора», «Вдома») теж треба освіжати
            if p == .active { store.shareWidgets() }
            if p == .active { let rolled = store.dayRolled(); Task { await store.loadHist(force: rolled) } }
            if p == .active && store.sinceLoad > 60_000 { Task { await store.load() } }
            if p == .background { Notifier.scheduleBG(); Live.sync(store); Store.flushSave() }
        }
    }
}

/// Інтернет повернувся після невдалого оновлення: пробуємо одразу, а не чекаємо 2 хвилини
struct NetWatch: ViewModifier {
    @EnvironmentObject var store: Store
    func body(content: Content) -> some View {
        content.task {
            let mon = NWPathMonitor()
            let online = AsyncStream<Bool> { c in
                mon.pathUpdateHandler = { p in c.yield(p.status == .satisfied) }
                c.onTermination = { _ in mon.cancel() }
                mon.start(queue: .global(qos: .utility))
            }
            for await ok in online {
                guard ok, store.loadErr != nil, UIApplication.shared.applicationState == .active else { continue }
                await store.load(force: true)
            }
        }
    }
}

/// Годинник телефона перевели: екрани перерахувати, а сповіщення передати iOS заново
/// (вони відлічують час від моменту передачі)
struct ClockWatch: ViewModifier {
    @EnvironmentObject var store: Store
    func body(content: Content) -> some View {
        content.onReceive(NotificationCenter.default.publisher(for: .NSSystemClockDidChange).receive(on: DispatchQueue.main)) { _ in
            store.clock += 1
            Notifier.shared.resend(store)
            Live.sync(store)
        }
    }
}

/// Кружечок зі стрілкою оновлення: під час потягування повертається разом з пальцем, під час оновлення крутиться
struct PullSpinner: View {
    let pull: CGFloat
    let spinning: Bool
    @State private var spin = false

    var body: some View {
        SVGIcon(d: Icons.refresh)
            .frame(width: 22, height: 22)
            .foregroundColor(Theme.ink)
            .rotationEffect(.degrees(spinning ? (spin ? 360 : 0) : Double(pull) * 3))
            .animation(spinning ? .linear(duration: 0.8).repeatForever(autoreverses: false) : .default, value: spin)
            .frame(width: 42, height: 42)
            .background(Circle().fill(Theme.card))
            .overlay(Circle().stroke(Theme.line, lineWidth: 1))
            .shadow(color: .black.opacity(0.18), radius: 8, y: 4)
            .onChange(of: spinning) { v in spin = v }
            .accessibilityLabel(spinning ? "Оновлення графіка" : "")
    }
}

/// Тло під статус-баром кольору верхнього блоку (світло є / немає), щоб прокручений вміст не налазив на годинник.
struct StatusShade: View {
    @EnvironmentObject var store: Store
    let height: CGFloat
    var body: some View {
        TimelineView(Beat(60)) { ctx in
            let v = store.track(store.cur.q).v(ctx.date.live)
            Theme.heroBG(v)
                .frame(height: height)
                .animation(.easeInOut(duration: 0.5), value: v)
        }
        .accessibilityHidden(true)
    }
}
