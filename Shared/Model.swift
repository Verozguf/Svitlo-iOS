import Foundation

let QS = ["1.1", "1.2", "2.1", "2.2", "3.1", "3.2", "4.1", "4.2", "5.1", "5.2", "6.1", "6.2"]
let SITE = "https://svitlo.svitlo-hm.workers.dev"

// MARK: - Київський час (як KD/KN/unK на сайті)

enum K {
    static let tz = TimeZone(identifier: "Europe/Kyiv") ?? TimeZone(identifier: "Europe/Kiev") ?? .current   // стара iOS знає лише стару назву
    static let cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = tz
        c.locale = Locale(identifier: "uk_UA")
        return c
    }()
    static let DN = ["нд", "пн", "вт", "ср", "чт", "пт", "сб"]
    static let MN = ["січня", "лютого", "березня", "квітня", "травня", "червня", "липня", "серпня", "вересня", "жовтня", "листопада", "грудня"]
    static let WD = ["неділя", "понеділок", "вівторок", "середа", "четвер", "пʼятниця", "субота"]

    static func parts(_ d: Date) -> DateComponents {
        cal.dateComponents([.year, .month, .day, .hour, .minute, .second, .weekday], from: d)
    }
    static func key(_ d: Date) -> String {
        let p = cal.dateComponents([.year, .month, .day], from: d)
        return "\(p.year ?? 0)-\(pad(p.month ?? 0))-\(pad(p.day ?? 0))"
    }
    static func minute(_ d: Date) -> Int {
        let p = cal.dateComponents([.hour, .minute], from: d)
        return (p.hour ?? 0) * 60 + (p.minute ?? 0)
    }
    static func minuteF(_ d: Date) -> Double {
        let p = parts(d)
        return Double((p.hour ?? 0) * 60 + (p.minute ?? 0)) + Double(p.second ?? 0) / 60
    }
    static func day0(_ d: Date) -> Date { cal.startOfDay(for: d) }
    static func addDays(_ d: Date, _ n: Int) -> Date { cal.date(byAdding: .day, value: n, to: d) ?? d }
    /// момент «хвилина m дня key» за Києвом
    static func at(_ key: String, _ m: Int) -> Date {
        let a = key.split(separator: "-").compactMap { Int($0) }
        guard a.count == 3 else { return Date() }
        var c = DateComponents()
        c.year = a[0]; c.month = a[1]; c.day = a[2]
        let d0 = cal.date(from: c) ?? Date()
        if m >= 1440 { return addDays(d0, m / 1440).addingTimeInterval(Double(m % 1440) * 60) }
        var c2 = c
        c2.hour = m / 60; c2.minute = m % 60
        return cal.date(from: c2) ?? d0.addingTimeInterval(Double(m) * 60)
    }
    static func dayDiff(_ a: Date, _ b: Date) -> Int {
        cal.dateComponents([.day], from: day0(b), to: day0(a)).day ?? 0
    }
    static func tm(_ d: Date) -> String { fm(minute(d)) }
    static func fdate(_ d: Date) -> String {
        let p = parts(d)
        return "\(WD[(p.weekday ?? 1) - 1]), \(p.day ?? 0) \(MN[(p.month ?? 1) - 1])"
    }
    static func dm(_ d: Date) -> String {
        let p = parts(d)
        return "\(p.day ?? 0) \(MN[(p.month ?? 1) - 1])"
    }
    static func dn(_ d: Date) -> String { DN[(parts(d).weekday ?? 1) - 1] }
}

func pad(_ n: Int) -> String { n >= 0 && n < 10 ? "0\(n)" : "\(n)" }
/// Завжди в межах доби: зіпсоване значення з мережі не має ні зламати смугу дня, ні переповнити число
func toMin(_ s: String) -> Int {
    let p = s.split(separator: ":")
    let h = min(24, max(0, Int(p.first ?? "0") ?? 0))
    let m = min(59, max(0, p.count > 1 ? Int(p[1]) ?? 0 : 0))
    return min(1440, h * 60 + m)
}
/// Відключення [від, до] у хвилинах із мережі чи пам'яті: лишаємо тільки справні пари в межах доби
func cleanOff(_ L: [[Int]]) -> [[Int]] {
    L.filter { $0.count == 2 }.map { [min(1440, max(0, $0[0])), min(1440, max(0, $0[1]))] }.filter { $0[1] > $0[0] }
}
func fm(_ m: Int) -> String { "\(pad(m / 60)):\(pad(m % 60))" }
/// «2 год 05 хв» / «45 хв» (dur на сайті)
func durMs(_ s: TimeInterval) -> String {
    let m = Int((s / 60).rounded()), h = m / 60
    return h > 0 ? "\(h) год \(pad(m % 60)) хв" : "\(m) хв"
}
/// «2:05» (durS)
func durS(_ s: TimeInterval) -> String {
    let m = Int((s / 60).rounded())
    return "\(m / 60):\(pad(m % 60))"
}
/// «2 год 30 хв» / «2 год» / «30 хв» (durM)
func durM(_ x: Int) -> String {
    let h = x / 60, m = x % 60
    return h > 0 && m > 0 ? "\(h) год \(m) хв" : h > 0 ? "\(h) год" : "\(m) хв"
}

