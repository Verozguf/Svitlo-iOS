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

    /// Чи є в цього iPhone Динамічний острів. Відступ зверху в iPhone з островом 59–62 pt,
    /// з «чубчиком» — 44–50 pt (зокрема 16e), без нього — 20 pt.
    static var hasIsland: Bool {
        guard UIDevice.current.userInterfaceIdiom == .phone else { return false }
        let w = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows).first { $0.isKeyWindow } ?? UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }.first?.windows.first
        return (w?.safeAreaInsets.top ?? 0) >= 51
    }

    /// Повертає текст помилки, якщо відлік увімкнути не вдалося (для перемикача в налаштуваннях).
    @discardableResult
    static func sync(_ store: Store, force: Bool = false) -> String? {
        #if canImport(ActivityKit)
        guard #available(iOS 16.2, *) else {
            return store.S.notif.live ? "Потрібна iOS 16.2 або новіша" : nil
        }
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
        let p = store.cur, map = store.dayMap(p.q), now = Date()
        let v = Sched.valAt(map, now)
        let n = v == -1 ? nil : Sched.nextChange(map, now)
        let state = SvitloAttributes.ContentState(v: v, since: Sched.prevChange(map, now), until: n?.t,
                                                  nextV: n?.v ?? -1, nextText: Sched.nextText(n, now: now))
        let name = store.pname(p)
        let key = "\(p.q)|\(name)|\(v)|\(n?.t.timeIntervalSince1970 ?? 0)|\(state.nextText)"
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
