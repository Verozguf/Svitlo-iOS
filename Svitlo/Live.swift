import Foundation
#if canImport(ActivityKit)
import ActivityKit
#endif

/// Live Activity: показує стан і відлік у Динамічному острові та на екрані блокування.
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

    static func sync(_ store: Store, force: Bool = false) {
        #if canImport(ActivityKit)
        guard #available(iOS 16.2, *) else { return }
        let acts = Activity<SvitloAttributes>.activities
        let want = store.setup && store.S.notif.live && ActivityAuthorizationInfo().areActivitiesEnabled
        if !want {
            last = ""
            for a in acts { Task { await a.end(nil, dismissalPolicy: .immediate) } }
            return
        }
        let p = store.cur, map = store.dayMap(p.q), now = Date()
        let v = Sched.valAt(map, now)
        let n = v == -1 ? nil : Sched.nextChange(map, now)
        let state = SvitloAttributes.ContentState(v: v, since: Sched.prevChange(map, now), until: n?.t,
                                                  nextV: n?.v ?? -1, nextText: Sched.nextText(n, now: now))
        let name = store.pname(p)
        let key = "\(p.q)|\(name)|\(v)|\(n?.t.timeIntervalSince1970 ?? 0)|\(state.nextText)"
        if key == last && !force && !acts.isEmpty { return }
        last = key
        let content = ActivityContent(state: state, staleDate: n?.t)
        if let a = acts.first(where: { $0.attributes.q == p.q && $0.attributes.name == name }) {
            Task { await a.update(content) }
            for o in acts where o.id != a.id { Task { await o.end(nil, dismissalPolicy: .immediate) } }
        } else {
            for o in acts { Task { await o.end(nil, dismissalPolicy: .immediate) } }
            _ = try? Activity.request(attributes: SvitloAttributes(name: name, q: p.q), content: content, pushType: nil)
        }
        #endif
    }
}
