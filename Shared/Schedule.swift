import Foundation
import SwiftUI

// Спільне для програми і віджетів: київський час, графік черги, запити до сервера, кольори.

let QUEUES = ["1.1", "1.2", "2.1", "2.2", "3.1", "3.2", "4.1", "4.2", "5.1", "5.2", "6.1", "6.2"]

enum Kyiv {
    static let tz: TimeZone = TimeZone(identifier: "Europe/Kyiv") ?? TimeZone(identifier: "Europe/Kiev") ?? .current
    static let cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = tz
        c.locale = Locale(identifier: "uk_UA")
        return c
    }()
    static func startOfDay(_ d: Date) -> Date { cal.startOfDay(for: d) }
    static func dayString(_ d: Date) -> String {
        let c = cal.dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
    static func date(fromDay s: String) -> Date? {
        let p = s.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3 else { return nil }
        return cal.date(from: DateComponents(year: p[0], month: p[1], day: p[2]))
    }
    static func hm(_ d: Date) -> String {
        let c = cal.dateComponents([.hour, .minute], from: d)
        return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
    }
    static func hm(minutes m: Int) -> String { m >= 1440 ? "24:00" : String(format: "%02d:%02d", m / 60, m % 60) }
    static func isSameDay(_ a: Date, _ b: Date) -> Bool { dayString(a) == dayString(b) }
    static func dayTitle(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "uk_UA")
        f.timeZone = tz
        f.dateFormat = "EEEE, d MMMM"
        return f.string(from: d)
    }
}

// відрізок відключення: хвилини від початку доби
struct Interval: Codable, Hashable {
    var a: Int
    var b: Int
    var minutes: Int { b - a }
}

func durationText(_ minutes: Int) -> String {
    let h = minutes / 60, m = minutes % 60
    if h > 0 && m > 0 { return "\(h) год \(m) хв" }
    if h > 0 { return "\(h) год" }
    return "\(m) хв"
}

struct QueueSchedule: Codable, Equatable {
    var queue: String
    var day: String            // дата «сьогодні» за Києвом, РРРР-ММ-ДД
    var today: [Interval]?     // nil — графік не опубліковано
    var tomorrow: [Interval]?
    var updated: Date?
    var fetchedAt: Date
    var corrected: Bool = false

    var dayStart: Date { Kyiv.date(fromDay: day) ?? Kyiv.startOfDay(fetchedAt) }

    func dayStart(offset: Int) -> Date { Kyiv.cal.date(byAdding: .day, value: offset, to: dayStart) ?? dayStart }

    func intervals(offset: Int) -> [Interval]? { offset == 0 ? today : offset == 1 ? tomorrow : nil }

    /// 0 — світло є, 1 — світла немає, nil — невідомо
    func value(at t: Date) -> Int? {
        for off in 0...1 {
            let s = dayStart(offset: off), e = dayStart(offset: off + 1)
            if t >= s && t < e {
                guard let L = intervals(offset: off) else { return nil }
                let m = Int(t.timeIntervalSince(s) / 60)
                return L.contains { m >= $0.a && m < $0.b } ? 1 : 0
            }
        }
        return nil
    }

    private func boundaries() -> [Date] {
        var out: Set<Date> = [dayStart]
        for off in 0...1 {
            guard let L = intervals(offset: off) else { continue }
            let base = dayStart(offset: off)
            for x in L {
                out.insert(base.addingTimeInterval(Double(x.a) * 60))
                out.insert(base.addingTimeInterval(Double(x.b) * 60))
            }
            out.insert(dayStart(offset: off + 1))
        }
        return out.sorted()
    }

    /// наступна зміна стану після t
    func nextChange(after t: Date) -> (at: Date, value: Int?)? {
        guard let v = value(at: t) else { return nil }
        for b in boundaries() where b > t {
            let nv = value(at: b)
            if nv != v { return (b, nv) }
        }
        return nil
    }

    /// коли почався поточний стан
    func since(_ t: Date) -> Date {
        let v = value(at: t)
        for b in boundaries().reversed() where b <= t {
            if value(at: b.addingTimeInterval(-1)) != v { return b }
        }
        return dayStart
    }

    static let sample = QueueSchedule(queue: "3.1", day: Kyiv.dayString(Date()),
                                      today: [Interval(a: 360, b: 600), Interval(a: 840, b: 1080)],
                                      tomorrow: nil, updated: Date(), fetchedAt: Date())
}

// ---------- сервер ----------
struct APIError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

