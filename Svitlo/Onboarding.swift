import SwiftUI

// Вікно «Оберіть свою чергу» (перший запуск) і «Новий графік» (div#ob)
struct Onboarding: View {
    @EnvironmentObject var store: Store
    @Environment(\.colorScheme) private var scheme
    @State private var sel: String? = nil
    @State private var name = ""
    @State private var af: AddrFinder? = nil
    @FocusState private var nameFocus: Bool
    let safeTop: CGFloat
    let safeBottom: CGFloat

    private let NAMES = ["Дім", "Квартира", "Батьки", "Робота", "Дача"]
    private var dark: Bool { scheme == .dark }
    private var first: Bool { store.ob == "first" }

    var body: some View {
        ZStack(alignment: .bottom) {
            ScrollViewReader { sr in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        HStack {
                            Spacer()
                            if !first {
                                Button("Скасувати") { withAnimation(.easeOut(duration: 0.3)) { store.ob = nil } }
                                    .font(AppFont.manrope(16, .bold)).underline()
                                    .frame(minHeight: 44).padding(.horizontal, 16)
                                    .buttonStyle(.plain)
                            }
                        }
                        .frame(minHeight: 44)
                        Text(first ? "Оберіть свою чергу" : (store.obFind ? "Знайти чергу" : "Новий графік"))
                            .font(AppFont.unbounded(35))
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 4)
                        Text("Не знаєте свою чергу? Знайдіть її за адресою — програма сама її вибере.")
                            .font(AppFont.manrope(16, .medium)).opacity(0.85)
                            .padding(.top, 10).padding(.bottom, 18)

                        if let finder = af {
                            AddrView(af: finder, dark: dark, close: { withAnimation(spring()) { af = nil } }) { q, label in
                                sel = q
                                if name.trimmingCharacters(in: .whitespaces).isEmpty { name = String(label.prefix(40)) }
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { withAnimation { sr.scrollTo("q-" + q, anchor: .center) } }
                            }
                            .transition(.offset(y: 12).combined(with: .opacity))
                        } else {
                            Button { withAnimation(spring(0.35)) { af = AddrFinder() } } label: {
                                HStack(spacing: 8) {
                                    SVGIcon(d: Icons.findSearch, width: 2.2).frame(width: 20, height: 20)
                                    Text("Знайти чергу за адресою").font(AppFont.manrope(16, .extraBold))
                                }
                                .foregroundColor(dark ? Color(hex: 0x111111) : Theme.y)
                                .frame(maxWidth: .infinity, minHeight: 52)
                                .background(dark ? Theme.y : Color(hex: 0x111111), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                            }
                            .buttonStyle(Press())
                            .padding(.bottom, 14)
                        }

                        let used: Set<String> = first ? [] : Set(store.S.profiles.map(\.q))
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                            ForEach(QS, id: \.self) { q in
                                let st = store.statusLine(q)
                                let on = q == sel
                                Button { withAnimation(spring(0.35)) { sel = q } } label: {
                                    VStack(spacing: 2) {
                                        Text(q).font(AppFont.unbounded(22, .bold))
                                        HStack(spacing: 4) {
                                            Dot(v: st.v, size: 9)
                                            Text((st.v == 1 ? "немає" : st.v == 0 ? "є" : "—") + (used.contains(q) ? " · вже є" : ""))
                                                .font(AppFont.manrope(12, .bold))
                                        }
                                        .opacity(on ? 1 : 0.75)
                                    }
                                    .foregroundColor(on ? (dark ? Color(hex: 0x111111) : Theme.y) : (dark ? Theme.onInk : Color(hex: 0x111111)))
                                    .frame(maxWidth: .infinity, minHeight: 74)
                                    .background(on ? (dark ? Theme.y : Color(hex: 0x111111)) : (dark ? Color.white.opacity(0.08) : Color.white.opacity(0.55)),
                                                in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                                    .scaleEffect(on ? 1.04 : 1)
                                }
                                .buttonStyle(Press())
                                .id("q-" + q)
                                .accessibilityAddTraits(on ? .isSelected : [])
                            }
                        }

                        Text("Назва").font(AppFont.manrope(16, .extraBold)).padding(.top, 22).padding(.bottom, 6)
                        TextField("", text: $name, prompt: Text("Наприклад, Дім").foregroundColor(Color(hex: 0x111111).opacity(0.45)))
                            .font(AppFont.manrope(18, .bold))
                            .foregroundColor(Color(hex: 0x111111))
                            .focused($nameFocus)
                            .submitLabel(.done)
                            .padding(.horizontal, 16)
                            .frame(minHeight: 54)
                            .background(Color.white.opacity(0.7), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(nameFocus ? Color(hex: 0x111111) : .clear, lineWidth: 2))
                            .onChange(of: name) { v in if v.count > 40 { name = String(v.prefix(40)) } }
                        FlowChips(names: NAMES, sel: name.trimmingCharacters(in: .whitespaces)) { n in withAnimation(spring(0.3)) { name = n } }
                            .padding(.top, 10)
                        Color.clear.frame(height: 150)
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, max(18, safeTop))
                }
                .scrollDismissesKeyboard(.interactively)
            }
            bottom
        }
        .foregroundColor(Theme.onInk)
        .background(Theme.on.ignoresSafeArea())
        .onAppear { if store.obFind { af = AddrFinder() } }
    }

    private var bottom: some View {
        let nm = name.trimmingCharacters(in: .whitespaces)
        let ok = sel != nil && !nm.isEmpty
        let hint = sel == nil && nm.isEmpty ? "Оберіть чергу і придумайте назву" : sel == nil ? "Оберіть чергу" : nm.isEmpty ? "Введіть назву або виберіть зі списку" : "\(nm) · черга \(sel!)"
        return VStack(spacing: 10) {
            Text(hint).font(AppFont.manrope(16, .bold)).opacity(0.85).multilineTextAlignment(.center)
            Button {
                guard let q = sel, !nm.isEmpty else { return }
                nameFocus = false
                store.finishOB(name: nm, q: q)
            } label: {
                Text(first ? "Почати" : "Додати").font(AppFont.manrope(17, .bold))
                    .foregroundColor(dark ? Color(hex: 0x111111) : Theme.y)
                    .frame(maxWidth: .infinity, minHeight: 58)
                    .background(dark ? Theme.y : Color(hex: 0x111111), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .opacity(ok ? 1 : 0.35)
            }
            .buttonStyle(Press())
            .disabled(!ok)
        }
        .padding(.horizontal, 16)
        .padding(.top, 24)
        .padding(.bottom, max(24, safeBottom + 8))
        .background(LinearGradient(stops: [.init(color: Theme.on.opacity(0), location: 0), .init(color: Theme.on, location: 0.18)], startPoint: .top, endPoint: .bottom))
    }
}

