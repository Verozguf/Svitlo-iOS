import SwiftUI
import UIKit

// Швидкі дії на іконці (довге натискання) і посилання «додати графік» svitlo://add?q=4.2&name=Батьки

@MainActor
enum AppLinks {
    /// дія чи посилання, що прийшли до того, як інтерфейс готовий
    static var pending: String? = nil

    /// Швидкі дії: до 4 графіків — одним дотиком показати потрібний
    private static var lastItems = ""
    static func updateShortcuts(_ store: Store) {
        // викликається з кожним збереженням — чіпаємо iOS, лише коли список справді змінився
        var sig = "-"
        if store.setup {
            sig = store.S.active ?? ""
            for p in store.S.profiles.prefix(4) { sig += "\n" + p.id + "|" + p.name + "|" + p.q }
        }
        if sig == lastItems { return }
        lastItems = sig
        guard store.setup else { UIApplication.shared.shortcutItems = []; return }
        UIApplication.shared.shortcutItems = store.S.profiles.prefix(4).map { p in
            UIApplicationShortcutItem(type: "p:" + p.id, localizedTitle: store.pname(p),
                                      localizedSubtitle: "Черга " + p.q,
                                      icon: UIApplicationShortcutIcon(systemImageName: p.id == store.S.active ? "lightbulb.fill" : "house"))
        }
    }

    static func handleShortcut(_ type: String, _ store: Store) {
        guard type.hasPrefix("p:") else { return }
        let id = String(type.dropFirst(2))
        guard store.S.profiles.contains(where: { $0.id == id }) else { return }
        store.selectProfile(id)
        store.dayRolled()
        store.selDay = 0   // швидка дія з іконки показує, що зараз, навіть якщо було відкрито «Завтра»
        store.show("today")
        store.scrollTopTick += 1
    }

    /// Дотик до сповіщення: «power…» — вкладка «Вдома», решта — графік і день, про які воно
    static func openNotif(id: String, profile: String?, day: String?, _ store: Store) {
        guard store.setup else { return }
        if id.hasPrefix("power") {
            store.show(store.power != nil ? "power" : "today")
            store.scrollTopTick += 1
            return
        }
        if id.hasPrefix("sign-") { store.show("notif"); return }
        if let profile, store.S.profiles.contains(where: { $0.id == profile }) { store.selectProfile(profile) }
        store.dayRolled()   // інакше перехід на «Завтра» скинуло б повернення в програму нового дня
        store.selDay = day == K.key(K.addDays(Date(), 1)) ? 1 : 0
        store.show("today")
        store.scrollTopTick += 1
    }

    /// Дотик до віджета: svitlo://open?q=3.1&name=Дім — той самий графік, якщо він є в «Моїх графіках»
    static func openQueue(_ q: String, _ name: String, _ store: Store) {
        guard store.setup else { return }
        let same = store.S.profiles.filter { $0.q == q }
        if let p = same.first(where: { $0.id == store.S.active }) ?? same.first(where: { $0.name == name }) ?? same.first {
            store.selectProfile(p.id)
        }
        store.selDay = 0
        store.show("today")
        store.scrollTopTick += 1
    }

    /// Посилання для рідних: відкриває програму й пропонує додати графік
    static func shareURL(_ p: Profile) -> URL? {
        var c = URLComponents(string: SITE + "/add")
        c?.queryItems = [URLQueryItem(name: "q", value: p.q), URLQueryItem(name: "name", value: p.name)]
        return c?.url
    }

    static func cleanName(_ s: String) -> String {
        s.components(separatedBy: .controlCharacters.union(.newlines)).joined(separator: " ").trimmingCharacters(in: .whitespaces)
    }

    /// svitlo://add?q=…&name=…  або  https://…/add?q=…&name=…
    static func handleURL(_ url: URL, _ store: Store) {
        let c = URLComponents(url: url, resolvingAgainstBaseURL: false)
        if url.scheme == "svitlo", url.host == "open" {
            let v = { (k: String) -> String in c?.queryItems?.first(where: { $0.name == k })?.value ?? "" }
            openQueue(v("q"), v("name"), store)
            return
        }
        let isAdd = url.host == "add" || url.path == "/add"
        guard isAdd, let q = c?.queryItems?.first(where: { $0.name == "q" })?.value, QS.contains(q) else { return }
        // посилання може прийти від будь-кого: прибираємо перенесення рядків та інші невидимі символи
        let raw = c?.queryItems?.first(where: { $0.name == "name" })?.value ?? ""
        let name = String(cleanName(raw).prefix(40))
        if let p = store.S.profiles.first(where: { $0.q == q && $0.name == name }), store.setup {
            store.selectProfile(p.id); store.show("today"); store.toast("Цей графік уже є: \(store.pname(p))")
            return
        }
        store.addShared(name: name, q: q)
    }
}

@MainActor
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, configurationForConnecting session: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        if let it = options.shortcutItem { AppLinks.pending = it.type }   // делегат викликається в головному потоці
        let c = UISceneConfiguration(name: nil, sessionRole: session.role)
        c.delegateClass = SceneDelegate.self
        return c
    }
}

final class SceneDelegate: NSObject, UIWindowSceneDelegate {
    func windowScene(_ windowScene: UIWindowScene, performActionFor shortcutItem: UIApplicationShortcutItem,
                     completionHandler: @escaping (Bool) -> Void) {
        let t = shortcutItem.type
        Task { @MainActor in AppLinks.handleShortcut(t, Store.shared) }
        completionHandler(true)
    }
}
