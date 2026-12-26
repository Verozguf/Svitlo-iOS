import Foundation
import UserNotifications
import BackgroundTasks

// Сповіщення на iPhone. Сайт шле Web Push із сервера; тут — локальні сповіщення:
// попередження перед відключенням плануються заздалегідь за графіком,
// а «графік змінено» і «графік на завтра» програма перевіряє у фоні (iOS сама вирішує, як часто).
@MainActor
final class Notifier {
    static let shared = Notifier()
    static let bgID = "ua.svitlo.app.refresh"

    private let c = UNUserNotificationCenter.current()
    private var chain: Task<Void, Never>? = nil
    private var given: [String: String] = [:]   // що вже передано iOS: те саме вдруге не передаємо…
    private var givenAt = Date.distantPast      // …але раз на годину — все заново, про всяк випадок
    var status: UNAuthorizationStatus = .notDetermined

    func refreshStatus() async -> UNAuthorizationStatus {
        let s = await c.notificationSettings().authorizationStatus
        status = s
        return s
    }

    func enable(_ store: Store) async {
        do {
            let ok = try await c.requestAuthorization(options: [.alert, .sound, .badge])
            _ = await refreshStatus()
            if !ok {
                store.toast("Дозвіл на сповіщення не надано. Його можна ввімкнути в Параметрах iPhone → Сповіщення → Світло.")
                return
            }
            store.S.notif.on = true
            store.save()
            reschedule(store)
            Notifier.scheduleBG()
            store.toast("Сповіщення увімкнено")
        } catch {
            store.toast("Не вдалося ввімкнути сповіщення. Спробуйте ще раз.")
        }
    }

    func disable(_ store: Store) {
        store.S.notif.on = false
        store.save()
        reschedule(store)   // прибирає всі сповіщення про світло, навіть щойно додані; нагадування про підпис лишаються
        store.toast("Сповіщення вимкнено")
    }

    func test(_ store: Store) {
        let n = UNMutableNotificationContent()
        n.title = "Сповіщення працюють"
        n.body = "Ви отримаєте повідомлення перед відключенням і коли графік зміниться."
        n.sound = Notifier.switchSound
        c.add(UNNotificationRequest(identifier: "test", content: n, trigger: UNTimeIntervalNotificationTrigger(timeInterval: 3, repeats: false)))
        store.toast("Надіслано — сповіщення прийде за кілька секунд")
    }

    /// Свій звук сповіщень про світло (Svitlo/Sounds/switch.wav, «клац вимикача»)
    static let switchSound = UNNotificationSound(named: UNNotificationSoundName("switch.wav"))

    /// Спрацювати в момент t. Інтервал, а не календарна дата: не залежить від часового поясу телефона
    static func trigger(_ t: Date) -> UNTimeIntervalNotificationTrigger {
        UNTimeIntervalNotificationTrigger(timeInterval: max(1, t.timeIntervalSinceNow), repeats: false)
    }

    func inQuiet(_ q: Quiet, _ m: Int) -> Bool {
        guard q.on, q.from != q.to else { return false }
        return q.from < q.to ? (m >= q.from && m < q.to) : (m >= q.from || m < q.to)
    }

    /// найближчий кінець тиші після t
    func quietEnd(_ q: Quiet, after t: Date) -> Date {
        var d = K.at(K.key(t), q.to)
        if d <= t { d = K.addDays(d, 1) }
        return d
    }

    private func label(_ p: Profile) -> String { p.name.isEmpty ? "Черга " + p.q : p.name + " (" + p.q + ")" }

