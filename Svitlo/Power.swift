import SwiftUI
import UserNotifications

// Датчик світла вдома: розетка Tapo P110, яку перевіряє сервер (Verozguf/Svitlo, src/tapo.js).
// Програма читає /api/power лише з кодом доступу (UserDefaults powerKey = секрет POWER_KEY на сервері):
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

extension Store {
    /// true — код підійшов, false — не підійшов, nil — сервер не відповів (код не чіпаємо)
    @discardableResult
    func loadPower(background: Bool) async -> Bool? {
        let key = UserDefaults.standard.string(forKey: "powerKey") ?? ""
        guard !key.isEmpty, let url = URL(string: SITE + "/api/power") else { power = nil; return false }
        var req = URLRequest(url: url)
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.timeoutInterval = 15
        // код може бути кирилицею, а заголовок — лише латиниця: кодуємо, як і сайт (encodeURIComponent)
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.!~*'()")
        req.setValue(key.addingPercentEncoding(withAllowedCharacters: allowed) ?? key, forHTTPHeaderField: "x-power-key")
        guard let r = try? await URLSession.shared.data(for: req),
              (r.1 as? HTTPURLResponse)?.statusCode == 200,
              let p = try? JSONDecoder().decode(Power.self, from: r.0) else { return nil }
        power = p.configured ? p : nil
        if !p.configured { return false }
        guard let on = p.on, p.pending != true, let since = p.since else { return true }
        // сповіщення лише про нову зміну; першу відому зміну просто запам'ятовуємо
        let ud = UserDefaults.standard
        let last = ud.double(forKey: "powerSince")
        ud.set(since, forKey: "powerSince")
        guard background, last > 0, since > last, S.notif.on, S.notif.pw else { return true }
        let n = UNMutableNotificationContent()
        let at = Date(timeIntervalSince1970: since / 1000)
        n.title = on ? "Вдома дали світло" : "Вдома зникло світло"
        n.body = on ? "О \(K.tm(at))." : "Розетка Tapo не на зв’язку з \(K.tm(at))."
        n.sound = Notifier.switchSound
        // у тишу не тривожимо: стан видно в програмі
        if Notifier.shared.inQuiet(S.notif.quiet, K.minute(Date())) { return true }
        try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "power", content: n, trigger: nil))
        return true
    }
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
                Text(tc.0).font(AppFont.manrope(13, .bold)).monospacedDigit()
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.leading, 9).padding(.trailing, 11).padding(.vertical, 5)
            .background(Capsule().fill(ink.opacity(0.12)))
            .padding(.top, 9)
            .accessibilityElement(children: .combine)
        }
    }

    private func text(_ p: Power) -> (String, Color) {
        guard let on = p.on else { return ("Вдома: розетка не на зв’язку" + (p.err.map { " · " + $0 } ?? ""), .gray) }
        if p.pending == true { return ("Вдома: розетка зникла, перевіряю…", .gray) }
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
    let canNotify: Bool

    var body: some View {
        H3(t: "Датчик світла вдома")
        if store.power == nil {
            Card {
                Mute(t: "Чи є вдома світло насправді, за розумною розеткою. Видно лише з кодом доступу.")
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
                if bad {
                    Text("Код не підходить, або розетку ще не налаштовано на сервері.")
                        .font(AppFont.manrope(13, .medium)).foregroundColor(Color(hex: 0xe5484d)).padding(.top, 8)
                }
            }
        }
        if let p = store.power {
            Card {
                Mute(t: info(p)).fixedSize(horizontal: false, vertical: true).padding(.bottom, 4)
                SwRow(title: "Показувати вгорі", sub: "Чи є вдома світло насправді, за розеткою Tapo", on: $show)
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
                Button {
                    UserDefaults.standard.removeObject(forKey: "powerKey")
                    show = false; store.S.notif.pw = false; store.save(); store.power = nil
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
        UserDefaults.standard.set(c, forKey: "powerKey")
        Task {
            let ok = await store.loadPower(background: false)
            busy = false
            switch ok {
            case true?: code = ""; bad = false; show = true; store.toast("Датчик підключено")
            case false?: bad = true; UserDefaults.standard.removeObject(forKey: "powerKey")
            case nil: UserDefaults.standard.removeObject(forKey: "powerKey"); store.toast("Сервер не відповідає. Спробуйте ще раз")
            }
        }
    }

    private func info(_ p: Power) -> String {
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
