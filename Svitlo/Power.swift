import SwiftUI
import WidgetKit
import UserNotifications
import UniformTypeIdentifiers

// Датчик світла вдома: розетка Tapo P110, яку перевіряє сервер (Verozguf/Svitlo, src/tapo.js).
// Програма читає /api/power лише з кодом доступу (Keychain, Secret.powerKey = секрет POWER_KEY на сервері):
// без коду сервер не каже навіть, що розетка є. Показ угорі вмикається в «Налаштуваннях» (UserDefaults powerShow),
// сповіщення — NotifS.pw; приходять, коли iOS дає програмі оновитися у фоні (миттєві — на сайті з web push).

struct Power: Codable, Equatable {
    var configured: Bool = false
    var on: Bool? = nil          // nil — невідомо: сервер давно не міг перевірити розетку
    var since: Double? = nil     // мс
    var seen: Double? = nil
    var pending: Bool? = nil     // розетка щойно зникла, сервер чекає підтвердження
    var err: String? = nil
    var name: String? = nil
    var log: [[Double]]? = nil   // [[мс, 1|0], …]
    var src: String? = nil       // "phone" — сигнал від телефона вдома, "tapo" — розетка Tapo
    var hb: Bool? = nil          // телефон шле «живий» сигнал: сервер знає, коли він замовк
    var bat: Double? = nil       // заряд телефона-датчика, %
    var batAt: Double? = nil
    var match: PMatch? = nil     // збіг відключень удома з чергами за тиждень
    var till: Double? = nil      // дані збережено минулого разу й ще не перевірено: відомі лише до цього часу, мс
    var silent: Bool? = nil      // перевіряли, а сервер не відповів

    /// Збережена відповідь після нового запуску: журнал правдивий, а чи є світло зараз — ще невідомо
    func saved(at: Double) -> Power {
        var p = self
        p.till = on == nil ? (seen ?? at) : at
        p.on = nil; p.pending = nil; p.err = nil; p.silent = nil
        return p
    }

    static func demo(_ now: Date) -> Power {
        let t = now.timeIntervalSince1970 * 1000, h = 3600000.0
        return Power(configured: true, on: false, since: t - 80 * 60000, seen: t - 60000, name: "Котел",
                     log: [[t - 26 * h, 0], [t - 22 * h, 1], [t - 80 * 60000, 0]])
    }

    /// відключення з журналу: пари «зникло → з'явилося», найновіші першими; кінець nil — триває
    var outages: [(Date, Date?)] {
        var out: [(Date, Date?)] = [], off: Date? = nil
        for x in log ?? [] where x.count == 2 {
            let t = Date(timeIntervalSince1970: x[0] / 1000)
            if x[1] == 0 { off = t } else if let o = off { out.append((o, t)); off = nil }
        }
        if let o = off { out.append((o, nil)) }
        return out.reversed()
    }
}

/// «10:03», «вчора 22:10», «17 грудня 22:10»
func powerWhen(_ d: Date, now: Date = Date()) -> String {
    let days = K.dayDiff(now, d)
    let p = K.parts(d)
    return (days == 0 ? "" : days == 1 ? "вчора " : "\(p.day ?? 0) \(K.MN[(p.month ?? 1) - 1]) ") + K.tm(d)
}

/// Остання відповідь датчика на цьому iPhone: вкладка «Вдома» є одразу після запуску, а не після відповіді сервера.
/// Файл зашифрований до першого розблокування й не потрапляє в резервні копії (там видно, коли вдома не було світла).
enum PowerBox {
    private struct Box: Codable { var at: Double; var p: Power }
    static var home: URL { FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0] }
    private static func file(_ dir: URL) -> URL { dir.appendingPathComponent("power.json") }

    static func read(_ dir: URL = home) -> Power? {
        guard let d = try? Data(contentsOf: file(dir)), let b = try? JSONDecoder().decode(Box.self, from: d), b.p.configured else { return nil }
        return b.p.saved(at: b.at)
    }
    static func write(_ p: Power, at: Double, _ dir: URL = home) {
        guard let d = try? JSONEncoder().encode(Box(at: at, p: p)) else { return }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        _ = AppBox.put(d, file(dir))
    }
    static func clear(_ dir: URL = home) { try? FileManager.default.removeItem(at: file(dir)) }
}

extension Store {
    /// Під час запуску: код є і датчик уже відповідав — показуємо вкладку «Вдома» зі збереженим, далі loadPower перевірить код
    func restorePower() {
        guard power == nil, UserDefaults.standard.string(forKey: "demoPower") == nil,
              let p = PowerBox.read(), !Secret.powerKey.isEmpty else { return }
        power = p
    }

