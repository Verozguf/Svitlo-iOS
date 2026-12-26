import SwiftUI
import UIKit

// Вкладка «Мої графіки» (section#v-profs)
struct ProfilesView: View {
    @EnvironmentObject var store: Store
    @Environment(\.colorScheme) private var scheme
    @State private var enter = 0
    @State private var finder: AddrFinder? = nil       // швидка перевірка адреси
    @State private var found: (q: String, label: String)? = nil

    var body: some View {
        TimelineView(Beat(60)) { ctx in
            let now = ctx.date.live
            let tk = K.key(now)
            VStack(alignment: .leading, spacing: 0) {
                H2(t: "Мої графіки")
                Mute(t: "Дім, батьки, робота — додайте кілька черг і перемикайтеся між ними вгорі екрана.")
                    .padding(.bottom, 14)
                ForEach(Array(store.S.profiles.enumerated()), id: \.element.id) { i, p in
                    ProfCard(p: p, m: store.dayMap(p.q)[tk])
                        .rise(i, tick: enter, step: 0.035)
                        .padding(.bottom, 12)
                }
                BigButton(kind: .primary, action: { store.addProfile() }) { Text("Додати графік") }

                // Швидка перевірка: графік будь-якої адреси без додавання в «Мої графіки»
                H3(t: "Перевірити адресу")
                if let f = finder {
                    AddrView(af: f, dark: scheme == .dark, check: true,
                             close: { withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) { finder = nil; found = nil } }) { q, label in
                        withAnimation(.spring(response: 0.45, dampingFraction: 0.75)) { found = (q, label) }
                    }
                    if let fd = found {
                        let st = store.statusLine(fd.q, now)
                        Card {
                            Text(fd.label).font(AppFont.manrope(15, .bold)).foregroundColor(Theme.mute)
                            Text("Черга \(fd.q) · " + st.txt).font(AppFont.unbounded(17, .bold))
                                .fixedSize(horizontal: false, vertical: true).padding(.top, 2)
                            Bar(m: store.dayMap(fd.q)[tk], size: .sm, showNow: true).padding(.top, 10)
                            Ticks()
                            BigButton(kind: .plain, action: {
                                store.addShared(name: fd.label, q: fd.q)
                                finder = nil; found = nil
                            }) { Text("Додати в мої графіки") }
                            .padding(.top, 12)
                        }
                        .padding(.bottom, 12)
                        .accessibilityIdentifier("checkResult")
                        .transition(.opacity.combined(with: .offset(y: 10)))
                    }
                } else {
                    Mute(t: "Дізнайтеся графік роботи, друзів чи будь-якої іншої адреси, не додаючи її у свої графіки.")
                        .padding(.bottom, 12)
                    BigButton(kind: .plain, action: {
                        withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) { finder = AddrFinder(); found = nil }
                    }) { Text("Перевірити адресу") }
                }

                AllQueues(now: now, enter: enter)
            }
        }
        .onAppear { enter += 1 }
    }
}

/// Усі 12 черг одним списком: сьогодні (стан зараз) або завтра (скільки без світла); свої — жирніше
struct AllQueues: View {
    @EnvironmentObject var store: Store
    let now: Date
    let enter: Int
    @State private var day = 0

    var body: some View {
        let k = K.key(K.addDays(now, day))
        VStack(alignment: .leading, spacing: 0) {
            H3(t: "Усі черги")
            Seg(items: [(0, "Сьогодні"), (1, "Завтра")], sel: $day) { _ in store.animTick += 1 }
                .padding(.bottom, 10)
            if day == 1 && !QS.contains(where: { store.dayMap($0)[k] != nil }) {
                Mute(t: "Графік на завтра ще не опубліковано.").padding(.vertical, 8)
            } else {
                ForEach(Array(QS.enumerated()), id: \.element) { i, q in
                    row(q, k).rise(i + store.S.profiles.count + 2, tick: enter, step: 0.035)
                }
            }
        }
    }

