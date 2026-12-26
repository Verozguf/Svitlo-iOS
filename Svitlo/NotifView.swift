import SwiftUI
import UserNotifications
import UIKit

// Вкладка «Налаштування»: сповіщення, відлік, режим тиші, віджет, оформлення
struct NotifView: View {
    @EnvironmentObject var store: Store
    @State private var qFrom = Date()
    @State private var qTo = Date()
    @State private var picking = false
    @State private var pickTitle = ""
    @State private var pickVal = Date()
    @State private var pickSet: (Date) -> Void = { _ in }

    @State private var icon = UIApplication.shared.alternateIconName ?? ""
    @State private var winterOff = UserDefaults.standard.bool(forKey: "winterOff")
    @State private var keepMoving = UserDefaults.standard.bool(forKey: KEEP_MOVING)

    private var calmRow: some View {
        SwRow(title: "Зупиняти анімації в енергозбереженні", sub: "Якщо вимкнути, вони йтимуть і тоді, але заряд сідатиме швидше", on: Binding(
            get: { !keepMoving },
            set: { v in
                keepMoving = !v
                UserDefaults.standard.set(!v, forKey: KEEP_MOVING)
                NotificationCenter.default.post(name: calmChanged, object: nil)
            }))
    }

    var body: some View {
        let N = store.S.notif
        let off = !(N.on && store.notifStatus == 1)
        VStack(alignment: .leading, spacing: 0) {
            H2(t: "Налаштування")
            H3(t: "Сповіщення")
            Mute(t: "Програма надішле повідомлення, навіть коли вона закрита.")
                .padding(.bottom, 14)
            state
            if !off { NotifHealth() }

            Card {
                Mute(t: "Попереджати перед відключенням").padding(.bottom, 4)
                Seg(items: [(0, "Ні"), (15, "15 хв"), (30, "30 хв"), (60, "1 год")], sel: bind(\.lead))
                    .padding(.vertical, 10)
                    .saturation(off ? 0.3 : 1)
                changeRows
                SwRow(title: "Світло вимкнули / дали", sub: "У момент зміни — скільки триватиме і коли наступна", on: bind(\.flip))
            }
            .padding(.top, 12)

            WhenCard()
            BotCard()

            let island = Live.hasIsland
            H3(t: island ? "Динамічний острів" : "Екран блокування")
            Card {
                SwRow(title: island ? "Відлік у Динамічному острові" : "Відлік на екрані блокування",
                      sub: island ? "І на екрані блокування: стан світла й таймер до зміни для графіка, вибраного вгорі"
                                  : "Стан світла й таймер до зміни для графіка, вибраного вгорі. Динамічного острова на цьому iPhone немає, тож відлік видно на екрані блокування і в Центрі сповіщень",
                      on: Binding(
                    get: { store.S.notif.live },
                    set: { v in
                        store.S.notif.live = v; store.save()
                        if let err = Live.sync(store, force: true) {
                            store.S.notif.live = false; store.save()
                            store.toast(err)
                        } else if v {
                            store.toast(island ? "Відлік з'явиться в Динамічному острові" : "Відлік з'явиться на екрані блокування")
                        }
                    }), top: false)
                if island { LivePreview().padding(.top, 6).padding(.bottom, 8) }
                if !Live.supported {
                    Mute(t: "Потрібна iOS 16.2 або новіша і дозвіл: Параметри iPhone → Світло → Live Activities.", size: 13).padding(.bottom, 6)
                }
            }

            H3(t: "Режим тиші")
            Card {
                SwRow(title: "Не турбувати", sub: "У вибраний час сповіщення не приходять", on: bindQ(\.on), top: false)
                HStack(spacing: 8) {
                    tbox("З", $qFrom) { store.S.notif.quiet.from = K.minute($0); saveN() }
                    tbox("До", $qTo) { store.S.notif.quiet.to = K.minute($0); saveN() }
                }
                .padding(.top, 2).padding(.bottom, 10)
                .opacity(N.quiet.on ? 1 : 0.5)
                .disabled(!N.quiet.on)
                quietHint(N.quiet)
            }
            .saturation(off ? 0.3 : 1)

            H3(t: "Для яких графіків")
            Card {
                ForEach(Array(store.S.profiles.enumerated()), id: \.element.id) { i, p in
                    SwRow(title: store.pname(p), sub: "Черга \(p.q)", on: Binding(
                        get: { p.on },
                        set: { v in if let k = store.S.profiles.firstIndex(where: { $0.id == p.id }) { store.S.profiles[k].on = v; saveN() } }),
                          top: i > 0)
                }
            }
            if !off {
                BigButton(action: { Notifier.shared.test(store) }) { Text("Надіслати тестове сповіщення") }
                    .padding(.top, 14)
            }
            Fold(t: "Як додати віджет") { WidgetCard() }

            Fold(t: "Як додати в Пункт керування") {
              Card {
                Mute(t: "Стан світла й час наступної зміни одним свайпом, не відкриваючи програму. Потрібна iOS 18 або новіша.").padding(.bottom, 8)
                Text("1. Відкрийте Пункт керування і торкніться «+» вгорі ліворуч.\n2. «Додати елемент керування» → знайдіть «Світло».\n\(AppBox.folder == nil ? "3. Виберіть чергу й назву." : "3. Готово: кнопка показує перший графік із програми. Щоб вибрати інший, вимкніть у ній «Брати з програми».")")
                    .font(AppFont.manrope(15, .bold)).fixedSize(horizontal: false, vertical: true)
              }
            }

            Fold(t: "Світло на Apple Watch") { WatchCard() }

            PowerCard(canNotify: !off)

            H3(t: "Оформлення")
            Seg(items: [("auto", "Авто"), ("light", "Світла"), ("dark", "Темна")], sel: Binding(
                get: { store.S.theme },
                set: { v in withAnimation(.easeInOut(duration: 0.35)) { store.S.theme = v }; store.save() }))

            Card {
                SwRow(title: "Зимове оформлення", sub: "Сніг, гірлянда й павербанк з грудня по лютий", on: Binding(
                    get: { !winterOff },
                    set: { v in
                        withAnimation(.easeInOut(duration: 0.35)) {
                            winterOff = !v
                            UserDefaults.standard.set(!v, forKey: "winterOff")
                            store.shareWidgets()
                            store.objectWillChange.send()
                        }
                    }), top: false)
                calmRow
            }
            .padding(.top, 12)

            if UIApplication.shared.supportsAlternateIcons {
                Mute(t: "Іконка програми").padding(.top, 14).padding(.bottom, 6)
                Seg(items: [("", "Звичайна"), ("AppIconWinter", "Зимова")], sel: Binding(
                    get: { icon },
                    set: { v in
                        icon = v
                        UIApplication.shared.setAlternateIconName(v.isEmpty ? nil : v) { e in
                            if e != nil { Task { @MainActor in icon = UIApplication.shared.alternateIconName ?? ""; store.toast("Не вдалося змінити іконку") } }
                        }
                    }))
            }

            UpdateCard()
            SignCard()

            Mute(t: appVersion, size: 13)
                .frame(maxWidth: .infinity)
                .padding(.top, 28).padding(.bottom, 8)
        }
        .sheet(isPresented: $picking) {
            TimeSheet(title: pickTitle, val: $pickVal) { pickSet(pickVal); picking = false }
        }
        .onAppear {
            qFrom = K.at(K.key(Date()), store.S.notif.quiet.from)
            qTo = K.at(K.key(Date()), store.S.notif.quiet.to)
            Task { await updateStatus() }
        }
    }

