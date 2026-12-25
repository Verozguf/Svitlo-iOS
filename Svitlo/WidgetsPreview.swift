import SwiftUI

/// Лише для знімків у симуляторі (-shotWidgets 1): як виглядають віджети на початковому екрані
struct WidgetsPreview: View {
    var body: some View {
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
