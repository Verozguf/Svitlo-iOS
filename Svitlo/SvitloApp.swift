import SwiftUI

@main
struct SvitloApp: App {
    @StateObject private var store = Store.shared

    init() {
        AppFont.register()
        Notifier.register()
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if UserDefaults.standard.bool(forKey: "shotWidgets") { WidgetsPreview() } else { Root() }
            }
                .environmentObject(store)
                .preferredColorScheme(store.colorScheme)
                .tint(Theme.b)
        }
    }
}

struct Root: View {
    @EnvironmentObject var store: Store
    @Environment(\.scenePhase) private var phase

    var body: some View {
        GeometryReader { g in
            let safeTop = g.safeAreaInsets.top, safeBottom = g.safeAreaInsets.bottom
            ZStack(alignment: .bottom) {
                ScrollViewReader { sr in
                    ScrollView {
                        VStack(spacing: 0) {
                            Hero(safeTop: safeTop, width: g.size.width).id("top")
                            Group {
                                switch store.view {
                                case "profs": ProfilesView()
                                case "notif": NotifView()
                                case "log": LogView()
                                default: TodayView()
                                }
                            }
                            .padding(.horizontal, 16)
                            .padding(.top, 22)
                            .padding(.bottom, 100 + safeBottom)
                            .id(store.view)
                            .transition(.opacity)
                            .background(Color.clear.frame(height: 1).id("content"), alignment: .top)
                        }
                    }
                    .refreshable { await store.load() }
                    .onChange(of: store.scrollTopTick) { _ in withAnimation { sr.scrollTo("top", anchor: .top) } }
                    .onAppear {
                        // для знімків екрана в CI: -shotScroll 1 прокручує до вмісту вкладки
                        if UserDefaults.standard.integer(forKey: "shotScroll") == 1 {
                            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { sr.scrollTo("content", anchor: .top) }
                        }
                    }
                }
                .ignoresSafeArea(edges: [.top, .bottom])

                VStack(spacing: 10) {
                    ToastView()
                    NavBar(safeBottom: safeBottom, scrollTop: {})
                }
                .ignoresSafeArea(edges: .bottom)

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
                if phase == .active && Date().timeIntervalSince1970 * 1000 - store.S.fetchedAt > 120_000 { await store.load() }
                Live.sync(store)
            }
        }
        .onChange(of: phase) { p in
            if p == .active && Date().timeIntervalSince1970 * 1000 - store.S.fetchedAt > 60_000 { Task { await store.load() } }
            if p == .background { Notifier.scheduleBG(); Live.sync(store) }
        }
    }
}
