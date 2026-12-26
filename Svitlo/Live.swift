import Foundation
import UIKit
#if canImport(ActivityKit)
import ActivityKit
#endif

/// Live Activity: показує стан і відлік у Динамічному острові (де він є) та на екрані блокування.
/// Оновлюється, коли програма відкрита або коли iOS дає їй оновитися у фоні.
@MainActor
enum Live {
    private static var last: String = ""

    static var supported: Bool {
        #if canImport(ActivityKit)
        if #available(iOS 16.2, *) { return ActivityAuthorizationInfo().areActivitiesEnabled }
        #endif
        return false
    }

    /// Чи є в цього iPhone Динамічний острів — за моделлю: 14 Pro / Pro Max, усі 15, 16 (крім 16e), 17 (крім 17e).
    static var hasIsland: Bool {
        var id = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] ?? ""
        if id.isEmpty {
            var u = utsname(); uname(&u)
            id = withUnsafeBytes(of: &u.machine) { String(decoding: $0.prefix(while: { $0 != 0 }), as: UTF8.self) }
        }
        guard id.hasPrefix("iPhone") else { return false }
        let n = id.dropFirst(6).split(separator: ",").compactMap { Int($0) }
        guard n.count == 2 else { return false }
        switch n[0] {
        case 15: return n[1] >= 2          // 14 Pro, 14 Pro Max, 15, 15 Plus
        case 16: return true               // 15 Pro, 15 Pro Max
        case 17, 18: return n[1] <= 4      // 16 / 17 серії; 16e (17,5) і 17e — з «чубчиком»
        default: return n[0] > 18
        }
    }

    /// Повертає текст помилки, якщо відлік увімкнути не вдалося (для перемикача в налаштуваннях).
    @discardableResult
    static func sync(_ store: Store, force: Bool = false) -> String? {
        #if canImport(ActivityKit)
        guard #available(iOS 16.2, *) else {
            return store.S.notif.live ? "Потрібна iOS 16.2 або новіша" : nil
        }
        if store.locked { return nil }
        let acts = Activity<SvitloAttributes>.activities
        let allowed = ActivityAuthorizationInfo().areActivitiesEnabled
        let want = store.setup && store.S.notif.live && allowed
        if !want {
            last = ""
            for a in acts { Task { await a.end(nil, dismissalPolicy: .immediate) } }
            if store.S.notif.live && !allowed {
                return "Live Activities вимкнено. Увімкніть: Параметри iPhone → Світло → Live Activities"
            }
            return nil
        }
        let p = store.cur, tr = store.track(p.q), now = Date()
        let v = tr.v(now)
        let n = v == -1 ? nil : tr.next(now)
        var state = SvitloAttributes.ContentState(v: v, since: tr.prev(now), until: n?.t,
                                                  nextV: n?.v ?? -1,
                                                  nextText: v == -1 ? Sched.emptyText(store.S.data?.notAnnounced(now)) : Sched.nextText(n, now: now), winter: isWinter(now))
        // датчик удома — лише для першого графіка (дім)
        if p.id == store.S.profiles.first?.id, let pw = store.power, let on = pw.on, let since = pw.since {
            state.home = homeText(on: on, since: since, now: now)
            state.homeOn = on
        }
        let name = store.pname(p)
        // щойно запустили програму, датчик ще перевіряється: рядок про дім лишається, а не блимає
        if state.home == nil, p.id == store.S.profiles.first?.id, let pw = store.power, pw.till != nil, pw.silent != true,
           let old = acts.first(where: { $0.attributes.q == p.q && $0.attributes.name == name })?.content.state {
            state.home = old.home
            state.homeOn = old.homeOn
        }
        let key = "\(p.q)|\(name)|\(v)|\(n?.t.timeIntervalSince1970 ?? 0)|\(state.nextText)|\(state.winter == true)|\(state.home ?? "")"
        if key == last && !force && !acts.isEmpty { return nil }
        let content = ActivityContent(state: state, staleDate: n?.t)
        if let a = acts.first(where: { $0.attributes.q == p.q && $0.attributes.name == name }) {
            last = key
            Task { await a.update(content) }
            for o in acts where o.id != a.id { Task { await o.end(nil, dismissalPolicy: .immediate) } }
            return nil
        }
        for o in acts { Task { await o.end(nil, dismissalPolicy: .immediate) } }
        // запустити можна лише з відкритої програми
        guard UIApplication.shared.applicationState == .active else { return nil }
        do {
            _ = try Activity.request(attributes: SvitloAttributes(name: name, q: p.q), content: content, pushType: nil)
            last = key
            return nil
        } catch {
            last = ""
            return "Не вдалося запустити відлік: \(error.localizedDescription)"
        }
        #else
        return nil
        #endif
    }
}