    private func row(_ q: String, _ k: String) -> some View {
        let m = store.dayMap(q)[k]
        let mine = store.S.profiles.contains(where: { $0.q == q })
        return HStack(spacing: 10) {
            Text(q).font(AppFont.unbounded(16, mine ? .bold : .medium)).frame(width: 48, alignment: .leading)
            Bar(m: m, size: .sm, showNow: day == 0)
            Text(note(q, m)).font(AppFont.manrope(14, mine ? .extraBold : .bold))
                .multilineTextAlignment(.trailing)
                .frame(width: 109, alignment: .trailing)
        }
        .padding(.vertical, 7)
        .overlay(alignment: .top) { Theme.line.frame(height: 1) }
    }

    private func note(_ q: String, _ m: DayM?) -> String {
        if day == 1 {
            guard let m else { return "—" }
            let t = Sched.total(m.off)
            return t == 0 ? "світло є" : "без світла " + durM(t)
        }
        let s = store.statusLine(q, now)
        let st = s.v == 1 ? "немає" : s.v == 0 ? "є" : "—"
        return st + (s.at.isEmpty ? "" : " до " + s.at.replacingOccurrences(of: "о ", with: ""))
    }
}

struct ProfCard: View {
    @EnvironmentObject var store: Store
    let p: Profile
    let m: DayM?
    @State private var name = ""
    @FocusState private var focus: Bool

    var body: some View {
        let me = p.id == store.S.active
        let s = store.statusLine(p.q)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                TextField("Назва, напр. Дім", text: $name)
                    .font(AppFont.manrope(16, .bold))
                    .focused($focus)
                    .submitLabel(.done)
                    .padding(.horizontal, 12).frame(minHeight: 44)
                    .background(Theme.card2, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Theme.line, lineWidth: 1))
                    .onSubmit(commit)
                    .onChange(of: focus) { f in if !f { commit() } }
                Menu {
                    Picker("Черга", selection: Binding(get: { p.q }, set: { v in setQ(v) })) {
                        ForEach(QS, id: \.self) { Text($0).tag($0) }
                    }
                } label: {
                    HStack {
                        Text(p.q).font(AppFont.manrope(16, .bold))
                        Spacer(minLength: 2)
                        Image(systemName: "chevron.down").font(.system(size: 12, weight: .bold))
                    }
                    .foregroundColor(Theme.ink)
                    .padding(.horizontal, 12).frame(width: 99, height: 44)
                    .background(Theme.card2, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Theme.line, lineWidth: 1))
                }
                .accessibilityLabel("Черга")
                if store.S.profiles.first?.id != p.id {
                    Button { Haptic.tap(); withAnimation(EASE) { store.moveUp(p.id) } } label: {
                        Image(systemName: "arrow.up").font(.system(size: 15, weight: .bold)).foregroundColor(Theme.ink)
                            .frame(width: 44, height: 44)
                            .background(Theme.card2, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(Press())
                    .accessibilityLabel("Перемістити вище")
                    .accessibilityIdentifier("moveUp")
                }
            }
            HStack(spacing: 8) {
                Dot(v: s.v)
                Text(s.txt).font(AppFont.manrope(16, .extraBold))
            }
            Bar(m: m, size: .sm, showNow: true)
            HStack(spacing: 8) {
                Button {
                    store.selectProfile(p.id)
                    store.show("today")
                    store.scrollTopTick += 1
                } label: {
                    Text(me ? "Показано вгорі" : "Показати").font(AppFont.manrope(16, .bold))
                        .foregroundColor(me ? Theme.ink : Theme.bg)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(me ? Theme.card : Theme.ink, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(Press())
                if store.S.profiles.count > 1 {
                    Button { withAnimation(EASE) { store.deleteProfile(p.id) } } label: {
                        Text("Видалити").font(AppFont.manrope(16, .bold)).foregroundColor(Theme.danger)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(Press())
                }
            }
            if let url = AppLinks.shareURL(p) {
                ShareLink(item: url, subject: Text("Графік відключень"),
                          message: Text("Графік відключень світла «\(store.pname(p))», черга \(p.q). Відкрийте посилання на iPhone, щоб додати його в програму «Світло»:")) {
                    HStack(spacing: 6) {
                        Image(systemName: "square.and.arrow.up").font(.system(size: 14, weight: .bold))
                        Text("Поділитися з рідними").font(AppFont.manrope(15, .bold))
                    }
                    .foregroundColor(Theme.ink)
                    .frame(maxWidth: .infinity, minHeight: 40)
                }
                .buttonStyle(Press())
            }
        }
        .padding(14)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(me ? Theme.ink : .clear, lineWidth: 3))
        .onAppear { name = p.name }
        .onDisappear { if focus { commit() } }   // перейшли на іншу вкладку, не закривши клавіатуру
        .onChange(of: p.name) { v in if !focus { name = v } }
    }

    private func commit() {
        guard let i = store.S.profiles.firstIndex(where: { $0.id == p.id }) else { return }
        let v = String(name.trimmingCharacters(in: .whitespaces).prefix(40))
        if store.S.profiles[i].name != v { store.S.profiles[i].name = v; store.save(); Notifier.shared.reschedule(store); Live.sync(store) }
    }

    private func setQ(_ q: String) {
        guard QS.contains(q), let i = store.S.profiles.firstIndex(where: { $0.id == p.id }) else { return }
        store.S.profiles[i].q = q
        store.animTick += 1
        store.save()
        Notifier.shared.reschedule(store); Live.sync(store)
    }
}