    /// true — код підійшов, false — не підійшов, nil — сервер не відповів (код не чіпаємо)
    @discardableResult
    func loadPower(background: Bool) async -> Bool? {
        // для автоперевірок і знімків у симуляторі: -demoPower 1 — розетка без сервера
        if UserDefaults.standard.string(forKey: "demoPower") == "1" { power = Power.demo(Date()); return true }
        let key = Secret.powerKey
        guard !key.isEmpty else { power = nil; return false }
        powerAt = Date().timeIntervalSince1970 * 1000
        guard let d = await Net.power(key), let p = try? JSONDecoder().decode(Power.self, from: d) else {
            if power?.till != nil { withAnimation(.easeOut(duration: 0.3)) { power?.silent = true } }   // збережене лишається, але чесно кажемо, що не перевірено
            return nil
        }
        // поки чекали відповіді, з датчика вийшли або ввели інший код — стара відповідь уже не потрібна
        guard Secret.powerKey == key else { return nil }
        // «Перевіряю датчик…» плавно стає справжнім станом, смуги доростають, вкладка не вискакує
        withAnimation(.easeOut(duration: 0.3)) { power = p.configured ? p : nil }
        // світло вдома зникло чи з'явилося (зокрема, поки програма була закрита) — віджети показують це одразу
        let mark = p.on.map { "\($0) \(p.since ?? 0)" } ?? "?"
        if UserDefaults.standard.string(forKey: "powerMark") != mark {
            UserDefaults.standard.set(mark, forKey: "powerMark")
            WidgetCenter.shared.reloadAllTimelines()
        }
        if p.configured { PowerBox.write(p, at: Date().timeIntervalSince1970 * 1000) } else { PowerBox.clear() }
        if !p.configured { if view == "power" { show("today") }; return false }
        await watchPower(p)
        guard let on = p.on, p.pending != true, let since = p.since else { return true }
        // сповіщення лише про нову зміну; першу відому зміну просто запам'ятовуємо
        let ud = UserDefaults.standard
        let last = ud.double(forKey: "powerSince")
        ud.set(since, forKey: "powerSince")
        guard background, last > 0, since > last, S.notif.on, S.notif.pw else { return true }
        let n = UNMutableNotificationContent()
        let at = Date(timeIntervalSince1970: since / 1000)
        n.title = on ? "Вдома дали світло" : "Вдома зникло світло"
        let when = powerWhen(at)   // фонове оновлення буває й зранку: «Вчора 22:10», а не просто «О 22:10»
        if K.dayDiff(Date(), at) == 0 { n.body = "О \(when)." } else { n.body = "\(when.prefix(1).uppercased())\(when.dropFirst())." }
        // як було відносно графіка першого графіка (дім) — так само, як у web push із сервера
        if let q = S.profiles.first?.q {
            let k = K.key(at)
            let offMin: Int? = on && last > 0 ? K.minute(at) - Int(((since - last) / 60000).rounded()) : nil
            let note = PowerCalc.note(PowerCalc.around(k) { self.schedFor(q, $0) }, min: K.minute(at), on: on, offMin: offMin)
            if !note.isEmpty { n.body += " " + note }
        }
        n.sound = Notifier.switchSound
        // у тишу не тривожимо: стан видно в програмі
        if Notifier.shared.inQuiet(S.notif.quiet, K.minute(Date())) { return true }
        try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "power", content: n, trigger: nil))
        return true
    }
}

extension Store {
    /// Як на сервері (powerWatch): «датчик не на зв'язку» і «вдома досі немає світла» — по одному разу, лише власнику з кодом
    func watchPower(_ p: Power) async {
        guard S.notif.on, S.notif.pw, !Notifier.shared.inQuiet(S.notif.quiet, K.minute(Date())) else { return }
        let ud = UserDefaults.standard, now = Date()
        if p.hb == true && p.on == nil, let seen = p.seen {
            if ud.double(forKey: "powerLostSeen") != seen {
                ud.set(seen, forKey: "powerLostSeen")
                await localNote("power-lost", "Датчик удома не на зв’язку",
                                "Останній сигнал: \(powerWhen(Date(timeIntervalSince1970: seen / 1000))). Перевірте, чи телефон на зарядці й має інтернет.")
            }
        }
        if p.on == false, let bat = p.bat, bat <= 15, let at = p.batAt, now.timeIntervalSince1970 * 1000 - at < 40 * 60000,
           let since = p.since, ud.double(forKey: "powerLowBatSince") != since {
            ud.set(since, forKey: "powerLowBatSince")
            await localNote("power-bat", "Телефон-датчик сідає: \(Int(bat))%",
                            "Світла вдома немає, і телефон працює від батареї. Коли він вимкнеться, про світло ви не дізнаєтесь.")
        }
        if p.on == false, let since = p.since, let q = S.profiles.first?.q {
            let k = K.key(now), m = K.minute(now)
            let sinceRel = m - Int(((now.timeIntervalSince1970 * 1000 - since) / 60000).rounded())
            if let l = PowerCalc.late(PowerCalc.around(k) { self.schedFor(q, $0) }, min: m, sinceRel: sinceRel) {
                let key = "\(k):\(l.end)"
                if ud.string(forKey: "powerLateKey") != key {
                    ud.set(key, forKey: "powerLateKey")
                    await localNote("power-late", "Вдома досі немає світла",
                                    "За графіком (черга \(q)) світло мало бути о \(fm(((l.end % 1440) + 1440) % 1440)), минуло \(l.late) хв.")
                }
            }
        }
    }
    private func localNote(_ id: String, _ title: String, _ body: String) async {
        let n = UNMutableNotificationContent()
        n.title = title; n.body = body; n.sound = .default
        try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: n, trigger: nil))
    }
}