    /// Нагадати, що підпис програми скоро спливе: за добу і за 3 години.
    /// Дата відома заздалегідь, тож iOS покаже їх сама, навіть коли програма закрита.
    func scheduleSign(_ store: Store) {
        let N = store.S.notif
        Task { @MainActor in
            await Signing.refresh()
            guard let exp = Signing.expires else { return }
            let st = await c.notificationSettings().authorizationStatus
            guard st == .authorized || st == .provisional else { return }
            let now = Date()
            var plan: [(String, Date, String)] = []
            var day = exp.addingTimeInterval(-24 * 3600)
            if inQuiet(N.quiet, K.minute(day)) { day = quietEnd(N.quiet, after: day) }
            plan.append(("sign-1d", day, "Підпис програми спливає " + (K.dayDiff(exp, day) > 0 ? "завтра" : "сьогодні") + " о " + K.tm(exp)
                         + ". Оновіть його в AltStore (Refresh) або перевстановіть «Світло» через Sideloadly. Дані збережуться. Якщо вже оновили в AltStore, нічого робити не треба."))
            let late = exp.addingTimeInterval(-3 * 3600)
            if !inQuiet(N.quiet, K.minute(late)) {
                plan.append(("sign-3h", late, "Через 3 години програма перестане відкриватися: підпис спливає о " + K.tm(exp) + ". Оновіть його в AltStore або через Sideloadly. Якщо вже оновили в AltStore, нічого робити не треба."))
            }
            var drop: [String] = ["sign-1d", "sign-3h"]
            for (id, t, body) in plan where t > now && t < exp {
                let n = UNMutableNotificationContent()
                n.title = "Час оновити підпис «Світла»"
                n.body = body
                n.sound = .default
                try? await c.add(UNNotificationRequest(identifier: id, content: n, trigger: Notifier.trigger(t)))
                drop.removeAll { $0 == id }
            }
            if !drop.isEmpty { c.removePendingNotificationRequests(withIdentifiers: drop) }
        }
    }

    /// Перепланувати попередження перед відключеннями (сьогодні й завтра).
    func reschedule(_ store: Store) {
        if store.locked { return }   // дані ще не прочитано: не прибирати справжні сповіщення
        scheduleSign(store)
        let N = store.S.notif
        let reqs = buildLead(store)
        // По черзі: інакше старіше перепланування може закінчитися пізніше і прибрати щойно додані сповіщення.
        let prev = chain
        chain = Task {
            await prev?.value
            // Прибираємо лише застарілі. Ті самі ідентифікатори add() просто замінює:
            // якщо їх спершу видалити, iOS може виконати видалення вже ПІСЛЯ додавання,
            // і щойно заплановані сповіщення зникають.
            let keep = Set((store.setup && N.on) ? reqs.map(\.identifier) : [])
            let pend = await c.pendingNotificationRequests()
            let on = store.setup && N.on && !N.bot
            let stale = pend.map(\.identifier).filter { id in
                // відкладене до кінця тиші: вимкнули сповіщення (усі або саме ці) — уранці воно вже не потрібне
                // графік на сьогодні, що з'явився вже цього дня, приходить і тим, хто стежить лише за змінами (dayNotes)
                if id.hasPrefix("tmr-") { return !(on && (N.tmr || (N.chg && id.hasSuffix(K.key(Date()))))) }
                if id.hasPrefix("chg-") { return !(on && N.chg) }
                return (id.hasPrefix("lead-") || id.hasPrefix("flip-")) && !keep.contains(id)
            }
            if !stale.isEmpty { c.removePendingNotificationRequests(withIdentifiers: stale) }
            given = given.filter { keep.contains($0.key) }   // прибране доведеться додати знову
            guard store.setup, N.on else { return }
            if abs(Date().timeIntervalSince(givenAt)) > 3600 { given = [:]; givenAt = Date() }
            let there = Set(pend.map(\.identifier))
            for r in reqs {
                let sig = Notifier.sig(r)
                if there.contains(r.identifier) && given[r.identifier] == sig { continue }
                do { try await c.add(r); given[r.identifier] = sig } catch { given[r.identifier] = nil }
            }
        }
    }

    /// передати iOS усі сповіщення заново (годинник перевели)
    func resend(_ store: Store) { givenAt = .distantPast; reschedule(store) }

    /// усе, що видно в сповіщенні, і час: якщо не змінилося, передавати iOS удруге не треба
    static func sig(_ r: UNNotificationRequest) -> String {
        let at = r.content.userInfo["at"] as? Double ?? 0
        return "\(Int(at))|" + r.content.title + "|" + r.content.body
    }

    /// що відкрити після дотику (графік і день) і коли сповіщення спрацює: nextTriggerDate() для інтервалу
    /// щоразу рахує від «зараз», тож справжній час зберігаємо самі
    static func info(_ p: String, _ day: String, _ at: Date) -> [String: Any] {
        ["p": p, "d": day, "at": at.timeIntervalSince1970]
    }