    /// Про ці зміни може писати бот (BotCard): тоді програма їх не повторює
    @ViewBuilder private var changeRows: some View {
        let bot = store.S.notif.bot
        SwRow(title: "Графік змінено", sub: bot ? "Пише бот у Telegram" : "Коли обленерго змінює години на сьогодні чи завтра", on: bind(\.chg), disabled: bot)
        SwRow(title: "Графік на завтра", sub: bot ? "Пише бот у Telegram" : "Щойно його опублікують, зазвичай увечері", on: bind(\.tmr), disabled: bot)
    }

    /// «Світло 1.0.1.3 (збірка 105)» з Info.plist
    private var appVersion: String {
        let i = Bundle.main.infoDictionary
        let v = i?["CFBundleShortVersionString"] as? String ?? "—"
        let b = i?["CFBundleVersion"] as? String ?? ""
        return "Світло \(v)" + (b.isEmpty ? "" : " (збірка \(b))")
    }

    @ViewBuilder
    private var state: some View {
        switch store.notifStatus {
        case 2:
            Card {
                Text("Сповіщення заборонено.").font(AppFont.manrope(16, .extraBold))
                Mute(t: "Відкрийте Параметри iPhone → Сповіщення → Світло і дозвольте їх.")
                OpenSettings().padding(.top, 10)
            }
        default:
            if store.S.notif.on && store.notifStatus == 1 {
                BigButton(action: { Notifier.shared.disable(store) }) { Text("Вимкнути сповіщення") }
                Mute(t: "Сповіщення увімкнено на цьому пристрої").frame(maxWidth: .infinity).padding(.top, 8)
            } else {
                BigButton(kind: .primary, action: { Task { await Notifier.shared.enable(store); await updateStatus() } }) { Text("Увімкнути сповіщення") }
            }
        }
    }

