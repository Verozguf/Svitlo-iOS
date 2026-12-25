import Foundation

struct Change { let t: Date; let v: Int }     // v: 0 — світло є, 1 — немає, -1 — невідомо

/// Готовий перелік моментів, коли стан змінюється. Будується один раз на графік; далі «що зараз»,
/// «коли зміниться» і «відколи» — короткий пошук у списку, без календаря й сортування щоразу.
struct Track {
    let ch: [Change]      // за зростанням часу; до першого моменту графіка немає (-1)

    init(_ map: [String: DayM]) {
        var out: [Change] = []
        func add(_ t: Date, _ v: Int) {
            if let l = out.last, t <= l.t { out.removeLast() }      // та сама мить: 24:00 і 00:00 наступного дня
            if (out.last?.v ?? -1) != v { out.append(Change(t: t, v: v)) }
        }
        for k in map.keys.sorted() {
            guard let m = map[k] else { continue }
            for p in Sched.periods(m) where p[1] > p[0] { add(K.at(k, p[0]), p[2]) }
            add(K.at(k, 1440), -1)                                  // далі невідомо, якщо немає наступного дня
        }
        ch = out
    }

    func v(_ now: Date) -> Int { ch.last(where: { $0.t <= now })?.v ?? -1 }
    /// Найближча справжня зміна. Початок першого відомого дня зі світлом — не «світло дали»:
    /// до нього графіка просто не було, тож такого сповіщення бути не має.
    func next(_ now: Date) -> Change? {
        let c = v(now)
        for i in ch.indices where ch[i].t > now && ch[i].v != c {
            if ch[i].v == 0 && (i == 0 || ch[i - 1].v == -1) { continue }
            return ch[i]
        }
        return nil
    }
    /// відколи триває нинішній стан; якщо невідомо або понад 48 год тому — 12 годин тому
    func prev(_ now: Date) -> Date {
        if let c = ch.last(where: { $0.t <= now }), now.timeIntervalSince(c.t) <= 48 * 3600 { return c.t }
        return now.addingTimeInterval(-12 * 3600)
    }
    func changes(from now: Date, limit: Int) -> [Change] {
        var out: [Change] = [], t = now
        while out.count < limit, let n = next(t) { out.append(n); t = n.t }
        return out
    }
}

// Розрахунок стану за графіком — спільний для програми, віджетів і Live Activity (як dayMap/valAt/nextChange на сайті).
enum Sched {
    static func dayMap(_ doc: Doc?, _ q: String) -> [String: DayM] {
        var out: [String: DayM] = [:]
        guard let D = doc else { return out }
        for part in [D.yesterday, D.today, D.tomorrow] {
            guard let part, let date = part.date, part.sourceStatus != "not_published",
                  let x = part.queues?[q], let o = x.outages else { continue }
            let off = o.map { [toMin($0.from), toMin($0.to)] }.filter { $0[1] > $0[0] }
            let was = (x.shifted == true ? x.previousOutages ?? [] : []).map { [toMin($0.from), toMin($0.to)] }.filter { $0[1] > $0[0] }
            out[date] = DayM(off: off, was: was, shifted: x.shifted == true)
        }
        return out
    }

    static func valAt(_ map: [String: DayM], _ t: Date) -> Int {
        guard let m = map[K.key(t)] else { return -1 }
        let mm = K.minute(t)
        return m.off.contains(where: { mm >= $0[0] && mm < $0[1] }) ? 1 : 0
    }

    // Одноразові запити. Де моментів багато (віджет, екран) — один раз побудувати Track і питати його.
    static func nextChange(_ map: [String: DayM], _ now: Date) -> Change? { Track(map).next(now) }
    static func prevChange(_ map: [String: DayM], _ now: Date) -> Date { Track(map).prev(now) }

    static func periods(_ m: DayM) -> [[Int]] {
        var p: [[Int]] = [], c = 0
        for o in merged(m.off) {   // без накладань: інакше сума годин була б більша за справжню
            if o[0] > c { p.append([c, o[0], 0]) }
            p.append([max(o[0], c), o[1], 1])
            c = max(c, o[1])
        }
        if c < 1440 { p.append([c, 1440, 0]) }
        return p
    }