    struct Planned: Equatable { let at: Date; let title: String; let count: Int }
    /// Найближче із запланованих: з того, що справді передано iOS, а не з розрахунку
    func planned() async -> Planned? {
        await chain?.value
        let now = Date()
        var best: (Date, String)? = nil, n = 0
        for r in await c.pendingNotificationRequests() {
            guard r.identifier.hasPrefix("lead-") || r.identifier.hasPrefix("flip-"),
                  let s = r.content.userInfo["at"] as? Double else { continue }
            let t = Date(timeIntervalSince1970: s)
            if t <= now { continue }
            n += 1
            if best == nil || t < best!.0 { best = (t, r.content.title) }
        }
        return best.map { Planned(at: $0.0, title: $0.1, count: n) }
    }

    /// дочекатися, поки сповіщення справді передано iOS (інакше у фоні програму приспали б раніше)
    func flush() async { await chain?.value }

    /// iOS тримає не більше 64 запланованих сповіщень і решту мовчки відкидає.
    /// Лишаємо 60 найближчих (ще 2 місця — нагадування про підпис).
    func buildLead(_ store: Store) -> [UNNotificationRequest] {
        let all = buildLeadAll(store)
        func at(_ r: UNNotificationRequest) -> Double { r.content.userInfo["at"] as? Double ?? .infinity }
        return Array(all.sorted { at($0) < at($1) }.prefix(60))
    }

    func buildLeadAll(_ store: Store) -> [UNNotificationRequest] {
        let N = store.S.notif
        var out: [UNNotificationRequest] = []
        guard store.setup, N.on else { return out }
        out += buildFlips(store)
        guard N.lead > 0 else { return out }
        let now = Date()
        // без обмеження тут: найближчі 60 вибирає buildLead, інакше останнім графікам у списку нічого б не лишилося
        for p in store.S.profiles where p.on {
            let map = store.dayMap(p.q)
            for (k, m) in map.sorted(by: { $0.key < $1.key }) {
                let prevKey = K.key(K.addDays(K.at(k, 0), -1))
                for o in m.off.sorted(by: { $0[0] < $1[0] }) {
                    // відключення, що продовжує вчорашнє (з 00:00), не попереджаємо вдруге
                    if o[0] == 0, let pm = map[prevKey], pm.off.contains(where: { $0[1] >= 1440 }) { continue }
                    let start = K.at(k, o[0])
                    var fire = start.addingTimeInterval(-Double(N.lead) * 60)
                    if fire <= now { continue }
                    if inQuiet(N.quiet, K.minute(fire)) {
                        fire = quietEnd(N.quiet, after: fire)
                        if fire >= start { continue }
                    }
                    let dt = Int((start.timeIntervalSince(fire) / 60).rounded())
                    let n = UNMutableNotificationContent()
                    n.title = label(p) + ": відключення о " + fm(o[0])
                    n.body = "Через " + (dt >= 60 ? durM(dt) : "\(dt) хв") + " світла не буде до " + endText(o[1], next: map[K.key(K.addDays(K.at(k, 0), 1))]) + ". Встигніть зарядити пристрої."
                    n.sound = Notifier.switchSound
                    n.threadIdentifier = "lead-" + p.q
                    n.userInfo = Notifier.info(p.id, k, fire)
                    let trig = Notifier.trigger(fire)
                    out.append(UNNotificationRequest(identifier: "lead-\(p.id)-\(k)-\(o[0])", content: n, trigger: trig))
                }
            }
        }
        return out
    }

    /// кінець відключення; якщо воно триває й після півночі — справжній кінець наступного дня
    private func endText(_ e: Int, next: DayM?) -> String {
        if e < 1440 { return fm(e) }
        if let n = next, let f = Sched.merged(n.off).first, f[0] == 0 { return f[1] >= 1440 ? "кінця завтрашнього дня" : fm(f[1]) + " (завтра)" }
        return "24:00"
    }