    private func updateStatus() async {
        let s = await Notifier.shared.refreshStatus()
        store.notifStatus = s == .denied ? 2 : (s == .authorized || s == .provisional || s == .ephemeral) ? 1 : 0
    }

    private func saveN() {
        store.save()
        Notifier.shared.reschedule(store)
    }

    private func bind<T>(_ kp: WritableKeyPath<NotifS, T>) -> Binding<T> {
        Binding(get: { store.S.notif[keyPath: kp] }, set: { store.S.notif[keyPath: kp] = $0; saveN() })
    }
    private func bindQ<T>(_ kp: WritableKeyPath<Quiet, T>) -> Binding<T> {
        Binding(get: { store.S.notif.quiet[keyPath: kp] }, set: { v in withAnimation(.easeInOut(duration: 0.2)) { store.S.notif.quiet[keyPath: kp] = v }; saveN() })
    }

    private func tbox(_ l: String, _ b: Binding<Date>, set: @escaping (Date) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(l).font(AppFont.manrope(14, .bold)).foregroundColor(Theme.mute)
            Button {
                pickTitle = l == "З" ? "Тиша з" : "Тиша до"
                pickVal = b.wrappedValue
                pickSet = { v in b.wrappedValue = v; set(v) }
                picking = true
            } label: {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.card2)
                    RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Theme.line, lineWidth: 1)
                    Text(K.tm(b.wrappedValue)).font(AppFont.manrope(20, .extraBold).monospacedDigit()).foregroundColor(Theme.ink)
                }
                .frame(height: 52)
                .contentShape(Rectangle())
            }
            .buttonStyle(Press())
            .accessibilityLabel("\(l == "З" ? "Початок" : "Кінець") тиші, \(K.tm(b.wrappedValue))")
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private func quietHint(_ Q: Quiet) -> some View {
        let nm = K.minute(Date())
        let qOn = Q.on && Q.from != Q.to
        let inQ = qOn && (Q.from < Q.to ? (nm >= Q.from && nm < Q.to) : (nm >= Q.from || nm < Q.to))
        VStack(alignment: .leading, spacing: 0) {
            Mute(t: !Q.on ? "Наприклад, уночі з 23:00 до 07:00." : Q.from == Q.to ? "Початок і кінець однакові — виберіть різний час."
                 : "Повідомлення про графік, що надійдуть з \(fm(Q.from)) до \(fm(Q.to)), прийдуть о \(fm(Q.to)). Попередження про відключення — лише якщо воно ще не почалося.")
            if inQ {
                HStack(spacing: 8) {
                    SVGIcon(d: Icons.moon).frame(width: 20, height: 20)
                    Text("Зараз тиша до \(fm(Q.to))").font(AppFont.manrope(14, .bold))
                }
                .padding(.top, 10)
            }
        }
    }
}

struct OpenSettings: View {
    var body: some View {
        Button { if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) } } label: {
            Text("Відкрити Параметри").font(AppFont.manrope(15, .bold)).foregroundColor(.white)
                .frame(maxWidth: .infinity).frame(height: 44)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.b))
        }
        .buttonStyle(Press())
    }
}