struct PMatch: Codable, Equatable {
    var days: Int
    var s: [String: Double]
}

/// Рядок угорі: «Вдома світла немає · з 10:03 (3 год 17 хв)»
struct PowerPill: View {
    @EnvironmentObject var store: Store
    @AppStorage("powerShow") private var show = false
    let now: Date
    let ink: Color

    var body: some View {
        if show, let p = store.power {
            let tc = text(p)
            HStack(spacing: 7) {
                Circle().fill(tc.1).frame(width: 8, height: 8)
                Text(tc.0).font(AppFont.manrope(13, .bold)).monospacedDigit().contentTransition(.opacity)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.leading, 9).padding(.trailing, 11).padding(.vertical, 5)
            .background(Capsule().fill(ink.opacity(0.12)))
            .padding(.top, 9)
            .accessibilityElement(children: .combine)
        }
    }

    private func text(_ p: Power) -> (String, Color) {
        if p.till != nil { return (p.silent == true ? "Вдома: сервер не відповідає" : "Вдома: перевіряю датчик…", .gray) }
        guard let on = p.on else { return ("Вдома: датчик не на зв’язку" + (p.err.map { " · " + $0 } ?? ""), .gray) }
        if p.pending == true { return ("Вдома: датчик зник, перевіряю…", .gray) }
        var t = on ? "Вдома світло є" : "Вдома світла немає"
        if let s = p.since {
            let d = Date(timeIntervalSince1970: s / 1000)
            t += " · з " + powerWhen(d, now: now)
            if !on { t += " (" + durM(max(1, Int(now.timeIntervalSince(d) / 60))) + ")" }
        }
        return (t, on ? Color(hex: 0x2fb84f) : Color(hex: 0xe5484d))
    }
}

/// Розділ у «Налаштуваннях»: без коду — поле для коду, з кодом — стан і журнал
struct PowerCard: View {
    @EnvironmentObject var store: Store
    @AppStorage("powerShow") private var show = false
    @State private var code = ""
    @State private var bad = false
    @State private var busy = false
    @State private var saved = false     // код є, а відповіді сервера ще немає
    let canNotify: Bool

