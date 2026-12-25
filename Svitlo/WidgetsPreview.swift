import SwiftUI

/// Лише для знімків у симуляторі (-shotWidgets 1): як виглядають віджети на початковому екрані
struct WidgetsPreview: View {
    var body: some View {
        if UserDefaults.standard.integer(forKey: "shotWidgets") == 2 { WatchPreview() } else { widgets }
    }

    @ViewBuilder private var widgets: some View {
        let now = Date(), k = K.minute(now)
        let one = withHome(QState(name: "Дім", q: "3.1", v: 0, since: now.addingTimeInterval(-3600),
                         next: Change(t: now.addingTimeInterval(6130), v: 1),
                         today: [[0, 180], [min(1380, k + 102), min(1440, k + 342)]], tomorrow: [[360, 540], [1080, 1260]]),
                         homeText(on: true, since: (now.timeIntervalSince1970 - 80000) * 1000, now: now))
        let two = QState(name: "Батьки", q: "4.2", v: 1, since: now.addingTimeInterval(-5400),
                         next: Change(t: now.addingTimeInterval(1503), v: 0),
                         today: [[max(0, k - 90), min(1440, k + 25)], [1200, 1380]], tomorrow: nil)
        let unk = QState(name: "Дача", q: "6.2", v: -1, since: now, next: nil, today: nil, tomorrow: nil, said: now.addingTimeInterval(-300))
        let unkHome = withHome(unk, homeText(on: true, since: (now.timeIntervalSince1970 - 7200) * 1000, now: now))
        ScrollView {
            VStack(spacing: 16) {
                HStack(spacing: 16) {
                    box(158, 158, Pal.of(0)) { SingleView(s: one, fam: .systemSmall, w: 158 - 26) }
                    box(158, 158, Pal.of(1)) { SingleView(s: two, fam: .systemSmall, w: 158 - 26) }
                }
                box(338, 158, Pal.of(-1)) { SingleView(s: unkHome, fam: .systemMedium, w: 338 - 30) }
                box(338, 158, Pal.of(0)) { SingleView(s: one, fam: .systemMedium, w: 338 - 30) }
                box(338, 158, Pal.neutral, P: 10) { MultiView(items: [one, two], large: false, w: 338 - 20) }
                box(338, 354, Pal.of(1)) { SingleView(s: two, fam: .systemLarge, w: 338 - 30) }
                box(338, 354, Pal.neutral, P: 10) { MultiView(items: [one, two, unk, one], large: true, w: 338 - 20) }
            }
            .padding(.vertical, 60)
            .frame(maxWidth: .infinity)
        }
        .background(Color(hex: 0x6d7f9c).ignoresSafeArea())
    }

    private func withHome(_ s: QState, _ h: String) -> QState { var x = s; x.home = h; return x }

    private func box<C: View>(_ w: CGFloat, _ h: CGFloat, _ pal: Pal, P: CGFloat? = nil, @ViewBuilder _ c: () -> C) -> some View {
        let p = P ?? (w < 200 ? 13 : 15)
        return c()
            .padding(.horizontal, p).padding(.top, p).padding(.bottom, P != nil ? p : p - 2)
            .frame(width: w, height: h, alignment: .topLeading)
            .background(ZStack { pal.gradient; if SNOW { SnowLayer(seed: 11).snowFade() } })
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}

/// -shotWidgets 2: відлік на Apple Watch у розмірах «Стоса» 41 мм і 49 мм; праворуч — з опущеною рукою (Always On)
struct WatchPreview: View {
    var body: some View {
        let now = Date()
        let on = state(0, now, 6130, "Відключення о 13:00", nil, nil)
        let off = state(1, now, 9000, "Увімкнуть о 16:30", nil, nil)
        let odd = state(1, now, 9000, "Увімкнуть о 16:30", "Вдома світло є · з 10:36", true)
        let none = state(-1, now, nil, "Станом на 11:45 відключень не оголошено", nil, nil)
        let noneHome = state(-1, now, nil, "Станом на 11:45 відключень не оголошено", "Вдома світло є · з 10:36", true)
        VStack(spacing: 14) {
            row(on, false); row(off, false); row(odd, false); row(none, false); row(noneHome, false); row(off, true)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.ignoresSafeArea())
    }

    private func state(_ v: Int, _ now: Date, _ left: Double?, _ note: String, _ home: String?, _ homeOn: Bool?) -> SvitloAttributes.ContentState {
        SvitloAttributes.ContentState(v: v, since: now.addingTimeInterval(-5400), until: left.map { now.addingTimeInterval($0) },
                                      nextV: v == 0 ? 1 : 0, nextText: note, winter: true, home: home, homeOn: homeOn)
    }

    private func row(_ s: SvitloAttributes.ContentState, _ stale: Bool) -> some View {
        HStack(spacing: 10) {
            box(165, 72, s, stale, false)
            box(191, 81, s, stale, true)
        }
    }

    private func box(_ w: CGFloat, _ h: CGFloat, _ s: SvitloAttributes.ContentState, _ stale: Bool, _ dim: Bool) -> some View {
        WatchLiveView(a: SvitloAttributes(name: "Дім", q: "3.1"), s: s, stale: stale)
            .environment(\.isLuminanceReduced, dim)
            .frame(width: w, height: h)
            .background(dim ? Color.black : WatchLiveView.ground(WatchText(s, stale: stale).v))
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(.white.opacity(dim ? 0.25 : 0), lineWidth: 1))
    }
}
