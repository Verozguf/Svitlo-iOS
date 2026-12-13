import SwiftUI
import BackgroundTasks

@main
struct SvitloApp: App {
    @StateObject private var model = AppModel()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(model)
        }
        .onChange(of: phase) { _, p in
            if p == .active { Task { await model.refresh() } }
            if p == .background { Background.schedule() }
        }
        .backgroundTask(.appRefresh(Background.id)) {
            await Background.run()
        }
    }
}

// Оновлення графіка у фоні: iOS сама вирішує коли, зазвичай раз на 15–60 хв
enum Background {
    static let id = "ua.svitlo.refresh"

    static func schedule() {
        let r = BGAppRefreshTaskRequest(identifier: id)
        r.earliestBeginDate = Date(timeIntervalSinceNow: 20 * 60)
        try? BGTaskScheduler.shared.submit(r)
    }

    static func run() async {
        schedule()
        let m = await AppModel()
        await m.refresh()
    }
}