/// Чи справді дійдуть сповіщення: яке найближче і чи дозволено оновлення у фоні
struct NotifHealth: View {
    @EnvironmentObject var store: Store
    @Environment(\.scenePhase) private var phase
    @State private var next: Notifier.Planned? = nil
    @State private var bg = UIApplication.shared.backgroundRefreshStatus

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let next {
                Mute(t: NotifHealth.text(next, Date()))
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity).multilineTextAlignment(.center)
                    .padding(.top, 6)
                    .accessibilityIdentifier("nextNotif")
            }
            if bg != .available {
                Card {
                    Text("Оновлення у фоні вимкнено").font(AppFont.manrope(16, .extraBold))
                    Mute(t: "Тому програма не дізнається про зміну графіка, поки ви її не відкриєте. Увімкніть «Оновлення вмісту» для «Світла» в Параметрах. У режимі економії заряду iPhone вимикає його сам.")
                        .fixedSize(horizontal: false, vertical: true)
                    OpenSettings().padding(.top, 10)
                }
                .padding(.top, 12)
            }
        }
        .task(id: store.S.notif) { await refresh() }
        .onChange(of: phase) { p in if p == .active { Task { await refresh() } } }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.backgroundRefreshStatusDidChangeNotification)) { _ in
            bg = UIApplication.shared.backgroundRefreshStatus
        }
    }

    private func refresh() async {
        bg = UIApplication.shared.backgroundRefreshStatus
        next = await Notifier.shared.planned()
    }

    static func text(_ p: Notifier.Planned, _ now: Date) -> String {
        let d = K.dayDiff(p.at, now)
        return "Найближче: " + (d == 0 ? "сьогодні" : d == 1 ? "завтра" : K.dm(p.at)) + " о " + K.tm(p.at) + ". " + p.title
            + (p.count > 1 ? ". Усього заплановано: \(p.count)." : ".")
    }
}

/// Що є на Apple Watch і як це ввімкнути
struct WatchCard: View {
    private let steps = [
        "1. Сповіщення приходять на годинник самі, коли iPhone заблоковано.",
        "2. Відлік: увімкніть його вище, і він з'явиться у «Стосі» годинника (iOS 18 і watchOS 11 або новіші). Щоб відкрити «Стос», прокрутіть Digital Crown на циферблаті.",
        "3. Кнопка (watchOS 26 або новіша): Пункт керування годинника → «Редагувати» → додайте «Світло для Apple Watch». Вона показує стан світла, а натискання оновлює графік.",
    ]
    var body: some View {
        Card {
            Mute(t: "Окрема програма на годиннику не потрібна: усе йде з iPhone.").padding(.bottom, 8)
            VStack(alignment: .leading, spacing: 8) {
                ForEach(steps, id: \.self) { t in
                    Text(t).font(AppFont.manrope(15, .bold)).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

/// Як виглядає Live Activity (підказка в налаштуваннях)
struct LivePreview: View {
    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "lightbulb.fill").foregroundColor(Theme.y)
                Spacer(minLength: 0)
                Text("1:42:10").font(AppFont.unbounded(13, .medium).monospacedDigit()).foregroundColor(Theme.y)
            }
            .padding(.horizontal, 12).frame(height: 34)
            .background(Capsule().fill(Color.black))
            .frame(maxWidth: 170)
            Spacer(minLength: 0)
        }
        .accessibilityHidden(true)
    }
}

/// Вибір часу для режиму тиші: колесо годин і хвилин за київським часом
struct TimeSheet: View {
    let title: String
    @Binding var val: Date
    let done: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            Capsule().fill(Theme.line).frame(width: 40, height: 5).padding(.top, 8)
            Text(title).font(AppFont.unbounded(18, .medium)).foregroundColor(Theme.ink)
            DatePicker("", selection: $val, displayedComponents: .hourAndMinute)
                .datePickerStyle(.wheel)
                .labelsHidden()
                .environment(\.timeZone, K.tz)
                .environment(\.locale, Locale(identifier: "uk_UA"))
            BigButton(kind: .primary, action: done) { Text("Готово") }
                .padding(.horizontal, 16)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity)
        .background(Theme.bg.ignoresSafeArea())
        .modifier(SheetSize())
    }
}

private struct SheetSize: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 16.0, *) { content.presentationDetents([.height(380)]) } else { content }
    }
}