// MARK: - Дані з /api/schedule (той самий документ, що бере сайт)

struct FromTo: Codable, Hashable { let from: String; let to: String }

struct QPart: Codable {
    var outages: [FromTo]?
    var shifted: Bool?
    var previousOutages: [FromTo]?
    var fixedBy: String?     // «hoe.com.ua» — години цієї черги уточнено за сайтом обленерго

    enum CodingKeys: String, CodingKey { case outages, shifted, previousOutages, fixedBy }
    /// Терпимо до одного зіпсованого запису: відкидаємо лише його, а не всю чергу чи весь день (як сайт)
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        outages = lossy(c, .outages)
        shifted = try? c.decodeIfPresent(Bool.self, forKey: .shifted)
        previousOutages = lossy(c, .previousOutages)
        fixedBy = try? c.decodeIfPresent(String.self, forKey: .fixedBy)
    }
}

private struct Maybe<T: Decodable>: Decodable {
    let v: T?
    init(from decoder: Decoder) throws { v = try? decoder.singleValueContainer().decode(T.self) }
}
private func lossy(_ c: KeyedDecodingContainer<QPart.CodingKeys>, _ k: QPart.CodingKeys) -> [FromTo]? {
    guard let a = try? c.decodeIfPresent([Maybe<FromTo>].self, forKey: k) else { return nil }
    return a.compactMap(\.v)
}

/// attention буває рядком або { text }
struct Attention: Codable {
    let text: String
    init(from decoder: Decoder) throws {
        if let s = try? decoder.singleValueContainer().decode(String.self) { text = s; return }
        struct T: Codable { let text: String? }
        text = (try? decoder.singleValueContainer().decode(T.self))?.text ?? ""
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(text)
    }
}

struct DayPart: Codable {
    var date: String?
    var sourceStatus: String?
    var queues: [String: QPart]?
    var attention: Attention?
    var source: String?      // «hoe.com.ua» — день узято із сайту обленерго
    var guessed: String?     // «redated» — обленерго підписало завтрашній графік сьогоднішньою датою
    var unread: Bool?        // допис на цей день є, але сервер не зміг його прочитати

    enum CodingKeys: String, CodingKey { case date, sourceStatus, queues, attention, source, guessed, unread }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        date = try? c.decodeIfPresent(String.self, forKey: .date)
        sourceStatus = try? c.decodeIfPresent(String.self, forKey: .sourceStatus)
        queues = (try? c.decodeIfPresent([String: Maybe<QPart>].self, forKey: .queues))?.compactMapValues(\.v)
        attention = try? c.decodeIfPresent(Attention.self, forKey: .attention)
        source = try? c.decodeIfPresent(String.self, forKey: .source)
        guessed = try? c.decodeIfPresent(String.self, forKey: .guessed)
        unread = try? c.decodeIfPresent(Bool.self, forKey: .unread)
    }
}

struct Disputed: Codable {
    var date: String?
    var queues: [String: [[Int]]]?
}

struct Fixed: Codable {
    var date: String?
    var queues: [String]?
    var ai: [String]?
}

struct Doc: Codable {
    var yesterday: DayPart?
    var today: DayPart?
    var tomorrow: DayPart?
    var disputed: Disputed?
    var fixed: Fixed?
    var okAt: String?
    var via: String?
    var updatedAt: String?
    var checkedAt: String?

    enum CodingKeys: String, CodingKey { case yesterday, today, tomorrow, disputed, fixed, okAt, via, updatedAt, checkedAt }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        yesterday = try? c.decodeIfPresent(DayPart.self, forKey: .yesterday)
        today = try? c.decodeIfPresent(DayPart.self, forKey: .today)
        tomorrow = try? c.decodeIfPresent(DayPart.self, forKey: .tomorrow)
        disputed = try? c.decodeIfPresent(Disputed.self, forKey: .disputed)
        fixed = try? c.decodeIfPresent(Fixed.self, forKey: .fixed)
        okAt = try? c.decodeIfPresent(String.self, forKey: .okAt)
        via = try? c.decodeIfPresent(String.self, forKey: .via)
        updatedAt = try? c.decodeIfPresent(String.self, forKey: .updatedAt)
        checkedAt = try? c.decodeIfPresent(String.self, forKey: .checkedAt)
    }
}