    var body: some View {
        H3(t: "Датчик світла вдома")
            .onAppear { saved = !Secret.powerKey.isEmpty }
        if store.power == nil {
            Card {
                Mute(t: "Чи є вдома світло насправді, за датчиком удома (телефон на зарядці або розумна розетка). Видно лише з кодом доступу.")
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    SecureField("Код доступу", text: $code)
                        .font(AppFont.manrope(16, .medium))
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .submitLabel(.done).onSubmit(connect)
                        .padding(.horizontal, 12).frame(height: 44)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.card2))
                        .accessibilityIdentifier("powerKey")
                    Button(action: connect) {
                        Text("Підключити").font(AppFont.manrope(15, .bold)).foregroundColor(.white)
                            .padding(.horizontal, 16).frame(height: 44)
                            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.b))
                    }
                    .buttonStyle(.plain).disabled(busy || code.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                .padding(.top, 10)
                if !bad && !busy && saved {
                    Mute(t: "Код уже збережено, але сервер зараз не відповідає. Стан з’явиться сам, щойно відповість.")
                        .fixedSize(horizontal: false, vertical: true).padding(.top, 8)
                }
                if bad {
                    Text("Код не підходить, або датчик ще не налаштовано на сервері.")
                        .font(AppFont.manrope(13, .medium)).foregroundColor(Color(hex: 0xe5484d)).padding(.top, 8)
                }
            }
        }
        if let p = store.power {
            Card {
                Mute(t: info(p)).fixedSize(horizontal: false, vertical: true).padding(.bottom, 4)
                SwRow(title: "Показувати вгорі", sub: "Чи є вдома світло насправді, за датчиком удома", on: $show)
                SwRow(title: "Сповіщати", sub: canNotify ? "Коли вдома зникає і з’являється світло. Приходять, коли iOS дає програмі оновитися у фоні" : "Спершу увімкніть сповіщення вгорі",
                      on: Binding(get: { store.S.notif.pw }, set: { store.S.notif.pw = $0; store.save() }), disabled: !canNotify)
                let O = p.outages.prefix(6)
                if O.isEmpty {
                    row(Text("Відключень за 14 днів не було").foregroundColor(Theme.mute), Text(""))
                } else {
                    ForEach(Array(O.enumerated()), id: \.offset) { _, o in
                        row(Text(powerWhen(o.0) + "–" + (o.1.map { K.tm($0) } ?? "зараз")).font(AppFont.manrope(14, .bold)),
                            Text(o.1.map { durM(max(1, Int($0.timeIntervalSince(o.0) / 60))) } ?? "триває").foregroundColor(Theme.mute))
                    }
                }
                // спільної папки немає (її не дав той, хто підписував), і віджет не бачить налаштувань програми:
                // код туди вставляють самі, копіюємо його одним дотиком
                if AppBox.folder == nil { Button {
                    // лише на цьому iPhone (не в спільний буфер з Mac чи iPad) і зникає з буфера за 10 хв
                    UIPasteboard.general.setItems([[UTType.utf8PlainText.identifier: Secret.powerKey]],
                                                  options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(600)])
                    Haptic.tap()
                    store.toast("Код скопійовано на 10 хв. Утримуйте віджет → «Змінити віджет» → вставте в «Код датчика вдома»")
                } label: {
                    Label("Скопіювати код для віджета", systemImage: "doc.on.doc")
                        .font(AppFont.manrope(15, .bold)).foregroundColor(Theme.ink)
                        .frame(maxWidth: .infinity).frame(height: 44)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.card2))
                }
                .buttonStyle(.plain).padding(.top, 10).accessibilityIdentifier("copyPowerKey") }
                Button {
                    Secret.powerKey = ""; saved = false
                    show = false; store.S.notif.pw = false; store.save(); store.power = nil; PowerBox.clear()   // save прибирає код і з віджетів
                    Live.sync(store)   // стан дому зникає і з екрана блокування одразу
                    if store.view == "power" { store.show("today") }
                } label: {
                    Text("Вийти з датчика на цьому iPhone").font(AppFont.manrope(14, .medium)).foregroundColor(Theme.mute).underline()
                }
                .buttonStyle(.plain).frame(maxWidth: .infinity).padding(.top, 10)
            }
        }
    }

    @MainActor private func connect() {
        let c = code.trimmingCharacters(in: .whitespaces)
        guard !c.isEmpty, !busy else { return }
        busy = true
        // не підійшов новий код чи мовчить сервер — повертаємо той, що вже був збережений
        let old = Secret.powerKey
        Secret.powerKey = c
        Task {
            let ok = await store.loadPower(background: false)
            busy = false
            switch ok {
            case true?: code = ""; bad = false; show = true; store.toast("Датчик підключено")
            case false?: bad = true; Secret.powerKey = old; saved = !old.isEmpty
            case nil: Secret.powerKey = old; saved = !old.isEmpty; store.toast("Сервер не відповідає. Спробуйте ще раз")
            }
            store.shareWidgets()
        }
    }

    private func info(_ p: Power) -> String {
        if p.src == "phone" {
            var s = "Сигнал від телефона вдома: приходить за кілька секунд після зміни."
            if let e = p.err { s += " " + e + "." }
            if let b = p.bat { s += " Заряд телефона: \(Int(b))%" + (p.batAt.map { " (о " + K.tm(Date(timeIntervalSince1970: $0 / 1000)) + ")" } ?? "") + "." }
            s += p.hb == true ? " Телефон щоразу підтверджує зв’язок: якщо замовкне на 40 хв, прийде сповіщення."
                              : " Щоб знати, коли телефон замовк, додайте в MacroDroid сигнал раз на 15 хв (без «on»)."
            if let q = store.S.profiles.first?.q, let sg = PowerCalc.suggest(p.match, cur: q) { s += " " + sg }
            return s
        }
        var s = p.name.map { "Розетка «\($0)». " } ?? ""
        if let e = p.err { s += e + "." }
        else if p.on == nil { s += p.seen.map { "Остання вдала перевірка о " + powerWhen(Date(timeIntervalSince1970: $0 / 1000)) + "." } ?? "Розетку ще не перевіряли." }
        else { s += "Сервер питає хмару TP-Link щохвилини, відключення видно за 2–3 хв." }
        return s
    }

    private func row(_ a: Text, _ b: Text) -> some View {
        HStack { a; Spacer(); b.font(AppFont.manrope(14, .medium)) }
            .monospacedDigit()
            .padding(.vertical, 9)
            .overlay(alignment: .top) { Theme.line.frame(height: 1) }
    }
}

// MARK: - Вкладка «Вдома»: по днях — коли світла справді не було (за розеткою) і що казав графік

struct PowerDay: Equatable {
    var key: String
    var label: String
    var off: [[Int]]       // хвилини від півночі, коли світла не було
    var unk: [[Int]]       // невідомо: до першого запису журналу і ще не настало
    var sched: [[Int]]?    // відключення за графіком черги
    var offMin: Int
    var schedMin: Int?
    var events: [PowerEvent] = []
    /// датчик мовчав увесь день: не можна казати ні «було», ні «не було»
    var blind: Bool { unk.reduce(0) { $0 + $1[1] - $1[0] } >= 1440 }
}