struct FlowChips: View {
    let names: [String]
    let sel: String
    let pick: (String) -> Void
    var body: some View {
        Flow(spacing: 8) {
            ForEach(names, id: \.self) { n in
                let on = n == sel
                Button { pick(n) } label: {
                    Text(n).font(AppFont.manrope(16, .bold))
                        .foregroundColor(on ? Theme.y : nil)
                        .padding(.horizontal, 14).frame(minHeight: 40)
                        .background(Capsule().fill(on ? Color(hex: 0x111111) : .clear))
                        .overlay(Capsule().stroke(on ? Color(hex: 0x111111) : Theme.onInk, lineWidth: 2))
                        .opacity(on ? 1 : 0.8)
                }
                .buttonStyle(Press())
            }
        }
    }
}

/// Простий «flex-wrap» для iOS 16
struct Flow: Layout {
    var spacing: CGFloat = 8
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0, w: CGFloat = 0
        for s in subviews {
            let z = s.sizeThatFits(.unspecified)
            if x > 0 && x + z.width > maxW { x = 0; y += rowH + spacing; rowH = 0 }
            x += z.width + spacing
            rowH = max(rowH, z.height)
            w = max(w, x - spacing)
        }
        return CGSize(width: proposal.width ?? w, height: y + rowH)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowH: CGFloat = 0
        for s in subviews {
            let z = s.sizeThatFits(.unspecified)
            if x > bounds.minX && x + z.width > bounds.maxX { x = bounds.minX; y += rowH + spacing; rowH = 0 }
            s.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(z))
            x += z.width + spacing
            rowH = max(rowH, z.height)
        }
    }
}

// MARK: - Пошук черги за адресою (/api/addr/…)

struct Named: Codable, Identifiable, Hashable { let id: Int; let text: String }

@MainActor
final class AddrFinder: ObservableObject {
    @Published var sq = ""
    @Published var tq = ""
    @Published var hq = ""
    @Published var sl: [Named] = []
    @Published var tl: [Named] = []
    @Published var set: Named? = nil
    @Published var st: Named? = nil
    @Published var houses: [String]? = nil
    @Published var house: String? = nil
    @Published var busy: String? = nil
    @Published var err: String? = nil
    @Published var res: [String]? = nil
    /// що не вдалося через зв'язок: для кнопки «Спробувати ще раз»
    enum Fail: Equatable { case search(String), street(Named), house(String) }
    @Published var fail: Fail? = nil
    private var task: Task<Void, Never>? = nil
    private static var cache: [String: Data] = [:]

