import Foundation

struct Change { let t: Date; let v: Int }     // v: 0 — світло є, 1 — немає, -1 — невідомо

// Розрахунок стану за графіком — спільний для програми, віджетів і Live Activity (як dayMap/valAt/nextChange на сайті).
enum Sched {
    static func dayMap(_ doc: Doc?, _ q: String) -> [String: DayM] {
        var out: [String: DayM] = [:]
        guard let D = doc else { return out }
        for part in [D.yesterday, D.today, D.tomorrow] {
            guard let part, let date = part.date, part.sourceStatus != "not_published",
                  let x = part.queues?[q], let o = x.outages else { continue }
            let off = o.map { [toMin($0.from), toMin($0.to)] }.filter { $0[1] > $0[0] }
            let was = (x.shifted == true ? x.previousOutages ?? [] : []).map { [toMin($0.from), toMin($0.to)] }
            out[date] = DayM(off: off, was: was, shifted: x.shifted == true)
        }
        return out
    }

    static func valAt(_ map: [String: DayM], _ t: Date) -> Int {
        guard let m = map[K.key(t)] else { return -1 }
        let mm = K.minute(t)
        return m.off.contains(where: { mm >= $0[0] && mm < $0[1] }) ? 1 : 0
    }

    static func nextChange(_ map: [String: DayM], _ now: Date) -> Change? {
        let c = valAt(map, now)
        var pts: [Date] = []
        for (k, m) in map {
            for o in m.off { pts.append(K.at(k, o[0])); pts.append(K.at(k, o[1])) }
            pts.append(K.at(k, 1440))
        }
        for p in pts.sorted() where p > now {
            let v = valAt(map, p)
            if v != c { return Change(t: p, v: v) }
        }
        return nil
    }

    static func prevChange(_ map: [String: DayM], _ now: Date) -> Date {
        let c = valAt(map, now)
        var t = now.addingTimeInterval(-60)
        var i = 0
        while i < 48 * 60 {
            if valAt(map, t) != c { return t.addingTimeInterval(60) }
            t = t.addingTimeInterval(-300)
            i += 5
        }
        return now.addingTimeInterval(-12 * 3600)
    }

    static func periods(_ m: DayM) -> [[Int]] {
        var p: [[Int]] = [], c = 0
        for o in m.off.sorted(by: { $0[0] < $1[0] }) {
            if o[0] > c { p.append([c, o[0], 0]) }
            p.append([max(o[0], c), o[1], 1])
            c = max(c, o[1])
        }
        if c < 1440 { p.append([c, 1440, 0]) }
        return p
    }


    /// той самий документ, що бере сайт: свій сервер, а якщо він не відповів — Pixel-Svitla напряму (як load() на сайті)
    static let dataURL = "https://pixel-svitla.pixel-svitla.workers.dev/api/schedule.json"

    static func fetch() async throws -> Doc {
        if let d = try? await get(SITE + "/api/schedule"), d.today != nil { return d }
        let d = try await get(dataURL + "?t=\(Int(Date().timeIntervalSince1970 / 60))")
        // запасне джерело може віддати старий знімок (так уже було 9 грудня) — беремо лише свіжий
        let now = Date(), ok = [K.key(now), K.key(K.addDays(now, -1))]
        guard let td = d.today?.date, ok.contains(td) else { throw URLError(.cannotParseResponse) }
        return d
    }

    private static func get(_ s: String) async throws -> Doc {
        guard let url = URL(string: s) else { throw URLError(.badURL) }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        let (d, r) = try await URLSession.shared.data(for: req)
        guard (r as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return try JSONDecoder().decode(Doc.self, from: d)
    }

    /// усі майбутні моменти зміни стану (для розкладу віджета)
    static func changes(_ map: [String: DayM], from now: Date, limit: Int = 12) -> [Change] {
        var out: [Change] = []
        var t = now
        while out.count < limit, let n = nextChange(map, t) {
            out.append(n)
            t = n.t
        }
        return out
    }

    /// «Світло є» / «Світла немає» / «Графіка немає»
    static func label(_ v: Int) -> String { v == 0 ? "Світло є" : v == 1 ? "Світла немає" : "Графіка немає" }

    /// «Відключення о 16:00» / «Увімкнуть завтра о 06:00»
    static func nextText(_ n: Change?, now: Date) -> String {
        guard let n else { return "Змін за графіком більше немає" }
        if n.v == -1 { return "Графік на завтра ще не опубліковано" }
        return (n.v == 0 ? "Увімкнуть " : "Відключення ") + (K.dayDiff(n.t, now) > 0 ? "завтра о " : "о ") + K.tm(n.t)
    }
}