/// одне відключення вдома: з якої по яку хвилину доби, чи ще триває, і як воно відносно графіка
struct PowerEvent: Equatable {
    var s: Int
    var e: Int
    var ongoing: Bool
    var note: String
}

enum PowerCalc {
    /// до 7 днів, найновіший перший; sched(key) — графік черги на день
    static func days(_ p: Power, now: Date, sched: (String) -> [[Int]]?) -> [PowerDay] {
        let log = (p.log ?? []).filter { $0.count == 2 }.sorted { $0[0] < $1[0] }
        let nowMs = now.timeIntervalSince1970 * 1000
        // датчик не на зв'язку: що було після останнього сигналу, невідомо
        // так само після запуску: збережене правдиве лише до часу, коли його отримали
        let end = p.till.map { min(nowMs, $0) } ?? (p.on == nil ? min(nowMs, p.seen ?? nowMs) : nowMs)
        let from = log.first?[0] ?? p.since ?? p.seen ?? nowMs
        var spans: [(Double, Double)] = [], o: Double? = nil
        for x in log { if x[1] == 0 { o = x[0] } else if let a = o { spans.append((a, x[0])); o = nil } }
        if let a = o { spans.append((a, end)) }
        else if p.on == false, let s = p.since, !spans.contains(where: { $0.1 == nowMs }) { spans.append((s, nowMs)) }

        var out: [PowerDay] = []
        for i in 0..<7 {
            let d = K.addDays(now, -i), k = K.key(d)
            let a = K.at(k, 0).timeIntervalSince1970 * 1000, b = K.at(k, 1440).timeIntervalSince1970 * 1000
            if b <= from { break }
            func toM(_ t: Double) -> Int { max(0, min(1440, Int(((t - a) / 60000).rounded()))) }
            var unk: [[Int]] = [], off: [[Int]] = [], m = 0
            if from > a { unk.append([0, toM(from)]) }
            if end < b { unk.append([toM(end), 1440]) }
            for (x, y) in spans where y > a && x < b {
                let s1 = toM(max(x, a)), s2 = toM(min(y, b))
                if s2 > s1 { off.append([s1, s2]); m += s2 - s1 }
            }
            let sc = sched(k)
            let lim = end < b ? toM(end) : 1440, st0 = from > a ? toM(from) : 0
            var sm: Int? = nil
            if let sc = sc {
                var n = 0
                for o in sc where o.count == 2 { n += max(0, min(o[1], lim) - max(o[0], st0)) }
                sm = n
            }
            let dp = K.parts(d)
            let label = i == 0 ? "Сьогодні" : i == 1 ? "Вчора" : "\(K.DN[(dp.weekday ?? 1) - 1]), \(dp.day ?? 0) \(K.MN[(dp.month ?? 1) - 1])"
            var ev: [PowerEvent] = []
            for o in off {
                let ongoing = nowMs < b && o[1] >= toM(nowMs)
                ev.append(PowerEvent(s: o[0], e: o[1], ongoing: ongoing, note: PowerCalc.match(o, sc)))
            }
            out.append(PowerDay(key: k, label: label, off: off, unk: unk, sched: sc, offMin: m, schedMin: sm, events: ev.reversed()))
        }
        return out
    }

    /// відключення вдома [s, e] проти графіка дня: «за графіком», «частково за графіком», «не за графіком»
    static func match(_ o: [Int], _ sched: [[Int]]?) -> String {
        guard let sc = sched else { return "" }
        let len = max(1, o[1] - o[0])
        var ov = 0
        for x in sc where x.count == 2 { ov += max(0, min(o[1], x[1]) - max(o[0], x[0])) }
        if ov * 10 >= len * 8 { return "за графіком" }
        if ov > 0 { return "частково за графіком" }
        return "не за графіком"
    }

    /// відключення навколо дня (учора −1440, сьогодні, завтра +1440), стики злиті — як outsAround на сервері
    static func around(_ key: String, sched: (String) -> [[Int]]?) -> [[Int]] {
        let d = K.at(key, 0)
        var all: [[Int]] = []
        for (dd, sh) in [(K.addDays(d, -1), -1440), (d, 0), (K.addDays(d, 1), 1440)] {
            for o in sched(K.key(dd)) ?? [] where o.count == 2 { all.append([o[0] + sh, o[1] + sh]) }
        }
        all.sort { $0[0] < $1[0] }
        var m: [[Int]] = []
        for o in all { if let l = m.last, o[0] <= l[1] { m[m.count - 1][1] = max(l[1], o[1]) } else { m.append(o) } }
        return m
    }