    func get<T: Decodable>(_ path: String, _ t: T.Type) async throws -> T {
        if let d = AddrFinder.cache[path] { return try JSONDecoder().decode(T.self, from: d) }
        guard let url = URL(string: SITE + "/api/addr/" + path) else { throw URLError(.badURL) }
        let (d, r) = try await Net.priv.data(from: url)
        guard (r as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        let v = try JSONDecoder().decode(T.self, from: d)
        AddrFinder.cache[path] = d
        return v
    }

    private func enc(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed.subtracting(CharacterSet(charactersIn: "&+=?"))) ?? s }

    func search(_ kind: String) {
        task?.cancel()
        let q = (kind == "s" ? sq : tq).trimmingCharacters(in: .whitespaces)
        task = Task {
            try? await Task.sleep(nanoseconds: 280_000_000)
            if Task.isCancelled { return }
            fail = nil
            do {
                if kind == "s" {
                    if q.count < 2 { sl = []; err = nil; return }
                    let l = try await get("settlements?term=" + enc(q), [Named].self)
                    if Task.isCancelled { return }
                    sl = l; err = l.isEmpty ? "Нічого не знайдено. Спробуйте коротше, наприклад «Хмельн»." : nil
                } else {
                    guard let s = set else { return }
                    if q.isEmpty { tl = []; err = nil; return }
                    let l = try await get("streets?sid=\(s.id)&term=" + enc(q), [Named].self)
                    if Task.isCancelled { return }
                    tl = l; err = l.isEmpty ? "Вулицю не знайдено. Введіть лише назву, без «вул.»" : nil
                }
            } catch {
                if !Task.isCancelled { err = "Сайт обленерго зараз не відповідає. Спробуйте пізніше або виберіть чергу вручну."; fail = .search(kind) }
            }
        }
    }

    func pickStreet(_ s: Named) async {
        st = s; busy = "Завантажую будинки…"; err = nil; fail = nil
        do {
            let l = try await get("houses?stid=\(s.id)", [String].self)
            if st?.id != s.id { return }   // тим часом вибрали іншу вулицю
            houses = l
        } catch {
            if st?.id != s.id { return }
            err = "Не вдалося отримати список будинків."; fail = .street(s)
        }
        busy = nil
    }

    private func same(_ s: Named, _ h: String) -> Bool { st?.id == s.id && house == h }

    struct QA: Codable { let queues: [String]? }
    func pickHouse(_ h: String) async -> String? {
        guard let s = st else { return nil }
        house = h; hq = h; res = nil; busy = "Шукаю чергу…"; err = nil; fail = nil
        defer { if same(s, h) { busy = nil } }
        do {
            let r = try await get("queue?stid=\(s.id)&house=" + enc(h), QA.self)
            guard same(s, h) else { return nil }   // тим часом вибрали інший будинок
            res = r.queues ?? []
            return res?.first
        } catch {
            guard same(s, h) else { return nil }
            err = "Сайт обленерго зараз не відповідає. Спробуйте пізніше або виберіть чергу вручну."; fail = .house(h)
            return nil
        }
    }
}

struct AddrView: View {
    @ObservedObject var af: AddrFinder
    let dark: Bool
    var check = false              // швидка перевірка адреси: без «вибрано нижче»
    let close: () -> Void
    let found: (String, String) -> Void

