import WidgetKit
import SwiftUI
import UIKit

struct Status { let v: Int; let at: String; let txt: String; let next: Change? }

@MainActor
final class Store: ObservableObject {
    static let shared = Store()

    @Published var S: Saved { didSet { memo = [:] } }
    /// графіки черг, уже розібрані з документа: екран питає їх щохвилини, а Live Activity й списки — ще частіше
    private var memo: [String: (map: [String: DayM], track: Track)] = [:]
    @Published var seenTomorrow = UserDefaults.standard.dictionary(forKey: "seenTomorrow") as? [String: String] ?? [:]
    @Published var setup: Bool
    @Published var loadErr: String? = nil
    @Published var loading = false
    @Published var banner: String? = nil
    @Published var toastMsg: String? = nil
    @Published var toastUndo: (() -> Void)? = nil
    @Published var toastID = 0
    @Published var view = "today"
    @Published var selDay = 0
    /// який день був «сьогодні», коли екран востаннє дивився на годинник
    var dayKey = K.key(Date())

    /// Настав новий день. «Завтра», відкрите ввечері, вранці означало б уже інший день, тож повертаємо «Сьогодні».
    @discardableResult
    func dayRolled(_ now: Date = Date()) -> Bool {
        let k = K.key(now)
        guard k != dayKey else { return false }
        dayKey = k
        if selDay != 0 { selDay = 0; animTick += 1 }
        return true
    }
    /// лічильник «анімувати списки й смужки» (перший показ, зміна дня чи графіка)
    @Published var animTick = 0
    @Published var swapDir: CGFloat = 0
    /// коли на очах з'явився новий графік: смуга, що була порожня, плавно заповнюється
    var arrivedAt = Date.distantPast
    var justArrived: Bool { Date().timeIntervalSince(arrivedAt) < 2 }
    @Published var ob: String? = nil         // "first" | "add" | nil
    @Published var obFind = false
    @Published var scrollTopTick = 0
    @Published var clock = 0                 // +1, коли годинник телефона перевели
    @Published var heroHidden = false        // верхній блок за екраном: сніг і гірлянду не малюємо
    @Published var notifStatus: Int = 0      // 0 не питали, 1 дозволено, 2 заборонено
    /// розетка Tapo вдома (сервер, /api/power); nil — не налаштовано
    @Published var power: Power? = nil

    private let K_SAVE = "svitlo.v1"

    /// Після перезавантаження iOS може запустити програму у фоні ще до першого розблокування.
    /// Тоді налаштування недоступні для читання, і порожній стан не можна зберігати поверх справжнього.
    private(set) var locked = false
    /// коли востаннє пробували оновити (вдало чи ні) — щоб без мережі не смикати сервер кожні 15 с
    var triedAt: Double = 0
    var powerAt: Double = 0   // коли востаннє питали про датчик удома
    /// мс від останньої спроби або успіху
    /// від'ємне — годинник телефона перевели назад: вважаємо, що пора оновитися, інакше графік застиг би
    var sinceLoad: Double {
        let d = Date().timeIntervalSince1970 * 1000 - max(S.fetchedAt, triedAt)
        return d < 0 ? .infinity : d
    }
    private var unlockObs: NSObjectProtocol? = nil