/// Віджет через Scriptable — як на сайті (скрипт /widget.js із підставленими чергами)
struct WidgetCard: View {
    @EnvironmentObject var store: Store

    var body: some View {
        let p = store.cur
        Card {
            Mute(t: "Стан світла і відлік до зміни — на початковому екрані чи екрані блокування, без відкриття програми.")
            HStack(spacing: 10) {
                prev("Світло є", "до 13:30", "≈ через 1 год 42 хв", [Color(hex: 0xffe24a), Color(hex: 0xffc800)], Color(hex: 0x111111))
                prev("Світла немає", "до 19:00", "≈ через 25 хв", [Color(hex: 0x1a66d1), Color(hex: 0x0b3f99)], .white)
            }
            .padding(.top, 12)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                step(1, Text("На початковому екрані утримуйте палець на порожньому місці → ") + Text("Редагувати").font(AppFont.manrope(16, .extraBold)) + Text(" → ") + Text("Додати віджет").font(AppFont.manrope(16, .extraBold)) + Text("."))
                step(2, Text("Знайдіть ") + Text("Світло").font(AppFont.manrope(16, .extraBold)) + Text(" і виберіть розмір: малий, середній чи великий."))
                if AppBox.folder != nil {
                    step(3, Text("Готово: графіки, назви й датчик віджет бере з програми. Щоб вибрати інші, утримуйте віджет → ") + Text("Змінити віджет").font(AppFont.manrope(16, .extraBold)) + Text(" → вимкніть «Брати з програми»."))
                } else {
                step(3, Text("Торкніться віджета → ") + Text("Змінити віджет").font(AppFont.manrope(16, .extraBold)) + Text(" і виберіть чергу й назву, наприклад ") + Text("«\(store.pname(p))», \(p.q)").font(AppFont.manrope(16, .extraBold)) + Text("."))
                }
            }
            .font(AppFont.manrope(16, .medium))
            .tint(Theme.ink)
            .padding(.top, 8)
            Mute(t: "Малий віджет показує один графік, середній — два, великий — до чотирьох\(AppBox.folder == nil ? ": додайте «Черга 2», «Черга 3»… у налаштуваннях віджета" : ", у тому порядку, що й у програмі"). Є й віджети для екрана блокування. Віджет сам підлаштовується під світлу й темну тему iPhone і перемикає колір у момент зміни, навіть без інтернету.")
                .padding(.top, 8)
        }
    }

    private func step(_ n: Int, _ t: Text) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text("\(n).").frame(width: 18, alignment: .trailing)
            t.fixedSize(horizontal: false, vertical: true)
        }
    }

    private func prev(_ st: String, _ nx: String, _ cd: String, _ bg: [Color], _ fg: Color) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Дім · черга 3.2").font(.system(size: 11, weight: .semibold)).opacity(0.7)
            Text(st).font(.system(size: 17, weight: .heavy)).padding(.vertical, 2)
            Text(nx).font(.system(size: 12, weight: .bold))
            Text(cd).font(.system(size: 11, weight: .bold)).opacity(0.7)
        }
        .lineLimit(1).minimumScaleFactor(0.7)
        .foregroundColor(fg)
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: 92, alignment: .topLeading)
        .background(LinearGradient(colors: bg, startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}