    /// «На 40 хв раніше за графіком.» — те саме, що scheduleNote на сервері
    /// offMin — коли світло зникло (для «дали»): після кінця відключення за графіком — значить, воно було позапланове
    /// інша черга, що помітно краще збігається з відключеннями вдома (як queueSuggest на сервері)
    static func suggest(_ m: PMatch?, cur: String) -> String? {
        guard let m, m.days >= 3, let best = m.s.max(by: { $0.value < $1.value }) else { return nil }
        let c = m.s[cur] ?? 0
        guard best.key != cur, best.value >= 0.5, best.value - c >= 0.2 else { return nil }
        return "Схоже, ваш дім у черзі \(best.key): за \(m.days) дн. відключення вдома збіглися з нею на \(Int((best.value * 100).rounded()))%, а з чергою \(cur) — на \(Int((c * 100).rounded()))%."
    }

    /// світла немає з sinceRel, а за графіком воно мало з'явитися 15–60 хв тому (як promiseLate на сервері)
    static func late(_ outs: [[Int]], min: Int, sinceRel: Int) -> (end: Int, late: Int)? {
        if outs.contains(where: { min >= $0[0] && min < $0[1] }) { return nil }
        guard let e = outs.filter({ $0[1] <= min - 15 && min - $0[1] <= 60 && sinceRel < $0[1] }).last else { return nil }
        return (e[1], min - e[1])
    }

    static func note(_ outs: [[Int]], min: Int, on: Bool, offMin: Int? = nil) -> String {
        let near = 10, far = 180
        let inside = outs.first { min >= $0[0] && min < $0[1] }
        if on {
            if let i = inside { return i[1] - min <= near ? "За графіком." : "На \(durM(i[1] - min)) раніше за графіком." }
            if let e = outs.last(where: { $0[1] <= min && min - $0[1] <= far }) {
                if let o = offMin, o >= e[1] { return "Не за графіком." }
                return min - e[1] <= near ? "За графіком." : "На \(durM(min - e[1])) пізніше за графіком." }
            return ""
        }
        if let i = inside { return min - i[0] <= near ? "За графіком." : "На \(durM(min - i[0])) пізніше за графіком." }
        if let n = outs.first(where: { $0[0] > min }) {
            if n[0] - min <= near { return "За графіком." }
            if n[0] - min <= far { return "На \(durM(n[0] - min)) раніше за графіком." }
        }
        return "Не за графіком."
    }
}

extension Store {
    /// графік черги на день: з поточного документа, інакше з історії
    func schedFor(_ q: String, _ k: String) -> [[Int]]? { dayMap(q)[k]?.off ?? S.hist[k]?[q] }
}

/// Смужка доби: години, відомі проміжки жовті (світло було) і сині (не було); невідоме — сіре тло
struct PowerStrip: View {
    let d: PowerDay
    var height: CGFloat = 26
    var body: some View {
        GeometryReader { g in
            let w = g.size.width
            ZStack(alignment: .leading) {
                Theme.line
                ForEach(Array(known.enumerated()), id: \.offset) { _, u in seg(u, w, Theme.y, minW: 0) }
                ForEach(Array(d.off.enumerated()), id: \.offset) { _, u in seg(u, w, Theme.b, minW: 3) }
                HourLines()
            }
        }
        .frame(height: height)
        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
    }
    /// відомий проміжок = доба мінус невідоме
    private var known: [[Int]] {
        var a = 0, out: [[Int]] = []
        for u in d.unk.sorted(by: { $0[0] < $1[0] }) { if u[0] > a { out.append([a, u[0]]) }; a = max(a, u[1]) }
        if a < 1440 { out.append([a, 1440]) }
        return out
    }
}

/// Графік черги тією ж мовою: жовте — світло за графіком, синє — відключення
struct SchedStrip: View {
    let off: [[Int]]?
    var body: some View {
        GeometryReader { g in
            let w = g.size.width
            ZStack(alignment: .leading) {
                if off == nil { Theme.line } else { Theme.y.opacity(0.7) }
                ForEach(Array((off ?? []).enumerated()), id: \.offset) { _, u in seg(u, w, Theme.b, minW: 2) }
                HourLines()
            }
        }
        .frame(height: 14)
        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
    }
}

private func seg(_ u: [Int], _ w: CGFloat, _ c: Color, minW: CGFloat) -> some View {
    Rectangle().fill(c)
        .frame(width: max(minW, w * CGFloat(u[1] - u[0]) / 1440))
        .offset(x: w * CGFloat(u[0]) / 1440)
}

/// тонкі лінії кожні 3 год — щоб на око знаходити час
struct HourLines: View {
    var body: some View {
        GeometryReader { g in
            ForEach(1..<8, id: \.self) { i in
                Rectangle().fill(Color.black.opacity(0.18)).frame(width: 1)
                    .offset(x: g.size.width * CGFloat(i) / 8)
            }
        }
        .allowsHitTesting(false)
    }
}