    /// Сповіщення в момент зміни: «світло вимкнули — дадуть о 20:00», «світло дали — наступне відключення о 22:00»
    func buildFlips(_ store: Store) -> [UNNotificationRequest] {
        let N = store.S.notif
        guard N.flip else { return [] }
        var out: [UNNotificationRequest] = []
        let now = Date()
        for p in store.S.profiles where p.on {
            let tr = store.track(p.q)
            for ch in tr.changes(from: now, limit: 8) where ch.v != -1 {
                if inQuiet(N.quiet, K.minute(ch.t)) { continue }
                let after = tr.next(ch.t)
                let n = UNMutableNotificationContent()
                n.sound = Notifier.switchSound
                n.threadIdentifier = "flip-" + p.q
                n.userInfo = Notifier.info(p.id, K.key(ch.t), ch.t)
                if ch.v == 1 {
                    n.title = label(p) + ": світло вимкнули"
                    if let a = after, a.v == 0 {
                        n.body = "Світла не буде до " + K.tm(a.t) + " (" + durM(Int(a.t.timeIntervalSince(ch.t) / 60)) + "). Відлік — у програмі."
                    } else { n.body = "За графіком — відключення." }
                } else {
                    n.title = label(p) + ": світло дали"
                    if let a = after, a.v == 1 {
                        n.body = "Наступне відключення " + (K.dayDiff(a.t, ch.t) > 0 ? "завтра " : "") + "о " + K.tm(a.t) + " — через " + durM(Int(a.t.timeIntervalSince(ch.t) / 60)) + "."
                    } else { n.body = "Відключень за графіком більше немає." }
                }
                out.append(UNNotificationRequest(identifier: "flip-\(p.id)-\(Int(ch.t.timeIntervalSince1970))", content: n,
                                                 trigger: Notifier.trigger(ch.t)))
            }
        }
        return out
    }

    /// Одне повідомлення про графік дня: list — «Сьогодні без світла …», was — попередні години (nil — графік новий),
    /// fire — коли його покажуть (nil — одразу)
    struct DayNote: Equatable {
        let q: String, day: String, profile: String, label: String, word: String, list: String
        var was: String?
        let fire: Date?
        var hours = ""        // чинні години так само, як у was: щоб побачити, що графік повернули назад
        var newID: String { "tmr-" + q + "-" + day }
        var id: String { was == nil ? newID : "chg-" + q + "-" + day }
        var title: String { label + (was == nil ? ": графік на " + word.lowercased() : ": графік змінено") }
        var body: String { word + " " + list + "." + (was.map { " Було: " + $0 + "." } ?? "") }
    }

    /// Відкладене ще не показано, а графік змінився знову: лишаємо одне повідомлення з чинними годинами.
    /// waiting — що вже чекає: id → «було» (порожньо для «графік на завтра»). nil — показувати нічого.
    static func settle(_ x: DayNote, waiting: [String: String], chg: Bool) -> DayNote? {
        guard x.was != nil else { return x }
        var y = x
        if waiting[x.newID] != nil { y.was = nil; return y }     // про цей день людина ще не знає
        if let first = waiting[x.id], !first.isEmpty {
            if first == x.hours { return nil }   // за ніч змінили й повернули назад: для людини нічого не змінилося
            y.was = first                        // «Було» — те, що вона бачила ввечері
        }
        return chg ? y : nil
    }

    /// «Графік змінено» / «Графік на завтра» — коли програма помітила зміну у фоні.
    func notifyChanges(before: Doc?, after: Doc, store: Store) {
        let notes = dayNotes(before: before, after: after, store: store), chg = store.S.notif.chg
        if notes.isEmpty { return }
        let prev = chain
        chain = Task {
            await prev?.value
            var waiting: [String: String] = [:]
            for r in await c.pendingNotificationRequests() { waiting[r.identifier] = r.content.userInfo["was"] as? String ?? "" }
            for note in notes {
                guard let x = Notifier.settle(note, waiting: waiting, chg: chg) else {
                    if waiting[note.id] != nil { c.removePendingNotificationRequests(withIdentifiers: [note.id]) }
                    continue
                }
                let n = UNMutableNotificationContent()
                n.title = x.title
                n.body = x.body
                n.sound = .default
                n.userInfo = ["p": x.profile, "d": x.day, "was": x.was ?? ""]
                try? await c.add(UNNotificationRequest(identifier: x.id, content: n, trigger: x.fire.map { Notifier.trigger($0) }))
            }
        }
    }

