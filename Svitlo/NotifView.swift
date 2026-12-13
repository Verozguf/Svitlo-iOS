import SwiftUI
import UserNotifications

// Вкладка «Сповіщення» (section#v-notif)
struct NotifView: View {
    @EnvironmentObject var store: Store
    @State private var qFrom = Date()
    @State private var qTo = Date()

    var body: some View {
        let N = store.S.notif
        let off = !(N.on && store.notifStatus == 1)
        VStack(alignment: .leading, spacing: 0) {
            H2(t: "Сповіщення")
            Mute(t: "Програма надішле повідомлення, навіть коли вона закрита.")
                .padding(.bottom, 14)
            state

            Card {
                Mute(t: "Попереджати перед відключенням").padding(.bottom, 4)
                Seg(items: [(0, "Ні"), (15, "15 хв"), (30, "30 хв"), (60, "1 год")], sel: bind(\.lead))
                    .padding(.vertical, 10)
                    .saturation(off ? 0.3 : 1)
                SwRow(title: "Графік змінено", sub: "Коли обленерго змінює години на сьогодні чи завтра", on: bind(\.chg))
                SwRow(title: "Графік на завтра", sub: "Щойно його опублікують, зазвичай увечері", on: bind(\.tmr))
            }
            .padding(.top, 12)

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
            Mute(t: "Попередження перед відключенням iPhone покаже за графіком навіть без інтернету. Про зміну графіка програма дізнається, коли iOS дозволить їй оновитися у фоні, тож таке сповіщення може прийти із запізненням.", size: 13)
                .padding(.top, 14)
        }
        .onAppear {
            qFrom = K.at(K.key(Date()), store.S.notif.quiet.from)
            qTo = K.at(K.key(Date()), store.S.notif.quiet.to)
            Task { await updateStatus() }
        }
    }

    @ViewBuilder
    private var state: some View {
        switch store.notifStatus {
        case 2:
            Card {
                Text("Сповіщення заборонено.").font(AppFont.manrope(16, .extraBold))
                Mute(t: "Відкрийте Параметри iPhone → Сповіщення → Світло і дозвольте їх.")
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
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.card2)
                RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Theme.line, lineWidth: 1)
                Text(K.tm(b.wrappedValue)).font(AppFont.manrope(20, .extraBold).monospacedDigit())
                // справжній вибір часу лежить зверху прозорим, як input[type=time] на сайті
                DatePicker("", selection: b, displayedComponents: .hourAndMinute)
                    .labelsHidden()
                    .environment(\.timeZone, K.tz)
                    .opacity(0.02)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .scaleEffect(x: 2.4, y: 1.3)
                    .onChange(of: b.wrappedValue) { v in set(v) }
            }
            .frame(height: 52)
            .clipped()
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