/// «Підпис програми · Дійсний ще 5 дн 3 год» — окремо, щоб компілятор не захлинувся тілом налаштувань
struct SignCard: View {
    @State private var exp = Signing.expires
    @State private var failed = false
    var body: some View {
        card.task { await Signing.refresh(force: true); exp = Signing.expires; failed = Signing.altFailed }
    }
    private func altNote(_ over: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Не вдалося отримати доступ до даних AltStore").foregroundColor(Theme.red)
            if !over { Text("Дату показано з дня встановлення. Якщо відтоді ви натискали Refresh, справжня дата в AltStore.").foregroundColor(Theme.mute) }
        }
        .font(AppFont.manrope(14, .medium))
        .fixedSize(horizontal: false, vertical: true)
        .padding(.top, 8)
    }
    @ViewBuilder private var card: some View {
        if let exp {
            let soon = exp > Date() && exp.timeIntervalSinceNow < 24 * 3600
            let title = Signing.left(exp).map { "Дійсний ще " + $0 } ?? "Підпис уже продовжено"
            // програма ще відкривається після дати зі свого файлу — отже, AltStore підклав новий профіль (Refresh файлу не змінює)
            let over = exp <= Date()
            let when = over ? "" : "До " + K.fdate(exp) + ", " + K.tm(exp) + ". "
            let tip = over ? "Нову дату дивіться в AltStore, нагадувань про неї не буде."
                : soon ? "Оновіть підпис в AltStore (Refresh) або перевстановіть через Sideloadly, дані збережуться."
                           : "За добу до кінця прийде нагадування оновити підпис в AltStore або через Sideloadly."
            VStack(alignment: .leading, spacing: 0) {
                H3(t: "Підпис програми")
                Card {
                    Text(title)
                        .font(AppFont.unbounded(18, .bold))
                        .foregroundColor(soon ? Theme.red : Theme.ink)
                    Text(when + tip)
                        .font(AppFont.manrope(15, .medium)).foregroundColor(Theme.mute)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 4)
                    if failed { altNote(over) }
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("signCard")
            }
        }
    }
}