    /// Свій сервер, а якщо він не відповів — Pixel-Svitla напряму. saved — графік, який уже є на телефоні:
    /// Pixel-Svitla буває помиляється (23.12.2026), тож дні, перевірені сервером, він одразу не затирає.
    static let dataURL = "https://pixel-svitla.pixel-svitla.workers.dev/api/schedule.json"

    static func fetch(saved: Doc?) async throws -> Doc {
        if let d = try? await get(SITE + "/api/schedule"), d.today != nil { return d }
        let d = try await get(dataURL + "?t=\(Int(Date().timeIntervalSince1970 / 60))")
        // запасне джерело може віддати старий знімок (так уже було 9 грудня) — беремо лише свіжий
        let now = Date(), ok = [K.key(now), K.key(K.addDays(now, -1))]
        guard let td = d.today?.date, ok.contains(td) else { throw URLError(.cannotParseResponse) }
        return keepServerDays(saved, direct: d, now: now)
    }

    /// Сервер мовчить: дні, які він уже дав, лишаються, а з Pixel-Svitla беремо лише ті, яких на телефоні немає.
    /// Якщо сервер мовчить понад 3 години, а Pixel-Svitla відтоді змінив графік, беремо весь його графік.
    static func keepServerDays(_ saved: Doc?, direct: Doc, now: Date) -> Doc {
        guard let saved, let ok = parseISO(saved.okAt) else { return direct }
        if now.timeIntervalSince(ok) > 3 * 3600, let u = parseISO(direct.updatedAt), u > ok { return direct }
        let live: (DayPart?) -> DayPart? = { p in p?.sourceStatus != "not_published" && p?.queues?.isEmpty == false ? p : nil }
        // лише дні з дописів обленерго: узяте раніше з Pixel-Svitla має оновлюватися разом із ним
        let mine = [saved.yesterday, saved.today, saved.tomorrow].compactMap(live).filter { $0.source == "hoe.com.ua" }
        let other = [direct.yesterday, direct.today, direct.tomorrow].compactMap(live)
        func day(_ n: Int) -> DayPart? {
            let k = K.key(K.addDays(now, n))
            return mine.first { $0.date == k } ?? other.first { $0.date == k }
        }
        guard !mine.isEmpty, let td = day(0) else { return direct }
        var out = saved
        out.via = "kept"
        out.yesterday = day(-1); out.today = td; out.tomorrow = day(1)
        return out
    }