enum API {
    static let defaultBase = "https://svitlo.svitlo-hm.workers.dev"

    static func toMin(_ s: String) -> Int {
        let p = s.split(separator: ":").compactMap { Int($0) }
        return (p.first ?? 0) * 60 + (p.count > 1 ? p[1] : 0)
    }

    static func iso(_ s: String?) -> Date? {
        guard let s else { return nil }
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: s) { return d }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: s)
    }

    private struct V1Now: Decodable {
        struct O: Decodable { let from: String; let to: String }
        struct Checked: Decodable { let correctedFromOblenergo: Bool? }
        let queue: String
        let now: String
        let today: [O]?
        let tomorrow: [O]?
        let updated: String?
        let checked: Checked?
    }

    private struct PublicStatus: Decodable {
        let q: String
        let date: String
        let today: [[Int]]?
        let tomorrow: [[Int]]?
        let updated: String?
    }

    private static func get(_ url: URL, key: String?) async throws -> Data {
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        if let key, !key.isEmpty { req.setValue("Bearer " + key, forHTTPHeaderField: "Authorization") }
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if code == 401 { throw APIError(message: "Неправильний ключ API. Перевірте його в налаштуваннях.") }
        if code == 429 { throw APIError(message: "Забагато запитів. Спробуйте за кілька хвилин.") }
        guard code == 200 else { throw APIError(message: "Сервер відповів \(code)") }
        return data
    }

    /// приватний API з ключем — для програми
    static func fetch(queue: String, base: String, key: String) async throws -> QueueSchedule {
        guard let url = URL(string: base.trimmingCharacters(in: .whitespaces) + "/api/v1/now/" + queue) else {
            throw APIError(message: "Неправильна адреса сервера")
        }
        let j = try JSONDecoder().decode(V1Now.self, from: try await get(url, key: key))
        let conv: ([V1Now.O]?) -> [Interval]? = { $0?.map { Interval(a: toMin($0.from), b: toMin($0.to)) } }
        return QueueSchedule(queue: j.queue, day: String(j.now.prefix(10)), today: conv(j.today), tomorrow: conv(j.tomorrow),
                             updated: iso(j.updated), fetchedAt: Date(), corrected: j.checked?.correctedFromOblenergo ?? false)
    }

    /// відкритий стан черги без ключа — для віджетів (той самий, що й у веб-програмі)
    static func fetchPublic(queue: String, base: String = defaultBase) async throws -> QueueSchedule {
        guard let url = URL(string: base + "/api/status?q=" + queue) else { throw APIError(message: "Неправильна адреса сервера") }
        let j = try JSONDecoder().decode(PublicStatus.self, from: try await get(url, key: nil))
        let conv: ([[Int]]?) -> [Interval]? = { $0?.compactMap { $0.count == 2 ? Interval(a: $0[0], b: $0[1]) : nil } }
        return QueueSchedule(queue: j.q, day: j.date, today: conv(j.today), tomorrow: conv(j.tomorrow), updated: iso(j.updated), fetchedAt: Date())
    }
}

// ---------- кольори ----------
extension Color {
    static let svYellow = Color(red: 1.0, green: 0.824, blue: 0.247)
    static let svNavy = Color(red: 0.055, green: 0.165, blue: 0.361)
    static let svBlue = Color(red: 0.11, green: 0.33, blue: 0.85)
    static let svInk = Color(red: 0.08, green: 0.09, blue: 0.11)
}

// смуга доби: жовте — світло є, синє — відключення, риска — зараз
struct DayBar: View {
    let intervals: [Interval]?
    var now: Date? = nil
    var dayStart: Date
    var light: Color = .svYellow
    var off: Color = .svBlue

    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            ZStack(alignment: .leading) {
                Rectangle().fill(intervals == nil ? Color.gray.opacity(0.3) : light)
                if let L = intervals {
                    ForEach(L, id: \.self) { x in
                        Rectangle().fill(off)
                            .frame(width: max(1, w * CGFloat(x.b - x.a) / 1440), height: h)
                            .offset(x: w * CGFloat(x.a) / 1440)
                    }
                }
                if let now {
                    let m = now.timeIntervalSince(dayStart) / 60
                    if m >= 0 && m < 1440 {
                        Rectangle().fill(Color.svInk).frame(width: 2.5, height: h)
                            .offset(x: w * CGFloat(m) / 1440 - 1)
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: min(h / 2.5, 10), style: .continuous))
        }
    }
}
