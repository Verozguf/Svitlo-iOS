import Foundation

// Розрахунки графіка за київським часом (як на сайті).
struct Period: Identifiable, Hashable {
    let from: Int   // хвилини від початку доби
    let to: Int
    let off: Bool   // true — без світла
    var id: Int { from }
    var minutes: Int { to - from }
}

enum Sched {
    static let kyiv: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Kyiv") ?? .current
        c.locale = Locale(identifier: "uk_UA")
        return c
    }()

    static func minutes(_ hm: String) -> Int {
        let p = hm.split(separator: ":").compactMap { Int($0) }
        return p.count == 2 ? p[0] * 60 + p[1] : 0
    }

    static func hm(_ m: Int) -> String {
        m >= 1440 ? "24:00" : String(format: "%02d:%02d", m / 60, m % 60)
    }

    /// Хвилина доби зараз у Києві (з дробом — для позначки «зараз»).
    static func nowMinute(_ d: Date = Date()) -> Double {
        let c = kyiv.dateComponents([.hour, .minute, .second], from: d)
        return Double((c.hour ?? 0) * 60 + (c.minute ?? 0)) + Double(c.second ?? 0) / 60
    }

    /// Доба, розбита на відрізки «є / немає світла».
    static func periods(_ outages: [Outage]) -> [Period] {
        var res: [Period] = [], cur = 0
        for o in outages.sorted(by: { minutes($0.from) < minutes($1.from) }) {
            let a = minutes(o.from), b = minutes(o.to)
            guard b > a else { continue }
            if a > cur { res.append(Period(from: cur, to: a, off: false)) }
            if let last = res.last, last.off, last.to >= a {
                res[res.count - 1] = Period(from: last.from, to: max(last.to, b), off: true)
            } else {
                res.append(Period(from: max(a, cur), to: b, off: true))
            }
            cur = max(cur, b)
        }
        if cur < 1440 { res.append(Period(from: cur, to: 1440, off: false)) }
        return res
    }

    /// «16 год», «2 год 30 хв», «45 хв»
    static func dur(_ m: Int) -> String {
        let h = m / 60, mm = m % 60
        if h == 0 { return "\(mm) хв" }
        return mm == 0 ? "\(h) год" : "\(h) год \(mm) хв"
    }

    /// Відлік як на сайті: «0:59:57»
    static func clock(_ seconds: Int) -> String {
        let s = max(0, seconds)
        return String(format: "%d:%02d:%02d", s / 3600, (s / 60) % 60, s % 60)
    }

    /// «субота, 12 грудня»
    static func dayTitle(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "uk_UA")
        f.timeZone = kyiv.timeZone
        f.dateFormat = "EEEE, d MMMM"
        return f.string(from: d)
    }

    static func time(_ d: Date) -> String {
        let f = DateFormatter()
        f.timeZone = kyiv.timeZone
        f.dateFormat = "HH:mm"
        return f.string(from: d)
    }
}