/// Один день: «Вдома» і «Графік» одна під одною, години, список відключень
struct PowerDayRow: View {
    let d: PowerDay
    @State private var minute: Int? = nil
    var body: some View {
        Card {
            header.frame(maxWidth: .infinity, minHeight: 40, alignment: .topLeading).padding(.bottom, 8)
            VStack(spacing: 6) {
                lane("Вдома") { PowerStrip(d: d).accessibilityElement().accessibilityLabel(axLabel).accessibilityIdentifier("powerBar")
                    .accessibilityHint("Торкніться, щоб побачити час і стан у цьому місці") }
                lane("Графік") { SchedStrip(off: d.sched).accessibilityHidden(true) }
            }
            .overlay { PowerScrub(d: d, minute: $minute).padding(.leading, 58) }
            HStack(spacing: 0) {
                Color.clear.frame(width: 58)
                Ticks().font(AppFont.manrope(11, .medium))
            }
            if !d.events.isEmpty {
                VStack(spacing: 0) {
                    ForEach(Array(d.events.enumerated()), id: \.offset) { _, e in eventRow(e) }
                }
                .padding(.top, 8)
            }
        }
        .padding(.top, 12)
    }
    /// Заголовок картки; після торкання смуги — час і стан у цьому місці (не закриває смуги)
    @ViewBuilder private var header: some View {
        if let t = minute {
            let tp = PowerScrub.tip(d, t)
            VStack(alignment: .leading, spacing: 2) {
                Text(tp.0).font(AppFont.manrope(15, .bold)).monospacedDigit().accessibilityIdentifier("powerTip")
                if !tp.1.isEmpty { Text(tp.1).font(AppFont.manrope(13, .medium)).foregroundColor(Theme.mute).monospacedDigit() }
            }
            .lineLimit(1).minimumScaleFactor(0.8)
            .transition(.opacity)
        } else {
            HStack(alignment: .firstTextBaseline) {
                Text(d.label).font(AppFont.manrope(16, .bold))
                Spacer()
                Text(d.blind ? "немає даних" : d.offMin > 0 ? "без світла " + durM(d.offMin) : "світло було весь час")
                    .font(AppFont.manrope(13, .bold)).foregroundColor(d.offMin > 0 ? Theme.ink : Theme.mute).monospacedDigit()
            }
            .transition(.opacity)
        }
    }
    private func lane<C: View>(_ t: String, @ViewBuilder _ c: () -> C) -> some View {
        HStack(spacing: 8) {
            Text(t).font(AppFont.manrope(12, .bold)).foregroundColor(Theme.mute).frame(width: 50, alignment: .leading)
            c()
        }
    }
    private func eventRow(_ e: PowerEvent) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Circle().fill(Theme.b).frame(width: 8, height: 8)
            VStack(alignment: .leading, spacing: 1) {
                Text(fm(e.s) + "–" + (e.ongoing ? "зараз" : fm(e.e))).font(AppFont.manrope(15, .bold)).monospacedDigit()
                if !e.note.isEmpty { Text(e.note).font(AppFont.manrope(12, .medium)).foregroundColor(Theme.mute) }
            }
            Spacer()
            Text(e.ongoing ? "триває " + durM(max(1, e.e - e.s)) : durM(max(1, e.e - e.s)))
                .font(AppFont.manrope(14, .medium)).foregroundColor(Theme.mute).monospacedDigit()
        }
        .padding(.vertical, 8)
        .overlay(alignment: .top) { Theme.line.frame(height: 1) }
    }
    private var axLabel: String {
        if d.blind { return d.label + ": немає даних" }
        if d.off.isEmpty { return d.label + ": світло було" }
        let parts: [String] = d.off.map { (o: [Int]) -> String in fm(o[0]) + "–" + fm(o[1]) }
        return d.label + ": без світла " + parts.joined(separator: ", ")
    }
}

