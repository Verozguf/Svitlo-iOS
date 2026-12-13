import SwiftUI
import UIKit

// Вкладка «Мої графіки» (section#v-profs)
struct ProfilesView: View {
    @EnvironmentObject var store: Store
    @State private var enter = 0

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { ctx in
            let now = ctx.date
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

                H3(t: "Віджет на екран iPhone")
                WidgetCard()

                H3(t: "Усі черги сьогодні")
                VStack(spacing: 0) {
                    ForEach(Array(QS.enumerated()), id: \.element) { i, q in
                        let s = store.statusLine(q, now)
                        HStack(spacing: 10) {
                            Text(q).font(AppFont.unbounded(16, .medium)).frame(width: 48, alignment: .leading)
                            Bar(m: store.dayMap(q)[tk], size: .sm, showNow: true)
                            Text((s.v == 1 ? "немає" : s.v == 0 ? "є" : "—") + (s.at.isEmpty ? "" : " до " + s.at.replacingOccurrences(of: "о ", with: "")))
                                .font(AppFont.manrope(14, .bold))
                                .multilineTextAlignment(.trailing)
                                .frame(width: 109, alignment: .trailing)
                        }
                        .padding(.vertical, 7)
                        .overlay(alignment: .top) { Theme.line.frame(height: 1) }
                        .rise(i + store.S.profiles.count + 2, tick: enter, step: 0.035)
                    }
                }

                H3(t: "Оформлення")
                Seg(items: [("auto", "Авто"), ("light", "Світла"), ("dark", "Темна")], sel: Binding(
                    get: { store.S.theme },
                    set: { v in withAnimation(.easeInOut(duration: 0.35)) { store.S.theme = v }; store.save() }))
            }
        }
        .onAppear { enter += 1 }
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
        }
        .padding(14)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(me ? Theme.ink : .clear, lineWidth: 3))
        .onAppear { name = p.name }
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
                prev("Світло є", "1:42:10", "вимкнуть о 13:30", Theme.y, Color(hex: 0x111111))
                prev("Світла немає", "0:25:03", "дадуть о 19:00", Theme.b, .white)
            }
            .padding(.top, 12)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                step(1, Text("Встановіть безкоштовний застосунок ") + Text("[Scriptable](https://apps.apple.com/app/scriptable/id1405459188)").underline() + Text(" з App Store."))
                step(2, Text("Натисніть кнопку нижче — скрипт для графіка ") + Text("«\(store.pname(p))» (черга \(p.q))").font(AppFont.manrope(16, .extraBold)) + Text(" скопіюється."))
                step(3, Text("У Scriptable натисніть ") + Text("+").font(AppFont.manrope(16, .extraBold)) + Text(", вставте скрипт і назвіть його ") + Text("Світло").font(.system(size: 13, design: .monospaced)) + Text("."))
                step(4, Text("На початковому екрані утримуйте палець на порожньому місці → ") + Text("Редагувати").font(AppFont.manrope(16, .extraBold)) + Text(" → ") + Text("Додати віджет").font(AppFont.manrope(16, .extraBold)) + Text(" → ") + Text("Scriptable").font(AppFont.manrope(16, .extraBold)) + Text(". Торкніться віджета → у полі «Script» виберіть ") + Text("Світло").font(.system(size: 13, design: .monospaced)) + Text("."))
            }
            .font(AppFont.manrope(16, .medium))
            .tint(Theme.ink)
            .padding(.top, 8)
            Mute(t: "Малий віджет показує вибраний угорі графік, середній — два ваші графіки, великий — до чотирьох. Щоб вибрати інші, впишіть у полі «Parameter» віджета, наприклад, 4.2 Батьки або 3.1 Дім; 4.2 Батьки. Віджет сам підлаштовується під світлу й темну тему iPhone.")
                .padding(.top, 8)
            BigButton(kind: .primary, action: copy) { Text("Скопіювати скрипт віджета") }
                .padding(.top, 12)
        }
    }

    private func step(_ n: Int, _ t: Text) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text("\(n).").frame(width: 18, alignment: .trailing)
            t.fixedSize(horizontal: false, vertical: true)
        }
    }

    private func prev(_ st: String, _ cd: String, _ nx: String, _ bg: Color, _ fg: Color) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Дім · черга 3.2")
            Text(st).font(AppFont.unbounded(17)).padding(.vertical, 2)
            Text(cd)
            Text(nx)
        }
        .font(AppFont.manrope(12, .bold))
        .foregroundColor(fg)
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: 92, alignment: .topLeading)
        .background(bg, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func copy() {
        Task {
            do {
                guard let url = URL(string: SITE + "/widget.js") else { return }
                let (d, r) = try await URLSession.shared.data(from: url)
                guard (r as? HTTPURLResponse)?.statusCode == 200, var src = String(data: d, encoding: .utf8) else { throw URLError(.badServerResponse) }
                let p = store.cur
                func q(_ s: String) -> String {
                    let j = (try? JSONEncoder().encode(s)).flatMap { String(data: $0, encoding: .utf8) } ?? "\"\""
                    return String(j.dropFirst().dropLast())
                }
                struct WP: Encodable { let q: String; let name: String }
                let all = ([p] + store.S.profiles.filter { $0.id != p.id }).prefix(4).map { WP(q: $0.q, name: $0.name) }
                let profs = (try? JSONEncoder().encode(Array(all))).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
                src = src.replacingOccurrences(of: "__API__", with: q(SITE))
                    .replacingOccurrences(of: "__Q__", with: q(p.q))
                    .replacingOccurrences(of: "__NAME__", with: q(p.name))
                    .replacingOccurrences(of: "__PROFILES__", with: profs)
                UIPasteboard.general.string = src
                store.toast("Скрипт скопійовано. Тепер відкрийте Scriptable і натисніть +")
            } catch {
                store.toast("Не вдалося скопіювати. Перевірте інтернет і спробуйте ще раз.")
            }
        }
    }
}