extension Doc {
    /// День без графіка: сайт обленерго сервер прочитав, а допису на сьогодні там немає. Коли перевірено; nil — сказати нічого.
    /// Ті самі правила на сервері (src/diff.js).
    func notAnnounced(_ now: Date) -> Date? {
        guard let t = today, t.date == K.key(now), t.sourceStatus == "not_published", t.unread != true,
              via == "hoe", let ok = parseISO(okAt), now.timeIntervalSince(ok) < 90 * 60 else { return nil }
        return ok
    }
}

func parseISO(_ s: String?) -> Date? {
    guard let s else { return nil }
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    if let d = f.date(from: s) { return d }
    f.formatOptions = [.withInternetDateTime]
    return f.date(from: s)
}

/// Графік черги на один день: хвилини [від, до)
struct DayM: Equatable {
    var off: [[Int]]
    var was: [[Int]]
    var shifted: Bool
}

// MARK: - Збережений стан (як S у localStorage сайту)

struct Profile: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    var q: String
    var on: Bool = true
}
extension Profile {
    // без «on» (старі дані) графік лишається, а не зникає разом з усіма іншими
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(id: try c.decode(String.self, forKey: .id),
                  name: (try? c.decode(String.self, forKey: .name)) ?? "",
                  q: try c.decode(String.self, forKey: .q),
                  on: (try? c.decode(Bool.self, forKey: .on)) ?? true)
    }
}

struct Quiet: Codable, Equatable {
    var on = false
    var from = 1380
    var to = 420
}

struct NotifS: Codable, Equatable {
    var on = false
    var lead = 30
    var chg = true
    var tmr = true
    var quiet = Quiet()
    var flip = true        // сповіщення в момент, коли світло вимикають / вмикають
    var live = false       // Live Activity: Динамічний острів і екран блокування
    var pw = false         // розетка Tapo вдома: «зникло / дали світло»
    var bot = false        // про зміни графіка пише Telegram-бот, програма не повторює

    init() {}
    enum CodingKeys: String, CodingKey { case on, lead, chg, tmr, quiet, flip, live, pw, bot }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        on = (try? c.decode(Bool.self, forKey: .on)) ?? false
        lead = (try? c.decode(Int.self, forKey: .lead)) ?? 30
        chg = (try? c.decode(Bool.self, forKey: .chg)) ?? true
        tmr = (try? c.decode(Bool.self, forKey: .tmr)) ?? true
        quiet = (try? c.decode(Quiet.self, forKey: .quiet)) ?? Quiet()
        flip = (try? c.decode(Bool.self, forKey: .flip)) ?? true
        live = (try? c.decode(Bool.self, forKey: .live)) ?? false
        pw = (try? c.decode(Bool.self, forKey: .pw)) ?? false
        bot = (try? c.decode(Bool.self, forKey: .bot)) ?? false
    }
}

struct Saved: Codable {
    var profiles: [Profile] = []
    var active: String? = nil
    var hist: [String: [String: [[Int]]]] = [:]
    var histAt: Double = 0
    var data: Doc? = nil
    var fetchedAt: Double = 0
    var notif = NotifS()
    var theme = "auto"

    init() {}
    enum CodingKeys: String, CodingKey { case profiles, active, hist, histAt, data, fetchedAt, notif, theme }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // один зіпсований запис не має стерти всі графіки
        profiles = ((try? c.decode([Maybe<Profile>].self, forKey: .profiles)) ?? []).compactMap(\.v)
        active = try? c.decodeIfPresent(String.self, forKey: .active)
        hist = ((try? c.decode([String: [String: [[Int]]]].self, forKey: .hist)) ?? [:]).mapValues { $0.mapValues(cleanOff) }
        histAt = (try? c.decode(Double.self, forKey: .histAt)) ?? 0
        data = try? c.decodeIfPresent(Doc.self, forKey: .data)
        fetchedAt = (try? c.decode(Double.self, forKey: .fetchedAt)) ?? 0
        notif = (try? c.decode(NotifS.self, forKey: .notif)) ?? NotifS()
        theme = (try? c.decode(String.self, forKey: .theme)) ?? "auto"
    }
}

func uid() -> String {
    "p" + String(Int(Date().timeIntervalSince1970 * 1000), radix: 36) + String(Int.random(in: 0..<1_679_616), radix: 36)
}


/// «Вдома світла немає з 18:20» — стан датчика вдома для віджета й Live Activity
func homeText(on: Bool, since: Double, now: Date = Date()) -> String {
    // як у програмі: «Вдома світло є · з вчора 17:31»
    let at = Date(timeIntervalSince1970: since / 1000)
    let days = K.dayDiff(now, at), p = K.parts(at)
    let day = days <= 0 ? "" : days == 1 ? "вчора " : "\(p.day ?? 0) \(K.MN[(p.month ?? 1) - 1]) "
    return (on ? "Вдома світло є" : "Вдома світла немає") + " · з " + day + K.tm(at)
}