/// «Є нова версія»: сайт роздає /ios.json ({version, notes, url}), який оновлюється з кожним релізом.
/// Програма ставиться не з App Store, тож інакше про нову версію не дізнатися.
struct UpdateCard: View {
    @State private var info: AppUpdate.Info? = nil
    var body: some View {
        // VStack, а не Group: порожній Group не з'являється на екрані, і .task під ним не запускався
        VStack(alignment: .leading, spacing: 0) {
            if let i = info {
                VStack(alignment: .leading, spacing: 0) {
                    H3(t: "Є нова версія")
                    Card {
                        Text("Світло " + i.version).font(AppFont.unbounded(18, .bold))
                        if let n = i.notes, !n.isEmpty {
                            Text(n).font(AppFont.manrope(15, .medium)).foregroundColor(Theme.mute)
                                .fixedSize(horizontal: false, vertical: true).padding(.top, 4)
                        }
                        if let u = AppUpdate.link(i.url) {
                            Link(destination: u) {
                                Text("Скачати .ipa").font(AppFont.manrope(16, .bold)).foregroundColor(.white)
                                    .frame(maxWidth: .infinity).frame(height: 48)
                                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.b))
                            }
                            .padding(.top, 12)
                        }
                        Text("Відкриється GitHub; поставте файл через Sideloadly або AltStore тим самим Apple ID, і дані збережуться.")
                            .font(AppFont.manrope(13, .medium)).foregroundColor(Theme.mute)
                            .fixedSize(horizontal: false, vertical: true).padding(.top, 8)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task { info = await AppUpdate.check() }
    }
}

enum AppUpdate {
    struct Info: Decodable { var version: String; var notes: String?; var url: String? }
    static let releases = "https://github.com/Verozguf/Svitlo-iOS/releases/latest"
    static var current: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0" }

    /// лише сторінка нашого репозиторію на GitHub: посилання із сервера не має вести деінде
    static func link(_ s: String?) -> URL? {
        if let s, let u = URL(string: s), u.scheme == "https", u.host == "github.com", u.path.lowercased().hasPrefix("/verozguf/svitlo-ios/") { return u }
        return URL(string: releases)
    }

    /// a новіша за b? «1.0.4.10» > «1.0.4.9»
    static func newer(_ a: String, than b: String) -> Bool {
        let x = a.split(separator: ".").map { Int($0) ?? 0 }, y = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(x.count, y.count) {
            let p = i < x.count ? x[i] : 0, q = i < y.count ? y[i] : 0
            if p != q { return p > q }
        }
        return false
    }

    static func check() async -> Info? {
        if ProcessInfo.processInfo.arguments.contains("-demoUpdate") { return Info(version: "9.9.9", notes: "Демо: опис нової версії.", url: nil) }
        guard let url = URL(string: SITE + "/ios.json") else { return nil }
        var r = URLRequest(url: url); r.timeoutInterval = 10; r.cachePolicy = .reloadIgnoringLocalCacheData
        guard let (d, resp) = try? await URLSession.shared.data(for: r), (resp as? HTTPURLResponse)?.statusCode == 200,
              let i = try? JSONDecoder().decode(Info.self, from: d), newer(i.version, than: current) else { return nil }
        return i
    }
}

/// Коли яке сповіщення приходить. Програму підписано безкоштовним Apple ID, а надсилати сповіщення із сервера
/// Apple дозволяє лише з платним акаунтом розробника: попередження iPhone показує сам, про зміни програма дізнається у фоні
struct WhenCard: View {
    @EnvironmentObject var store: Store
    var body: some View {
        H3(t: "Коли приходять")
        Card {
            row("clock.fill", "Вчасно, навіть без інтернету",
                "Попередження перед відключенням і «Світло вимкнули / дали»: iPhone знає час наперед із графіка.")
            row("hourglass", "Можуть запізнитися",
                "«Графік змінено», «Графік на завтра»" + (store.power != nil ? " і датчик удома" : "")
                + ": інколи на кілька годин або аж коли відкриєте програму.")
            Mute(t: "Чому так: програма не з App Store, її підписано безкоштовним Apple ID. Надсилати сповіщення із сервера одразу Apple дозволяє лише програмам із платним підписом, тому «Світло» перевіряє графік саме, коли iOS дасть йому попрацювати у фоні.", size: 13)
                .fixedSize(horizontal: false, vertical: true).padding(.top, 10)
            Mute(t: "Щоб було швидше: не закривайте програму змахом угору зі списку відкритих, бо тоді iOS її не оновлює. Або ввімкніть бота нижче, він пише одразу.", size: 13)
                .fixedSize(horizontal: false, vertical: true).padding(.top, 8)
        }
    }

    private func row(_ icon: String, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon).font(.system(size: 17, weight: .bold)).foregroundColor(Theme.mute)
                .frame(width: 24).padding(.top, 2).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(AppFont.manrope(16, .bold))
                Text(text).font(AppFont.manrope(13, .medium)).foregroundColor(Theme.mute)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
    }
}

/// Зміни графіка через Telegram-бота: iOS дає програмі оновитися у фоні, коли захоче, а бот пише сам, щойно сервер побачить зміну
struct BotCard: View {
    @EnvironmentObject var store: Store
    static let name = "svitlo_khmbot"

    /// t.me/…?start=q31-42: спершу вибраний графік, далі інші з увімкненими сповіщеннями (бот стежить за 4 чергами)
    static func link(_ profiles: [Profile], active: String?) -> URL {
        let cur = profiles.first { $0.id == active }
        var qs: [String] = []
        for p in [cur].compactMap({ $0 }) + profiles.filter(\.on) where !qs.contains(p.q) && QS.contains(p.q) { qs.append(p.q) }
        let tail = qs.prefix(4).map { $0.replacingOccurrences(of: ".", with: "") }.joined(separator: "-")
        return URL(string: "https://t.me/" + name + (tail.isEmpty ? "" : "?start=q" + tail))!
    }

    var body: some View {
        H3(t: "Миттєво в Telegram")
        Card {
            Mute(t: "Наш бот «Світло Хмельниччина» пише про зміну графіка одразу, навіть коли програма закрита. Він відкриється вже з вашими чергами: натисніть «Почати».")
                .fixedSize(horizontal: false, vertical: true)
            BigButton(height: 48, action: { UIApplication.shared.open(BotCard.link(store.S.profiles, active: store.S.active)) }) {
                Label("Відкрити бота", systemImage: "paperplane.fill")
            }
            .padding(.top, 10).padding(.bottom, 4)
            .accessibilityIdentifier("openBot")
            SwRow(title: "Про зміни пише лише бот", sub: "Програма не повторюватиме «Графік змінено» і «Графік на завтра»", on: Binding(
                get: { store.S.notif.bot },
                set: { store.S.notif.bot = $0; store.save(); Notifier.shared.reschedule(store) }))
        }
    }
}