    private static func get(_ s: String) async throws -> Doc {
        guard let url = URL(string: s) else { throw URLError(.badURL) }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        let (d, r) = try await Net.priv.data(for: req)   // без дискового кешу; те саме з’єднання, що й для датчика
        guard (r as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return try JSONDecoder().decode(Doc.self, from: d)
    }

    /// усі майбутні моменти зміни стану (для розкладу віджета)
    static func changes(_ map: [String: DayM], from now: Date, limit: Int = 12) -> [Change] { Track(map).changes(from: now, limit: limit) }

    /// Останній проміжок дня триває й після півночі: скільки хвилин наступного дня (1440 — увесь день).
    /// nil — опівночі стан змінюється або графіка на наступний день ще немає.
    static func overnight(_ m: DayM, next: DayM?) -> Int? {
        guard let next, let a = periods(m).last, let b = periods(next).first, a[2] == b[2] else { return nil }
        return b[1]
    }

    /// Скільки ще сьогодні без світла, хвилини, рахуючи від хвилини nm
    static func leftOff(_ m: DayM, from nm: Int) -> Int {
        merged(m.off).reduce(0) { $0 + max(0, $1[1] - max($1[0], nm)) }
    }

    /// «Сьогодні ще без світла 3 год»; nil — ще нічого не минуло (те саме число вже в підсумку) або відключень немає
    static func leftText(_ m: DayM, from nm: Int) -> String? {
        let all = total(m.off), left = leftOff(m, from: nm)
        if all == 0 || left == all { return nil }
        return left == 0 ? "Сьогодні відключень більше немає" : "Сьогодні ще без світла " + durM(left)
    }

    // MARK: порівняння графіків

    /// Відключення за порядком, без порожніх; ті, що торкаються, — разом
    static func merged(_ x: [[Int]]) -> [[Int]] {
        var out: [[Int]] = []
        for o in x.filter({ $0.count == 2 && $0[1] > $0[0] }).sorted(by: { $0[0] < $1[0] }) {
            if let l = out.last, o[0] <= l[1] { out[out.count - 1][1] = max(l[1], o[1]) } else { out.append(o) }
        }
        return out
    }
    /// Години, які є в a, але яких немає в b
    static func minus(_ a: [[Int]], _ b: [[Int]]) -> [[Int]] {
        let cut = merged(b)
        var out: [[Int]] = []
        for o in merged(a) {
            var s = o[0]
            for c in cut where c[1] > s && c[0] < o[1] {
                if c[0] > s { out.append([s, c[0]]) }
                s = max(s, c[1])
            }
            if s < o[1] { out.append([s, o[1]]) }
        }
        return out
    }
    static func hours(_ x: [[Int]]) -> String { x.map { fm($0[0]) + "–" + fm($0[1]) }.joined(separator: ", ") }
    static func total(_ x: [[Int]]) -> Int { merged(x).reduce(0) { $0 + $1[1] - $1[0] } }

    /// «Додали відключення 14:00–16:00, прибрали 18:00–20:00»; nil — нема з чим порівняти або нічого не змінилося
    static func diffText(was: [[Int]], off: [[Int]]) -> String? {
        if was.isEmpty { return nil }
        let add = minus(off, was), del = minus(was, off)
        if add.isEmpty && del.isEmpty { return nil }
        if del.isEmpty { return "Додали відключення " + hours(add) }
        if add.isEmpty { return "Прибрали відключення " + hours(del) }
        return "Додали відключення " + hours(add) + ", прибрали " + hours(del)
    }
    /// «Завтра без світла 2 год, на 3 год менше, ніж сьогодні»
    static func tomorrowText(today: [[Int]], tomorrow: [[Int]]) -> String {
        let a = total(today), b = total(tomorrow)
        if b == 0 { return a == 0 ? "Завтра відключень немає, як і сьогодні" : "Завтра відключень немає, а сьогодні без світла " + durM(a) }
        let head = "Завтра без світла " + durM(b)
        if a == b { return head + ", як і сьогодні" }
        return head + ", на " + durM(abs(a - b)) + (b < a ? " менше" : " більше") + ", ніж сьогодні"
    }

    /// «Світло є» / «Світла немає» / «Графіка немає»
    static func label(_ v: Int) -> String { v == 0 ? "Світло є" : v == 1 ? "Світла немає" : "Графіка немає" }

    /// Що писати, коли графіка на сьогодні немає. ok — коли сайт обленерго перевірено (Doc.notAnnounced).
    /// З часом перевірки, бо віджет і Live Activity можуть довго висіти без оновлення.
    static func emptyText(_ ok: Date?, short: Bool = false) -> String {
        guard let ok else { return short ? "ще не опубліковано" : "Графік на сьогодні ще не опубліковано" }
        return short ? "не оголошено" : "Станом на \(K.tm(ok)) відключень не оголошено"
    }

    /// «Відключення о 16:00» / «Увімкнуть завтра о 06:00»
    static func nextText(_ n: Change?, now: Date) -> String {
        guard let n else { return "Змін за графіком більше немає" }
        // невідоме починається вже після завтра — графік на завтра є, і відключень у ньому більше немає
        if n.v == -1 { return K.dayDiff(n.t, now) > 1 ? "До кінця завтра без відключень" : "Графік на завтра ще не опубліковано" }
        return (n.v == 0 ? "Увімкнуть " : "Відключення ") + (K.dayDiff(n.t, now) > 0 ? "завтра о " : "о ") + K.tm(n.t)
    }
}