    func dayNotes(before: Doc?, after: Doc, store: Store, now: Date = Date()) -> [DayNote] {
        let N = store.S.notif
        guard N.on, !N.bot, before != nil else { return [] }   // bot: про зміни вже написав Telegram-бот
        let sb = Notifier.sig(before), sa = Notifier.sig(after)
        let tmr = K.key(K.addDays(now, 1))
        // у режимі тиші повідомлення прийде вранці, тож «сьогодні» й «завтра» рахуємо від того моменту
        let fire = inQuiet(N.quiet, K.minute(now)) ? quietEnd(N.quiet, after: now) : nil
        let seen = K.key(fire ?? now), seenTmr = K.key(K.addDays(fire ?? now, 1))
        var out: [DayNote] = []
        for p in store.S.profiles where p.on {
            for (k, v) in sa.sorted(by: { $0.key < $1.key }) {
                let pr = k.split(separator: "|").map(String.init)
                guard pr.count == 2, pr[1] == p.q else { continue }
                let date = pr[0]
                if date < seen { continue }   // до ранку цей день уже мине
                let o = v.off
                let list = o.isEmpty ? "відключень немає" : "без світла " + Sched.hours(o)
                let word = date == seen ? "Сьогодні" : date == seenTmr ? "Завтра" : date
                func note(_ was: String?) -> DayNote {
                    DayNote(q: p.q, day: date, profile: p.id, label: label(p), word: word, list: list, was: was, fire: fire,
                            hours: o.isEmpty ? "без відключень" : Sched.hours(o))
                }
                if sb[k] == nil {
                    // графік на сьогодні, про який ще не казали: його вже шукали (сьогодні або вчора ввечері), і не було.
                    // Якщо всі його відключення вже минули, казати нічого.
                    let looked = before?.today?.date == date || before?.tomorrow?.date == date
                    let past = o.last.map { $0[1] <= K.minute(fire ?? now) } ?? false
                    let late = date == K.key(now) && looked && !past && (N.tmr || N.chg)
                    if (date == tmr && N.tmr) || late { out.append(note(nil)) }
                } else if let b = sb[k], b.sig != v.sig {
                    out.append(note(b.off.isEmpty ? "без відключень" : Sched.hours(b.off)))
                }
            }
        }
        return out
    }

    struct Sig { let sig: String; let off: [[Int]] }
    static func sig(_ D: Doc?) -> [String: Sig] {
        var o: [String: Sig] = [:]
        guard let D else { return o }
        for part in [D.today, D.tomorrow] {
            guard let part, part.sourceStatus != "not_published", let date = part.date, let qs = part.queues else { continue }
            for (q, x) in qs {
                guard let out = x.outages else { continue }
                // ті самі години, записані інакше (10–12 і 12–14 замість 10–14), — не зміна графіка
                let off = Sched.merged(out.map { [toMin($0.from), toMin($0.to)] })
                o[date + "|" + q] = Sig(sig: Sched.hours(off), off: off)
            }
        }
        return o
    }

    // MARK: фонове оновлення

    nonisolated static func register() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: bgID, using: nil) { task in
            guard let task = task as? BGAppRefreshTask else { return }
            scheduleBG()
            let work = Task { @MainActor in
                await Store.shared.load(background: true)
                await Notifier.shared.flush()
                Store.flushSave()
                task.setTaskCompleted(success: !Task.isCancelled)
            }
            task.expirationHandler = { work.cancel() }
        }
    }

    nonisolated static func scheduleBG() {
        let r = BGAppRefreshTaskRequest(identifier: bgID)
        r.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
        try? BGTaskScheduler.shared.submit(r)
    }
}

/// Без цього iOS не показує сповіщення, поки програма відкрита (зокрема тестове)
final class NotifDelegate: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotifDelegate()
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void) {
        done([.banner, .list, .sound])
    }

    /// Торкнулися сповіщення — одразу той графік і той день, про які воно
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler done: @escaping () -> Void) {
        let r = response.notification.request
        let id = r.identifier, p = r.content.userInfo["p"] as? String, d = r.content.userInfo["d"] as? String
        Task { @MainActor in AppLinks.openNotif(id: id, profile: p, day: d, Store.shared) }
        done()
    }
}