/// Вкладка «Вдома» — з'являється лише з кодом доступу
struct PowerView: View {
    @EnvironmentObject var store: Store
    var body: some View {
        TimelineView(Beat(60)) { ctx in
            content(ctx.date.live)
        }
    }
    @ViewBuilder private func content(_ now: Date) -> some View {
        let days = dayList(now)
        VStack(alignment: .leading, spacing: 0) {
            H2(t: "Світло вдома")
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                BeatDot(color: dotColor, on: live).alignmentGuide(.firstTextBaseline) { $0[.bottom] }
                Mute(t: status(now)).contentTransition(.opacity).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 6)
            if days.isEmpty {
                Mute(t: "Даних ще немає: датчик тільки підключили.").padding(.top, 14)
            } else {
                totals(days)
                legend
                ForEach(days, id: \.key) { PowerDayRow(d: $0) }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("powerView")
    }
    /// датчик на зв'язку і стан відомий
    private var live: Bool { store.power?.on != nil && store.power?.pending != true }
    private var dotColor: Color { !live ? .gray : store.power?.on == true ? Color(hex: 0x2fb84f) : Color(hex: 0xe5484d) }
    private func dayList(_ now: Date) -> [PowerDay] {
        guard let p = store.power else { return [] }
        let q = store.cur.q, st = store
        return PowerCalc.days(p, now: now, sched: { k in st.schedFor(q, k) })
    }
    private func status(_ now: Date) -> String {
        guard let p = store.power else { return "" }
        if let t = p.till {
            return p.silent == true ? "Сервер не відповідає. Показано дані станом на \(powerWhen(Date(timeIntervalSince1970: t / 1000), now: now))." : "Перевіряю датчик…"
        }
        guard let on = p.on else { return "Датчик не на зв’язку" + (p.err.map { ": " + $0 } ?? "") + "." }
        let s = p.since.map { " з " + powerWhen(Date(timeIntervalSince1970: $0 / 1000), now: now) } ?? ""
        var t = (on ? "Зараз світло є" : "Зараз світла немає") + s + ". Порівняння з графіком «\(store.pname(store.cur))» (черга \(store.cur.q))."
        if let q = store.S.profiles.first?.q, let sg = PowerCalc.suggest(p.match, cur: q) { t += " " + sg }
        return t
    }
    private func totals(_ days: [PowerDay]) -> some View {
        let t = days.reduce(0) { $0 + $1.offMin }, s = days.reduce(0) { $0 + ($1.schedMin ?? 0) }
        return HStack(spacing: 10) {
            tile(t > 0 ? durM(t) : "0 хв", days.count == 1 ? "вдома без світла сьогодні" : "вдома без світла за\u{00a0}\(days.count)\u{00a0}дн.")
            tile(durM(s), "мало бути за графіком")
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.top, 12)
    }
    private func tile(_ v: String, _ l: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(v).font(AppFont.manrope(20, .bold)).monospacedDigit()
            Text(l).font(AppFont.manrope(13, .medium)).foregroundColor(Theme.mute)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.card))
    }
    private var legend: some View {
        HStack(spacing: 14) {
            key(Theme.y, "світло є"); key(Theme.b, "світла немає"); key(Theme.line, "ще невідомо")
        }
        .padding(.top, 14)
    }
    private func key(_ c: Color, _ t: String) -> some View {
        HStack(spacing: 6) { RoundedRectangle(cornerRadius: 3).fill(c).frame(width: 12, height: 12); Text(t).font(AppFont.manrope(13, .medium)).foregroundColor(Theme.mute) }
    }
}


/// Торкання смуг «Вдома»/«Графік» або рух по них пальцем: над ним час (крок 5 хв) і стан, як на смузі дня.
struct PowerScrub: View {
    let d: PowerDay
    @Binding var minute: Int?
    @State private var hideTick = 0

    static func tip(_ d: PowerDay, _ t: Int) -> (String, String) {
        let hit = { (l: [[Int]]) in l.first(where: { t >= $0[0] && t < $0[1] }) }
        let home: String
        if hit(d.unk) != nil { home = "ще невідомо" }
        else if let o = hit(d.off) { home = "світла не було " + fm(o[0]) + "–" + fm(o[1]) }
        else { home = "світло було" }
        var sch = ""
        if let s = d.sched {
            if let z = hit(s) { sch = "за графіком відключення " + fm(z[0]) + "–" + fm(z[1]) } else { sch = "за графіком світло" }
        }
        return (fm(t) + " · " + home, sch)
    }

    private func touch(_ part: CGFloat, _ phase: ScrubArea.Phase) {
        let t = scrubMinute(part, step: 5)
        hideTick += 1
        switch phase {
        case .tap:
            Haptic.tap()
            withAnimation(.easeOut(duration: 0.15)) { minute = (minute == t ? nil : t) }
        case .move:
            if minute != t {
                let half = minute.map { $0 / 30 }
                if minute == nil { withAnimation(.easeOut(duration: 0.15)) { minute = t } } else { minute = t }
                if half != t / 30 { Haptic.select() }   // раз на пів години, а не на кожні 5 хв
            }
            return   // поки палець на смузі, підказка не ховається
        case .end: break
        }
        let tick = hideTick
        DispatchQueue.main.asyncAfter(deadline: .now() + (phase == .tap ? 6 : 3)) {
            if tick == hideTick { withAnimation(.easeIn(duration: 0.2)) { minute = nil } }
        }
    }

    var body: some View {
        GeometryReader { g in
            let w = g.size.width
            ZStack(alignment: .topLeading) {
                ScrubArea(on: touch)
                    .accessibilityHidden(true)
                if let t = minute {
                    Rectangle().fill(Theme.ink).frame(width: 2, height: g.size.height)
                        .offset(x: CGFloat(t) / 1440 * w - 1)
                        .allowsHitTesting(false)
                }
            }
        }
        .clipped()
    }
}