    private var fieldBG: Color { dark ? Color.white.opacity(0.12) : .white }
    private var itemBG: Color { dark ? Color.white.opacity(0.12) : Color.white.opacity(0.7) }
    private let ink = Color(hex: 0x111111)

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if af.set == nil {
                lbl("Населений пункт", first: true)
                field("Наприклад, Хмельницький", $af.sq) { af.search("s") }
                list(af.sl) { s in af.set = s; af.err = nil }
            } else if let s = af.set {
                lbl("Населений пункт", first: true)
                pick(s.text) { af.set = nil; af.st = nil; af.houses = nil; af.house = nil; af.res = nil; af.busy = nil; af.err = nil; af.tl = []; af.tq = ""; af.hq = "" }
            }
            if af.set != nil && af.st == nil {
                lbl("Вулиця")
                field("Почніть вводити назву", $af.tq) { af.search("t") }
                list(af.tl) { s in Task { await af.pickStreet(s) } }
            } else if let st = af.st {
                lbl("Вулиця")
                pick(st.text) { af.busy = nil; af.st = nil; af.houses = nil; af.house = nil; af.hq = ""; af.res = nil; af.err = nil }
            }
            if af.st != nil, let hs = af.houses {
                lbl("Будинок")
                field("Номер будинку", $af.hq) { if af.hq != af.house { af.res = nil } }
                let f = af.hq.trimmingCharacters(in: .whitespaces).lowercased()
                let H = hs.filter { f.isEmpty || $0.lowercased().hasPrefix(f) }
                Flow(spacing: 6) {
                    ForEach(Array(H.prefix(40)), id: \.self) { h in
                        let on = h == af.house
                        Button { choose(h) } label: {
                            Text(h).font(AppFont.manrope(16, .extraBold))
                                .foregroundColor(on ? Theme.y : (dark ? Theme.onInk : ink))
                                .padding(.horizontal, 10).frame(minWidth: 52, minHeight: 44)
                                .background(on ? ink : itemBG, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(Press())
                    }
                    if H.count > 40 { Text("ще \(H.count - 40)…").font(AppFont.manrope(14, .medium)).opacity(0.7).frame(minHeight: 44) }
                    if H.isEmpty { Text("Такого номера немає в довіднику обленерго.").font(AppFont.manrope(15, .bold)).frame(minHeight: 44) }
                }
                .padding(.top, 6)
            }
            if let b = af.busy {
                HStack(spacing: 6) { ProgressView().tint(Theme.onInk).scaleEffect(0.8); Text(b) }
                    .font(AppFont.manrope(16, .bold)).padding(.top, 10)
            }
            if let e = af.err {
                Text(e).font(AppFont.manrope(16, .bold)).padding(.top, 10)
                if let f = af.fail {
                    Button("Спробувати ще раз") { again(f) }
                        .font(AppFont.manrope(16, .bold)).underline()
                        .frame(minHeight: 44).buttonStyle(.plain)
                }
            }
            if let r = af.res { result(r).padding(.top, 12) }
            Button("Сховати пошук", action: close)
                .font(AppFont.manrope(16, .bold)).underline()
                .frame(minHeight: 44)
                .buttonStyle(.plain)
                .padding(.top, 10)
        }
        .padding(14)
        .background(dark ? Color.white.opacity(0.08) : Color.white.opacity(0.55), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .padding(.bottom, 16)
    }

    private func choose(_ h: String) {
        Task {
            if let q = await af.pickHouse(h), let st = af.st {
                let short = st.text.replacingOccurrences(of: #"\s*\(.*\)\s*$"#, with: "", options: .regularExpression)
                found(q, short + ", " + h)
            }
        }
    }

    private func again(_ f: AddrFinder.Fail) {
        switch f {
        case .search(let k): af.search(k)
        case .street(let s): Task { await af.pickStreet(s) }
        case .house(let h): choose(h)
        }
    }

    private func lbl(_ t: String, first: Bool = false) -> some View {
        Text(t).font(AppFont.manrope(14, .extraBold)).padding(.top, first ? 0 : 10).padding(.bottom, 4)
    }

    private func field(_ ph: String, _ b: Binding<String>, onEdit: @escaping () -> Void) -> some View {
        TextField("", text: b, prompt: Text(ph).foregroundColor((dark ? Color.white : ink).opacity(0.45)))
            .font(AppFont.manrope(17, .bold))
            .foregroundColor(dark ? Theme.onInk : ink)
            .autocorrectionDisabled()
            .padding(.horizontal, 14).frame(minHeight: 50)
            .background(fieldBG, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .onChange(of: b.wrappedValue) { _ in onEdit() }
    }

    private func list(_ items: [Named], pick: @escaping (Named) -> Void) -> some View {
        VStack(spacing: 4) {
            ForEach(items) { x in
                Button { pick(x) } label: {
                    Text(x.text).font(AppFont.manrope(16, .medium)).multilineTextAlignment(.leading)
                        .foregroundColor(dark ? Theme.onInk : ink)
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .background(itemBG, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(Press(scale: 0.98))
            }
        }
        .padding(.top, 6)
    }

    private func pick(_ t: String, change: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            Text(t).font(AppFont.manrope(16, .bold)).lineLimit(1).truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("Змінити", action: change).font(AppFont.manrope(16, .bold)).underline()
                .padding(.horizontal, 8).frame(minHeight: 40).buttonStyle(.plain)
        }
        .foregroundColor(dark ? Theme.onInk : ink)
        .padding(.leading, 14).padding(.trailing, 6).frame(minHeight: 50)
        .background(fieldBG, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    @ViewBuilder
    private func result(_ r: [String]) -> some View {
        Group {
            if r.count == 1 {
                (Text(check ? "Черга: " : "Ваша черга: ") + Text(r[0]).font(AppFont.unbounded(22, .extraBold)) + Text(check ? "" : " — вибрано нижче"))
            } else if !r.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Будинок має кілька черг: ") + Text(r.joined(separator: ", ")).font(AppFont.unbounded(22, .extraBold))
                    Text(check ? "Нижче показано першу з них." : "Уточніть свою в рахунку за світло; першу вибрано нижче.").font(AppFont.manrope(16, .medium))
                }
            } else {
                Text("Для цієї адреси черги немає — схоже, її не відключають за графіком.")
            }
        }
        .font(AppFont.manrope(16, .extraBold))
        .foregroundColor(dark ? ink : Theme.y)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14).padding(.vertical, 12)
        .background(dark ? Theme.y : ink, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .transition(.scale(scale: 0.7).combined(with: .opacity))
    }
}