    /// Запасна копія у файлі без шифрування до розблокування (графіки й налаштування — не секрет).
    nonisolated static var backupURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return dir.appendingPathComponent("svitlo-state.json")
    }

    nonisolated static func readSaved() -> Saved? {
        if let d = UserDefaults.standard.data(forKey: "svitlo.v1"),
           let r = try? JSONDecoder().decode(Saved.self, from: d), !r.profiles.isEmpty { return r }
        if let d = try? Data(contentsOf: backupURL),
           let r = try? JSONDecoder().decode(Saved.self, from: d) { return r }
        return nil
    }

    init() {
        var s = Saved()
        let found = Store.readSaved()
        if let r = found { s = r }
        if found == nil && !UIApplication.shared.isProtectedDataAvailable { locked = true }
        // для знімків екрана в CI: simctl launch … -svitloSeed <base64 JSON>
        if let seed = UserDefaults.standard.string(forKey: "svitloSeed"),
           let sd = Data(base64Encoded: seed),
           let r = try? JSONDecoder().decode(Saved.self, from: sd) { s = r }
        s.profiles = s.profiles.filter { QS.contains($0.q) }
        let su = !s.profiles.isEmpty
        setup = su
        if !su { s.profiles = [Profile(id: "tmp", name: "", q: "1.1")] }
        if !s.profiles.contains(where: { $0.id == s.active }) { s.active = s.profiles.first?.id }
        S = s
        if !su { ob = "first" }
        // для знімків екрана в CI: simctl launch … -view log
        if let v = UserDefaults.standard.string(forKey: "view"), ["today", "profs", "notif", "power"].contains(v) { view = v }
        if !locked { restorePower() }
        if locked {
            unlockObs = NotificationCenter.default.addObserver(forName: UIApplication.protectedDataDidBecomeAvailableNotification,
                                                               object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.reloadAfterUnlock() }
            }
        }
    }

    /// Телефон розблоковано: читаємо справжні дані, які до цього були недоступні.
    private func reloadAfterUnlock() {
        guard locked else { return }
        locked = false
        if let o = unlockObs { NotificationCenter.default.removeObserver(o); unlockObs = nil }
        guard var r = Store.readSaved() else { return }
        r.profiles = r.profiles.filter { QS.contains($0.q) }
        guard !r.profiles.isEmpty else { return }
        if !r.profiles.contains(where: { $0.id == r.active }) { r.active = r.profiles.first?.id }
        S = r; setup = true; ob = nil
        restorePower()
        Notifier.shared.reschedule(self)
        Live.sync(self)
    }

    func save() {
        if locked { return }   // справжні дані ще не прочитано — не затираємо їх порожніми
        var x = S
        if !setup { x.profiles = []; x.active = nil }
        // кодування й запис — у фоновій черзі (по порядку), щоб перемикання графіка не чекало на диск
        let key = K_SAVE, snap = x
        Store.io.async {
            guard let d = try? JSONEncoder().encode(snap) else { return }
            UserDefaults.standard.set(d, forKey: key)
            let u = Store.backupURL
            try? FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? d.write(to: u, options: [.atomic, .noFileProtection])
        }
        AppLinks.updateShortcuts(self)
        shareWidgets()
    }

    private var boxed: WidgetCfg?
    /// Віджети беруть графіки, код датчика й зимове оформлення з програми, якщо спільна папка є.
    /// У фоні не пишемо: нічого з цього там не міняють, а Keychain до розблокування телефона мовчить.
    func shareWidgets() {
        guard AppBox.folder != nil, setup, !locked, UIApplication.shared.applicationState != .background else { return }
        let c = WidgetCfg(list: S.profiles.prefix(4).map { WidgetCfg.One(q: $0.q, name: $0.name) },
                          code: Secret.powerKey, winterOff: UserDefaults.standard.bool(forKey: "winterOff"))
        if boxed == nil { boxed = AppBox.read() }
        guard c != boxed, AppBox.write(c) else { return }
        boxed = c
        WidgetCenter.shared.reloadAllTimelines()
        if #available(iOS 18.0, *) { ControlCenter.shared.reloadAllControls() }
    }
    nonisolated private static let io = DispatchQueue(label: "svitlo.save", qos: .userInitiated)
    /// дочекатися запису: перед тим, як iOS приспить програму
    nonisolated static func flushSave() { io.sync {} }

    var cur: Profile { S.profiles.first(where: { $0.id == S.active }) ?? S.profiles.first ?? Profile(id: "", name: "", q: "3.1") }
    func pname(_ p: Profile) -> String { p.name.isEmpty ? "Черга " + p.q : p.name }

    var colorScheme: ColorScheme? { S.theme == "light" ? .light : S.theme == "dark" ? .dark : nil }

    // MARK: графік

    private func plan(_ q: String) -> (map: [String: DayM], track: Track) {
        if let p = memo[q] { return p }
        let m = Sched.dayMap(S.data, q), p = (map: m, track: Track(m))
        memo[q] = p
        return p
    }
    func dayMap(_ q: String) -> [String: DayM] { plan(q).map }
    func track(_ q: String) -> Track { plan(q).track }

    /// Завтрашній графік черги одним рядком (дата + години); nil — ще не опубліковано
    func tomorrowKey(_ q: String) -> String? {
        let k = K.key(K.addDays(Date(), 1))
        guard let m = dayMap(q)[k] else { return nil }
        return k + " " + Sched.hours(Sched.merged(m.off))
    }
    /// Чи є завтрашній графік, якого ще не бачили на вкладці «Завтра»
    func tomorrowIsNew(_ q: String) -> Bool {
        guard let k = tomorrowKey(q) else { return false }
        return seenTomorrow[q] != k
    }
    func markTomorrowSeen(_ q: String) {
        guard let k = tomorrowKey(q), seenTomorrow[q] != k else { return }
        seenTomorrow[q] = k
        UserDefaults.standard.set(seenTomorrow, forKey: "seenTomorrow")
    }

    /// Звідки взято графік черги q на день dk — для підпису під смугою дня
    func sourceLabel(_ q: String, _ dk: String) -> String? {
        guard let D = S.data else { return nil }
        guard let part = [D.yesterday, D.today, D.tomorrow].compactMap({ $0 })
                .first(where: { $0.date == dk && $0.sourceStatus != "not_published" }) else { return nil }
        var t: String
        if part.source == "hoe.com.ua" { t = "сайт Хмельницькобленерго (hoe.com.ua)" }
        else if part.queues?[q]?.fixedBy == "hoe.com.ua" { t = "Pixel-Svitla, години уточнено за сайтом обленерго" }
        else if D.via == nil { t = "Pixel-Svitla напряму (сервер програми не відповідає)" }
        else { t = "Pixel-Svitla (запасне джерело)" }
        if D.via == "kept" { t += " · сервер програми зараз не відповідає" }
        if D.via == "stale" { t += " · збережений, джерела зараз мовчать" }
        if loadErr != nil { t += " · збережений на телефоні" }
        // 16.12 і 19.12.2026: сервер розпізнав завтрашній графік із сьогоднішньою датою
        if part.guessed == "redated", dk == K.key(K.addDays(Date(), 1)) {
            t += ". Обленерго опублікувало його із сьогоднішньою датою, але схоже, що він на завтра"
        }
        return "Джерело: " + t
    }
    func periods(_ m: DayM) -> [[Int]] { Sched.periods(m) }

    func statusLine(_ q: String, _ now: Date = Date()) -> Status {
        let tr = track(q), v = tr.v(now)
        let n = v == -1 ? nil : tr.next(now)
        var at = ""
        if let n, n.v != -1 { at = (K.dayDiff(n.t, now) > 0 ? "завтра о " : "о ") + K.tm(n.t) }
        let base = v == 1 ? "Світла немає" : v == 0 ? "Світло є" : "Графіка немає"
        let tail = at.isEmpty ? "" : ((n?.v == 0 ? " · дадуть " : " · вимкнуть ") + at)
        return Status(v: v, at: at, txt: base + tail, next: n)
    }

    private func sigOf(_ D: Doc?) -> [String: String] { Notifier.sig(D).mapValues(\.sig) }

    // MARK: завантаження

    func load(background: Bool = false, force: Bool = false) async {
        if locked { return }   // до першого розблокування не чіпаємо ні дані, ні сповіщення
        // попереднє оновлення ще йде — чекаємо, але не довше хвилини: 20–21.12 один запит «завис»
        // (програму приспали посеред оновлення), і програма пів доби не оновлювала графік
        let nowMs = Date().timeIntervalSince1970 * 1000
        if loading && !force && abs(nowMs - triedAt) < 60_000 { return }   // «Оновити зараз» (force) — завжди
        loading = true
        triedAt = nowMs
        let gen = triedAt
        defer { if triedAt == gen { loading = false } }
        do {
            if let demo = Store.demoDoc() {
                S.data = demo; loadErr = nil; S.fetchedAt = Date().timeIntervalSince1970 * 1000
                await loadPower(background: false)   // -demoPower 1: розетка без сервера
                return
            }
            let j = try await Sched.fetch(saved: S.data)
            if triedAt != gen { return }   // тим часом почалося новіше оновлення: не затираємо його старішою відповіддю
            let before = sigOf(S.data), after = sigOf(j), had = S.data != nil, oldDoc = S.data
            S.data = j
            loadErr = nil
            S.fetchedAt = Date().timeIntervalSince1970 * 1000
            AppBox.writeDoc(j, at: S.fetchedAt / 1000)
            if before != after { WidgetCenter.shared.reloadAllTimelines() }   // графік інший — віджети показують його одразу
            if had && background { Notifier.shared.notifyChanges(before: oldDoc, after: j, store: self) }
            if had && !background {
                var changed: [String] = []
                let tk = K.key(Date())
                for p in S.profiles {
                    for k in after.keys.sorted() {
                        let parts = k.split(separator: "|").map(String.init)
                        guard parts.count == 2, parts[1] == p.q else { continue }
                        if let b = before[k], b != after[k] { changed.append(pname(p) + (parts[0] == tk ? " (сьогодні)" : " (завтра)")) }
                        else if before[k] == nil && parts[0] > tk { arrivedAt = Date(); changed.append(pname(p) + ": є графік на завтра") }
                        else if before[k] == nil && parts[0] == tk && oldDoc?.today?.date == tk { arrivedAt = Date(); changed.append(pname(p) + ": є графік на сьогодні") }
                    }
                }
                var seen = Set<String>()
                let uniq = changed.filter { seen.insert($0).inserted }
                if !uniq.isEmpty {
                    withAnimation(.spring(response: 0.45, dampingFraction: 0.7)) { banner = "Графік оновлено: " + uniq.joined(separator: ", ") }
                }
            }
        } catch {
            if triedAt != gen { return }
            // iOS забрала час у фоні — це не «помилка мережі»
            if !Task.isCancelled { loadErr = "помилка мережі" }
        }
        keepHist()
        save()
        Notifier.shared.reschedule(self)
        Live.sync(self)
        if #available(iOS 18.0, *) { ControlCenter.shared.reloadAllControls() }
        await loadPower(background: background)
        Live.sync(self)   // стан удома з датчика — у Live Activity одразу, а не з наступним оновленням
    }

    func keepHist() {
        guard let D = S.data else { return }
        let tk = K.key(Date())
        for part in [D.yesterday, D.today] {
            guard let part, let date = part.date, date <= tk, part.sourceStatus != "not_published", let qs = part.queues else { continue }
            var o: [String: [[Int]]] = [:]
            for (q, x) in qs {
                if let out = x.outages { o[q] = out.map { [toMin($0.from), toMin($0.to)] }.filter { $0[1] > $0[0] } }
            }
            S.hist[date] = o
        }
        let old = K.key(K.addDays(Date(), -8))   // «Вчора» і вкладка «Вдома» (7 днів)
        for k in S.hist.keys where k < old { S.hist[k] = nil }
    }

    func loadHist(force: Bool = false) async {
        let now = Date().timeIntervalSince1970 * 1000
        if locked { return }
        if !force && abs(now - S.histAt) < 30 * 60000 { return }
        guard let url = URL(string: SITE + "/api/history?days=8") else { return }
        guard let res = try? await Net.priv.data(from: url),
              (res.1 as? HTTPURLResponse)?.statusCode == 200,
              let j = try? JSONDecoder().decode([String: [String: [[Int]]]].self, from: res.0) else { return }
        let tk = K.key(Date())
        for (k, v) in j {
            var merged = v.mapValues(cleanOff)
            if k == tk, let mine = S.hist[k] { merged.merge(mine) { _, b in b } }
            S.hist[k] = merged
        }
        S.histAt = now
        keepHist()
        save()
    }

    // MARK: дрібниці

    func toast(_ msg: String, undo: (() -> Void)? = nil) {
        toastUndo = undo
        toastID += 1
        let id = toastID
        withAnimation(.spring(response: 0.35, dampingFraction: 0.7)) { toastMsg = msg }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 4_500_000_000)
            if self.toastID == id { withAnimation(.easeOut(duration: 0.25)) { self.toastMsg = nil } }
        }
    }

    /// з якого боку в'їжджає нова вкладка
    var tabDir: CGFloat = 0

    func show(_ v: String) {
        let order = ["today", "profs", "power", "notif"]
        if v != view { tabDir = (order.firstIndex(of: v) ?? 0) > (order.firstIndex(of: view) ?? 0) ? 24 : -24 }
        withAnimation(.spring(response: 0.45, dampingFraction: 0.72)) { view = v }
    }

    /// коли востаннє перемикали графік (щоб верхній блок не «спалахував» при перемиканні)
    var lastSwitch = Date.distantPast

    func selectProfile(_ id: String) {
        guard id != S.active else { return }
        let oi = S.profiles.firstIndex(where: { $0.id == S.active }) ?? 0
        let ni = S.profiles.firstIndex(where: { $0.id == id }) ?? 0
        swapDir = ni > oi ? 24 : -24
        lastSwitch = Date()
        S.active = id
        animTick += 1
        save()
        Live.sync(self)
    }

    /// Свайп на «Графіку»: d = +1 — наступний графік, -1 — попередній. Повертає, чи перемкнулося.
    @discardableResult
    func stepProfile(_ d: Int) -> Bool {
        guard S.profiles.count > 1, let i = S.profiles.firstIndex(where: { $0.id == S.active }) else { return false }
        let j = i + d
        guard S.profiles.indices.contains(j) else { return false }
        withAnimation(.easeInOut(duration: 0.3)) { selectProfile(S.profiles[j].id) }
        return true
    }

    func addProfile(find: Bool = false) {
        if S.profiles.count >= 10 { toast("Можна додати до 10 графіків"); return }
        obFind = find
        withAnimation(.spring(response: 0.55, dampingFraction: 0.75)) { ob = "add" }
    }

    func finishOB(name: String, q: String) {
        let p = Profile(id: uid(), name: String(name.prefix(40)), q: q)
        let first = ob == "first"
        if first { S.profiles = [p]; setup = true } else { S.profiles.append(p) }
        S.active = p.id
        save()
        withAnimation(.easeOut(duration: 0.3)) { ob = nil }
        animTick += 1
        view = "today"
        toast(first ? "Готово! Показуємо графік черги \(p.q)" : "Додано: \(pname(p))" + (p.name.isEmpty ? "" : " (\(p.q))"))
        Notifier.shared.reschedule(self)
        Live.sync(self)
    }

    /// Графік, яким поділилися посиланням: на першому запуску — одразу готово, інакше додаємо з підтвердженням-тостом
    func addShared(name: String, q: String) {
        if !setup { ob = "first"; finishOB(name: name.isEmpty ? "Дім" : name, q: q); return }
        if S.profiles.count >= 10 { toast("Можна додати до 10 графіків"); return }
        let p = Profile(id: uid(), name: name, q: q)
        S.profiles.append(p)
        S.active = p.id
        animTick += 1
        view = "today"
        save()
        Notifier.shared.reschedule(self)
        Live.sync(self)
        toast("Додано графік: \(pname(p)) (\(q))") { [weak self] in
            guard let self else { return }
            self.S.profiles.removeAll { $0.id == p.id }
            if self.S.active == p.id { self.S.active = self.S.profiles.first?.id }
            self.save(); Notifier.shared.reschedule(self); Live.sync(self)
        }
    }

    /// Підняти графік на одне місце: порядок однаковий угорі, у свайпі й на іконці, а перший — «дім» для датчика
    func moveUp(_ id: String) {
        guard let i = S.profiles.firstIndex(where: { $0.id == id }), i > 0 else { return }
        S.profiles.swapAt(i, i - 1)
        save()
        Notifier.shared.reschedule(self)
        Live.sync(self)   // «дім» тепер інший: стан удома на екрані блокування — лише для нього
    }

    func deleteProfile(_ id: String) {
        let list = S.profiles, active = S.active
        S.profiles.removeAll { $0.id == id }
        if S.active == id { S.active = S.profiles.first?.id }
        save()
        Notifier.shared.reschedule(self)
        Live.sync(self)
        toast("Графік видалено") { [weak self] in
            guard let self else { return }
            self.S.profiles = list; self.S.active = active; self.save(); Notifier.shared.reschedule(self); Live.sync(self)
        }
    }

    // MARK: поділитися

    func shareText() -> String {
        let p = cur, map = dayMap(p.q), t = Date()
        var L = ["💡 \(pname(p)) · черга \(p.q)"]
        for (i, w) in [(0, "Сьогодні"), (1, "Завтра")] {
            let d = K.addDays(t, i)
            guard let m = map[K.key(d)] else {
                let said = i == 0 ? S.data?.notAnnounced(t) : nil
                L.append(said.map { "\(w): відключень не оголошено (перевірено о \(K.tm($0)))" } ?? "\(w): графік ще не опубліковано")
                continue
            }
            let off = Sched.merged(m.off)
            let tot = off.reduce(0) { $0 + $1[1] - $1[0] }
            L.append(""); L.append("\(w), \(K.dm(d)):")
            if off.isEmpty { L.append("відключень немає ✅") }
            else {
                for o in off { L.append("🔌 \(fm(o[0]))–\(fm(o[1]))") }
                L.append("разом без світла: \(durM(tot))")
            }
        }
        let s = statusLine(p.q)
        L.append(""); L.append("Зараз: " + s.txt.replacingOccurrences(of: " · ", with: ", ")); L.append(SITE + "/")
        return L.joined(separator: "\n")
    }

    /// для знімків екрана в CI: -shotDemo 1 (світло є), 2 (світла немає) або 3 (графіка на сьогодні немає) — тестовий графік замість справжнього
    static func demoDoc() -> Doc? {
        let mode = UserDefaults.standard.integer(forKey: "shotDemo")
        guard mode > 0 else { return nil }
        let now = Date(), m = K.minute(now) / 30 * 30
        let t = K.key(now), tm = K.key(K.addDays(now, 1))
        if mode == 3 {
            let at = ISO8601DateFormatter().string(from: now)
            let none = "\"sourceStatus\":\"not_published\",\"queues\":{}"
            let empty = "{\"today\":{\"date\":\"\(t)\",\(none)},\"tomorrow\":{\"date\":\"\(tm)\",\(none)},\"okAt\":\"\(at)\",\"updatedAt\":\"\(at)\",\"via\":\"hoe\"}"
            return try? JSONDecoder().decode(Doc.self, from: Data(empty.utf8))
        }
        func q(_ a: Int, _ b: Int) -> String { "{\"from\":\"\(fm(max(0, a)))\",\"to\":\"\(fm(min(1440, b)))\"}" }
        let o31 = mode == 1 ? q(m + 60, m + 240) + "," + q(1320, 1440) : q(m - 60, m + 120) + "," + q(1320, 1440)
        let o42 = q(480, 720) + "," + q(m - 30, m + 90)
        let json = """
        {"today":{"date":"\(t)","sourceStatus":"live","queues":{"3.1":{"outages":[\(o31)]},"4.2":{"outages":[\(o42)]},"5.1":{"outages":[\(q(780, 1080))]},"1.1":{"outages":[]}}},
         "tomorrow":{"date":"\(tm)","sourceStatus":"live","queues":{"3.1":{"outages":[\(q(360, 540))]},"4.2":{"outages":[]}}},
         "updatedAt":"\(ISO8601DateFormatter().string(from: now))","via":"pixel"}
        """
        return try? JSONDecoder().decode(Doc.self, from: Data(json.utf8))
    }
}
