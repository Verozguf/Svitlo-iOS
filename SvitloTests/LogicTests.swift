import XCTest
import SwiftUI
import UserNotifications
import WidgetKit
import SQLite3
@testable import Svitlo

/// Модульні тести розрахунків: графік, стан, зміни, сповіщення, тиша, північ.
/// Дати — відносно «сьогодні» за Києвом, тож тести не застаріють.
@MainActor
final class LogicTests: XCTestCase {
    let d1 = K.key(K.addDays(Date(), 1))   // завтра
    let d2 = K.key(K.addDays(Date(), 2))   // післязавтра

    /// документ у форматі сервера: [дата: [черга: [[від, до] у хвилинах]]]
    func doc(_ days: [String: [String: [[Int]]]]) -> Doc {
        let keys = days.keys.sorted()
        func part(_ k: String) -> String {
            let qs = (days[k] ?? [:]).map { q, L in
                "\"\(q)\":{\"outages\":[" + L.map { "{\"from\":\"\(fm($0[0]))\",\"to\":\"\(fm($0[1]))\"}" }.joined(separator: ",") + "]}"
            }.joined(separator: ",")
            return "{\"date\":\"\(k)\",\"sourceStatus\":\"live\",\"queues\":{\(qs)}}"
        }
        var j: [String] = []
        if keys.count > 0 { j.append("\"today\":" + part(keys[0])) }
        if keys.count > 1 { j.append("\"tomorrow\":" + part(keys[1])) }
        return try! JSONDecoder().decode(Doc.self, from: Data(("{" + j.joined(separator: ",") + "}").utf8))
    }

    func store(_ d: Doc, profiles: [Profile] = [Profile(id: "a", name: "Дім", q: "3.1")], lead: Int = 30, quiet: Quiet = Quiet()) -> Store {
        let s = Store()
        s.S.data = d
        s.S.profiles = profiles
        s.S.active = profiles.first?.id
        s.setup = true
        s.S.notif.on = true
        s.S.notif.lead = lead
        s.S.notif.quiet = quiet
        return s
    }

    // MARK: графік

    func testStateAndNextChange() {
        let map = Sched.dayMap(doc([d1: ["3.1": [[600, 840]]]]), "3.1")
        XCTAssertEqual(Sched.valAt(map, K.at(d1, 540)), 0, "о 9:00 світло є")
        XCTAssertEqual(Sched.valAt(map, K.at(d1, 700)), 1, "об 11:40 світла немає")
        let n = Sched.nextChange(map, K.at(d1, 540))
        XCTAssertEqual(n?.t, K.at(d1, 600)); XCTAssertEqual(n?.v, 1)
        let n2 = Sched.nextChange(map, K.at(d1, 700))
        XCTAssertEqual(n2?.t, K.at(d1, 840)); XCTAssertEqual(n2?.v, 0)
    }

    func testNoScheduleIsUnknown() {
        XCTAssertEqual(Sched.valAt([:], Date()), -1)
        XCTAssertNil(Sched.nextChange([:], Date()))
    }

    /// 22:00–24:00 і 00:00–02:00 наступного дня — одне відключення: о 23:00 наступна зміна о 02:00, а не опівночі
    func testOutageAcrossMidnight() {
        let map = Sched.dayMap(doc([d1: ["3.1": [[1320, 1440]]], d2: ["3.1": [[0, 120]]]]), "3.1")
        let n = Sched.nextChange(map, K.at(d1, 1380))
        XCTAssertEqual(n?.t, K.at(d2, 120)); XCTAssertEqual(n?.v, 0)
    }

    func testPeriods() {
        let p = Sched.periods(DayM(off: [[600, 750], [0, 180]], was: [], shifted: false))
        XCTAssertEqual(p, [[0, 180, 1], [180, 600, 0], [600, 750, 1], [750, 1440, 0]])
    }

    func testBarTip() {
        let m = DayM(off: [[600, 840]], was: [], shifted: false)
        XCTAssertEqual(BarScrub.tip(m, 720), "12:00 · світла немає до 14:00")
        XCTAssertEqual(BarScrub.tip(m, 900), "15:00 · світло є до 24:00")
    }

    // MARK: сповіщення

    func leads(_ s: Store) -> [UNNotificationRequest] { Notifier.shared.buildLead(s).filter { $0.identifier.hasPrefix("lead-") } }
    func fire(_ r: UNNotificationRequest) -> Date? { (r.trigger as? UNTimeIntervalNotificationTrigger)?.nextTriggerDate() }

    func testLeadBeforeOutage() {
        let s = store(doc([d1: ["3.1": [[600, 840]]]]))
        let L = leads(s)
        XCTAssertEqual(L.count, 1)
        XCTAssertTrue(L[0].content.title.contains("10:00"), L[0].content.title)
        XCTAssertEqual(fire(L[0])!.timeIntervalSince1970, K.at(d1, 570).timeIntervalSince1970, accuracy: 5, "за 30 хв, о 9:30")
    }

    /// попередження потрапляє в тишу (23:00–07:00) — переноситься на кінець тиші, якщо ще встигає до відключення
    func testLeadMovedOutOfQuiet() {
        let s = store(doc([d1: ["3.1": [[430, 600]]]]), quiet: Quiet(on: true, from: 1380, to: 420))
        let L = leads(s)
        XCTAssertEqual(L.count, 1)
        XCTAssertEqual(fire(L[0])!.timeIntervalSince1970, K.at(d1, 420).timeIntervalSince1970, accuracy: 5, "о 7:00, коли скінчиться тиша")
        XCTAssertTrue(L[0].content.body.hasPrefix("Через 10 хв"), L[0].content.body)
    }

    /// відключення, що продовжує вчорашнє (з 00:00), не попереджається вдруге
    func testNoSecondLeadAfterMidnight() {
        let s = store(doc([d1: ["3.1": [[1320, 1440]]], d2: ["3.1": [[0, 120]]]]))
        let L = leads(s)
        XCTAssertEqual(L.count, 1, L.map(\.identifier).joined(separator: ", "))
        XCTAssertTrue(L[0].content.title.contains("22:00"))
    }

    func testFlipNotifications() {
        let s = store(doc([d1: ["3.1": [[600, 840]]]]), lead: 0)
        let F = Notifier.shared.buildLead(s).filter { $0.identifier.hasPrefix("flip-") }
        XCTAssertEqual(F.count, 2)
        XCTAssertTrue(F.contains { $0.content.title.hasSuffix("світло вимкнули") && $0.content.body.contains("14:00") })
        XCTAssertTrue(F.contains { $0.content.title.hasSuffix("світло дали") })
    }

    /// iOS тримає не більше 64 запланованих сповіщень — плануємо не більше 60, найближчі першими
    func testPendingLimit() {
        var day: [String: [[Int]]] = [:]
        for q in QS { day[q] = stride(from: 60, to: 1400, by: 90).map { [$0, $0 + 30] } }
        let profiles = QS.enumerated().map { Profile(id: "p\($0.offset)", name: "", q: $0.element) }
        let s = store(doc([d1: day, d2: day]), profiles: profiles)
        let all = Notifier.shared.buildLead(s)
        XCTAssertLessThanOrEqual(all.count, 60)
        let times = all.compactMap { $0.content.userInfo["at"] as? Double }
        XCTAssertEqual(times.count, all.count)
        XCTAssertEqual(times, times.sorted(), "найближчі мають іти першими")
    }

    /// багато графіків: останній у списку теж отримує своє найближче попередження
    func testLastProfileGetsLead() {
        var day: [String: [[Int]]] = [:]
        for q in QS { day[q] = stride(from: 300, to: 1400, by: 90).map { [$0, $0 + 30] } }
        day["6.2"] = [[60, 90]]
        let profiles = QS.enumerated().map { Profile(id: "p\($0.offset)", name: "", q: $0.element) }
        let s = store(doc([d1: day, d2: day]), profiles: profiles)
        s.S.notif.flip = false
        XCTAssertTrue(leads(s).contains { $0.identifier.hasPrefix("lead-p11-") })
    }

    func testNothingWhenOffOrNotSetUp() {
        let s = store(doc([d1: ["3.1": [[600, 840]]]]))
        s.S.notif.on = false
        XCTAssertTrue(Notifier.shared.buildLead(s).isEmpty)
        s.S.notif.on = true; s.setup = false
        XCTAssertTrue(Notifier.shared.buildLead(s).isEmpty)
    }

    // MARK: збереження

    /// якщо UserDefaults порожні (наприклад, до першого розблокування), дані читаються з запасного файлу
    func testBackupFileRestores() throws {
        Store.flushSave()   // програма сама могла щойно поставити запис у чергу
        var saved = Saved()
        saved.profiles = [Profile(id: "x", name: "Батьки", q: "4.2")]
        let data = try JSONEncoder().encode(saved)
        let ud = UserDefaults.standard, old = ud.data(forKey: "svitlo.v1"), oldFile = try? Data(contentsOf: Store.backupURL)
        defer {
            if let old { ud.set(old, forKey: "svitlo.v1") } else { ud.removeObject(forKey: "svitlo.v1") }
            if let oldFile { try? oldFile.write(to: Store.backupURL) } else { try? FileManager.default.removeItem(at: Store.backupURL) }
        }
        ud.removeObject(forKey: "svitlo.v1")
        try FileManager.default.createDirectory(at: Store.backupURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: Store.backupURL)
        XCTAssertEqual(Store.readSaved()?.profiles.first?.name, "Батьки")
    }

    /// розетка Tapo: відповідь /api/power і журнал відключень (найновіше першим, незакінчене — «триває»)
    func testPowerLog() throws {
        let json = #"{"configured":true,"on":false,"since":1766045000000,"seen":1766050000000,"err":null,"name":"Котел","log":[[1765950000000,0],[1765963000000,1],[1766045000000,0]]}"#
        let p = try JSONDecoder().decode(Power.self, from: Data(json.utf8))
        XCTAssertEqual(p.on, false)
        XCTAssertEqual(p.name, "Котел")
        let o = p.outages
        XCTAssertEqual(o.count, 2)
        XCTAssertNil(o[0].1, "останнє відключення ще триває")
        XCTAssertEqual(o[1].1!.timeIntervalSince(o[1].0), 13000, accuracy: 1)
        let none = try JSONDecoder().decode(Power.self, from: Data(#"{"configured":false}"#.utf8))
        XCTAssertFalse(none.configured)
        XCTAssertTrue(none.outages.isEmpty)
        XCTAssertFalse(NotifS().pw, "сповіщення розетки вимкнені, поки їх не ввімкнуть")
    }

    func testQueueSuggest() {
        let m = PMatch(days: 3, s: ["3.1": 0.1, "3.2": 0.9, "1.1": 0.6])
        XCTAssertTrue(PowerCalc.suggest(m, cur: "3.1")?.hasPrefix("Схоже, ваш дім у черзі 3.2") == true)
        XCTAssertNil(PowerCalc.suggest(m, cur: "3.2"))
        XCTAssertNil(PowerCalc.suggest(PMatch(days: 2, s: m.s), cur: "3.1"))
    }

    func testPowerLate() {
        let o = [[600, 720]]
        XCTAssertNil(PowerCalc.late(o, min: 730, sinceRel: 590))
        XCTAssertEqual(PowerCalc.late(o, min: 740, sinceRel: 590)?.late, 20)
        XCTAssertNil(PowerCalc.late(o, min: 800, sinceRel: 590))
        XCTAssertNil(PowerCalc.late(o, min: 740, sinceRel: 730))
        XCTAssertEqual(PowerCalc.late([[-120, 30]], min: 50, sinceRel: -100)?.end, 30)
    }

    func testHomeText() {
        let now = Date()
        let t = now.timeIntervalSince1970 * 1000
        XCTAssertEqual(homeText(on: false, since: t, now: now), "Вдома світла немає · з " + K.tm(now))
        XCTAssertTrue(homeText(on: true, since: t - 3 * 86400000, now: now).hasPrefix("Вдома світло є · з "))
        XCTAssertTrue(K.MN.contains { homeText(on: true, since: t - 3 * 86400000, now: now).contains($0) }, "інший день — з датою")
        XCTAssertTrue(homeText(on: true, since: t - 86400000, now: now).contains("з вчора "), "учора — словом")
    }

    func testPowerTip() {
        let d = PowerDay(key: "2026-12-18", label: "Сьогодні", off: [[485, 707]], unk: [[1200, 1440]], sched: [[600, 720]], offMin: 222, schedMin: 120)
        XCTAssertEqual(PowerScrub.tip(d, 600).0, "10:00 · світла не було 08:05–11:47")
        XCTAssertEqual(PowerScrub.tip(d, 600).1, "за графіком відключення 10:00–12:00")
        XCTAssertEqual(PowerScrub.tip(d, 300).0, "05:00 · світло було")
        XCTAssertEqual(PowerScrub.tip(d, 300).1, "за графіком світло")
        XCTAssertEqual(PowerScrub.tip(d, 1300).0, "21:40 · ще невідомо")
    }

    func testPowerNoteAndDays() {
        let o = [[60, 300], [840, 1140]]
        XCTAssertEqual(PowerCalc.note(o, min: 250, on: true), "На 50 хв раніше за графіком.")
        XCTAssertEqual(PowerCalc.note(o, min: 305, on: true), "За графіком.")
        XCTAssertEqual(PowerCalc.note(o, min: 400, on: true), "На 1 год 40 хв пізніше за графіком.")
        XCTAssertEqual(PowerCalc.note(o, min: 780, on: false), "На 1 год раніше за графіком.")
        XCTAssertEqual(PowerCalc.note(o, min: 500, on: false), "Не за графіком.")
        XCTAssertEqual(PowerCalc.note([], min: 500, on: true), "")
        XCTAssertEqual(PowerCalc.note(o, min: 400, on: true, offMin: 360), "Не за графіком.", "зникло вже після графіка — позапланове")
        // через північ: учора 22–24 і сьогодні 0–2 — одне відключення
        let today = K.key(Date()), yest = K.key(K.addDays(Date(), -1))
        let sch: [String: [[Int]]] = [yest: [[1320, 1440]], today: [[0, 120]]]
        XCTAssertEqual(PowerCalc.around(today) { sch[$0] }, [[-120, 120]])
        // дні: від першого запису журналу; сьогодні до «зараз»
        let noon = K.at(today, 720)
        let ms = { (d: Date) in d.timeIntervalSince1970 * 1000 }
        let p = Power(configured: true, on: false, since: ms(K.at(today, 600)), log: [[ms(K.at(yest, 480)), 0], [ms(K.at(yest, 600)), 1], [ms(K.at(today, 600)), 0]])
        let days = PowerCalc.days(p, now: noon) { sch[$0] }
        XCTAssertEqual(days.count, 2)
        XCTAssertEqual(days[0].label, "Сьогодні")
        XCTAssertEqual(days[0].off, [[600, 720]])
        XCTAssertEqual(days[0].offMin, 120)
        XCTAssertEqual(days[0].schedMin, 120, "графік рахується до «зараз»")
        XCTAssertEqual(days[1].off, [[480, 600]])
        XCTAssertEqual(days[1].unk, [[0, 480]], "до першого запису — невідомо")
        XCTAssertEqual(days[1].schedMin, 1440 - 1320, "учора за графіком лише з 08:00 до кінця дня: 22:00–24:00")
        XCTAssertEqual(days[0].events, [PowerEvent(s: 600, e: 720, ongoing: true, note: "не за графіком")])
        XCTAssertEqual(days[1].events.first?.ongoing, false)
        XCTAssertEqual(PowerCalc.match([60, 120], [[0, 180]]), "за графіком")
        XCTAssertEqual(PowerCalc.match([60, 240], [[0, 120]]), "частково за графіком")
        XCTAssertEqual(PowerCalc.match([300, 320], [[0, 120]]), "не за графіком")
        XCTAssertEqual(PowerCalc.match([300, 320], nil), "")
    }

    func testUpdateVersionCompare() {
        XCTAssertTrue(AppUpdate.newer("1.0.4.10", than: "1.0.4.9"))
        XCTAssertTrue(AppUpdate.newer("1.0.5", than: "1.0.4.2"))
        XCTAssertFalse(AppUpdate.newer("1.0.4.2", than: "1.0.4.2"))
        XCTAssertFalse(AppUpdate.newer("1.0.4", than: "1.0.4.0"))
        XCTAssertFalse(AppUpdate.newer("1.0.3.9", than: "1.0.4.0"))
    }

    /// Завтрашній графік, який обленерго підписало сьогоднішньою датою: примітка лише на завтра
    func testRedatedNote() throws {
        let t = K.key(Date()), tm = K.key(K.addDays(Date(), 1))
        let j = #"{"via":"pixel","today":{"date":"\#(t)","sourceStatus":"live","guessed":"redated","queues":{"3.1":{"outages":[]}}},"tomorrow":{"date":"\#(tm)","sourceStatus":"live","guessed":"redated","queues":{"3.1":{"outages":[]}}}}"#
        let s = Store()
        s.S.data = try JSONDecoder().decode(Doc.self, from: Data(j.utf8))
        XCTAssertEqual(s.sourceLabel("3.1", tm)?.contains("із сьогоднішньою датою"), true)
        XCTAssertEqual(s.sourceLabel("3.1", t)?.contains("із сьогоднішньою датою"), false)
    }

    func testScheduleDiff() {
        XCTAssertEqual(Sched.minus([[600, 840]], [[660, 720]]), [[600, 660], [720, 840]])
        XCTAssertEqual(Sched.diffText(was: [[1080, 1200]], off: [[840, 960]]), "Додали відключення 14:00–16:00, прибрали 18:00–20:00")
        XCTAssertEqual(Sched.diffText(was: [[600, 720]], off: [[600, 780]]), "Додали відключення 12:00–13:00")
        XCTAssertEqual(Sched.diffText(was: [[600, 720]], off: []), "Прибрали відключення 10:00–12:00")
        XCTAssertNil(Sched.diffText(was: [], off: [[600, 720]]), "немає попереднього графіка — нема з чим порівняти")
        XCTAssertNil(Sched.diffText(was: [[600, 720]], off: [[600, 660], [660, 720]]), "ті самі години, лише розбиті")
    }

    func testTomorrowText() {
        XCTAssertEqual(Sched.tomorrowText(today: [[600, 900]], tomorrow: [[1080, 1200]]), "Завтра без світла 2 год, на 3 год менше, ніж сьогодні")
        XCTAssertEqual(Sched.tomorrowText(today: [], tomorrow: [[0, 90]]), "Завтра без світла 1 год 30 хв, на 1 год 30 хв більше, ніж сьогодні")
        XCTAssertEqual(Sched.tomorrowText(today: [[0, 60]], tomorrow: [[60, 120]]), "Завтра без світла 1 год, як і сьогодні")
        XCTAssertEqual(Sched.tomorrowText(today: [[0, 60]], tomorrow: []), "Завтра відключень немає, а сьогодні без світла 1 год")
    }

    func testTomorrowDot() {
        let t = K.key(Date()), tm = K.key(K.addDays(Date(), 1))
        let s = store(doc([t: ["3.1": []], tm: ["3.1": [[600, 720]]]]))
        s.seenTomorrow = [:]
        XCTAssertTrue(s.tomorrowIsNew("3.1"))
        s.markTomorrowSeen("3.1")
        XCTAssertFalse(s.tomorrowIsNew("3.1"))
        s.S.data = doc([t: ["3.1": []], tm: ["3.1": [[600, 780]]]])
        XCTAssertTrue(s.tomorrowIsNew("3.1"), "графік змінився — знову нове")
        s.S.data = doc([t: ["3.1": []]])
        XCTAssertFalse(s.tomorrowIsNew("3.1"), "графіка на завтра немає — крапки немає")
    }

    func testPrevChange() {
        let map = Sched.dayMap(doc([d1: ["3.1": [[600, 840], [1380, 1440]]], d2: ["3.1": [[0, 120]]]]), "3.1")
        XCTAssertEqual(Sched.prevChange(map, K.at(d1, 700)), K.at(d1, 600))
        XCTAssertEqual(Sched.prevChange(map, K.at(d1, 903)), K.at(d1, 840))
        XCTAssertEqual(Sched.prevChange(map, K.at(d2, 60)), K.at(d1, 1380), "відключення через північ — одне")
        XCTAssertEqual(Sched.prevChange(map, K.at(d1, 60)), K.at(d1, 0), "до цього дня графіка немає")
    }

    func testPeriodsOverlap() {
        let p = Sched.periods(DayM(off: [[600, 900], [660, 720]], was: [], shifted: false))
        XCTAssertEqual(p, [[0, 600, 0], [600, 900, 1], [900, 1440, 0]], "накладання не псує суму годин")
    }

    func testLinksAreSafe() {
        XCTAssertEqual(AppLinks.cleanName(" Дім\nчерга\u{7} "), "Дім черга")
        XCTAssertEqual(AppUpdate.link("https://evil.example/x.ipa")?.host, "github.com")
        XCTAssertEqual(AppUpdate.link("https://github.com/Verozguf/Svitlo-iOS/releases/tag/v1")?.path, "/Verozguf/Svitlo-iOS/releases/tag/v1")
    }

    func testClockMovedBack() {
        let s = store(doc([d1: ["3.1": []]]))
        s.S.fetchedAt = Date().timeIntervalSince1970 * 1000 + 86_400_000
        XCTAssertGreaterThan(s.sinceLoad, 120_000, "годинник перевели назад — графік однаково оновлюється")
    }

    func testPowerKeyStorage() {
        let old = Secret.powerKey
        defer { Secret.powerKey = old }
        Secret.powerKey = "Світло-2026"
        XCTAssertEqual(Secret.powerKey, "Світло-2026")
        Secret.powerKey = ""
        XCTAssertEqual(Secret.powerKey, "")
        XCTAssertNil(UserDefaults.standard.string(forKey: "powerKey"))
    }

    func testOvernight() {
        func d(_ o: [[Int]]) -> DayM { DayM(off: o, was: [], shifted: false) }
        XCTAssertEqual(Sched.overnight(d([[1320, 1440]]), next: d([[0, 120]])), 120, "без світла через північ")
        XCTAssertEqual(Sched.overnight(d([[600, 720]]), next: d([[480, 600]])), 480, "світло є до 08:00")
        XCTAssertNil(Sched.overnight(d([[1320, 1440]]), next: d([[60, 120]])), "опівночі світло дадуть")
        XCTAssertNil(Sched.overnight(d([[600, 720]]), next: nil), "графіка на завтра немає")
        XCTAssertEqual(Sched.overnight(d([]), next: d([])), 1440)
    }

    func testNotifOpensProfileAndDay() {
        let s = store(doc([d1: ["3.1": []]]), profiles: [Profile(id: "a", name: "Дім", q: "3.1"), Profile(id: "b", name: "Батьки", q: "4.2")])
        AppLinks.openNotif(id: "tmr-4.2-x", profile: "b", day: K.key(K.addDays(Date(), 1)), s)
        XCTAssertEqual(s.S.active, "b"); XCTAssertEqual(s.selDay, 1); XCTAssertEqual(s.view, "today")
        AppLinks.openNotif(id: "lead-a", profile: "немає", day: nil, s)
        XCTAssertEqual(s.S.active, "b", "видалений графік не ламає перехід"); XCTAssertEqual(s.selDay, 0)
    }

    func testWidgetLinkOpensQueue() {
        let s = store(doc([d1: ["3.1": []]]), profiles: [Profile(id: "a", name: "Дім", q: "3.1"), Profile(id: "b", name: "Батьки", q: "4.2")])
        let st = QState(name: "Батьки", q: "4.2", v: 0, since: Date(), next: nil, today: nil, tomorrow: nil)
        guard let u = st.url else { return XCTFail("немає посилання") }
        AppLinks.handleURL(u, s)
        XCTAssertEqual(s.S.active, "b")
        XCTAssertEqual(s.S.profiles.count, 2, "віджет не додає графіків")
    }

    func testMoveUp() {
        let s = store(doc([d1: ["3.1": []]]), profiles: [Profile(id: "a", name: "Дім", q: "3.1"), Profile(id: "b", name: "Батьки", q: "4.2")])
        s.moveUp("a"); XCTAssertEqual(s.S.profiles.map(\.id), ["a", "b"])
        s.moveUp("b"); XCTAssertEqual(s.S.profiles.map(\.id), ["b", "a"])
        XCTAssertEqual(s.S.active, "a", "вибраний графік не змінився")
    }

    func testPlannedText() {
        let now = K.at(d1, 600)
        XCTAssertEqual(NotifHealth.text(.init(at: K.at(d1, 990), title: "Дім (3.1): відключення о 17:00", count: 5), now),
                       "Найближче: сьогодні о 16:30. Дім (3.1): відключення о 17:00. Усього заплановано: 5.")
    }

    func testLeftToday() {
        let m = DayM(off: [[0, 120], [600, 840], [1020, 1260]], was: [], shifted: false)
        XCTAssertEqual(Sched.leftOff(m, from: 700), 140 + 240)
        XCTAssertEqual(Sched.leftText(m, from: 1059), "Сьогодні ще без світла 3 год 21 хв")
        XCTAssertEqual(Sched.leftText(m, from: 1260), "Сьогодні відключень більше немає")
        XCTAssertNil(Sched.leftText(m, from: 0), "ще нічого не минуло: число вже є в підсумку")
        XCTAssertNil(Sched.leftText(DayM(off: [], was: [], shifted: false), from: 700))
    }

    /// Track (швидкий перелік змін) проти простого перебору похвилинно
    func testTrackMatchesBruteForce() {
        var rnd = Rnd(20261222)
        for _ in 0..<40 {
            var days: [String: [String: [[Int]]]] = [:]
            for d in [d1, d2] {
                var off: [[Int]] = []
                for _ in 0..<Int(rnd.next() * 5) {
                    let a = Int(rnd.next() * 48) * 30
                    off.append([a, min(1440, a + 30 + Int(rnd.next() * 8) * 30)])
                }
                days[d] = ["3.1": off]
            }
            let map = Sched.dayMap(doc(days), "3.1"), tr = Track(map)
            for _ in 0..<12 {
                let t = K.at(d1, Int(rnd.next() * 2879)), v = Sched.valAt(map, t)
                XCTAssertEqual(tr.v(t), v)
                var a = t
                while a > K.at(d1, 0), Sched.valAt(map, a.addingTimeInterval(-60)) == v { a.addTimeInterval(-60) }
                XCTAssertEqual(tr.prev(t), a)
                var b = t
                repeat { b.addTimeInterval(60) } while Sched.valAt(map, b) == v
                XCTAssertEqual(tr.next(t)?.t, b)
                XCTAssertEqual(tr.next(t)?.v, Sched.valAt(map, b))
            }
        }
    }

    func testStoreForgetsOldSchedule() {
        let s = store(doc([d1: ["3.1": [[600, 840]]]]))
        XCTAssertEqual(s.track("3.1").v(K.at(d1, 700)), 1)
        s.S.data = doc([d1: ["3.1": [[900, 960]]]])
        XCTAssertEqual(s.track("3.1").v(K.at(d1, 700)), 0, "новий графік — новий розрахунок")
    }

    /// дата підпису з бази AltStore: лише для своєї програми; немає бази чи таблиці — nil
    func testAltStoreDate() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("altTest-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        XCTAssertNil(Signing.altDate(in: dir, ids: ["ua.svitlo.app"]))
        let own = Date(timeIntervalSince1970: 1_800_000_000), other = own.addingTimeInterval(86400)
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(dir.appendingPathComponent("AltStore.sqlite").path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        sqlite3_exec(db, "PRAGMA journal_mode=WAL", nil, nil, nil)
        XCTAssertNil(Signing.altDate(in: dir, ids: ["ua.svitlo.app"]))
        sqlite3_exec(db, """
            CREATE TABLE ZINSTALLEDAPP (Z_PK INTEGER, ZBUNDLEIDENTIFIER VARCHAR, ZRESIGNEDBUNDLEIDENTIFIER VARCHAR, ZEXPIRATIONDATE TIMESTAMP);
            INSERT INTO ZINSTALLEDAPP VALUES (1, 'ua.svitlo.app', 'ua.svitlo.app.TEAM', \(own.timeIntervalSinceReferenceDate));
            INSERT INTO ZINSTALLEDAPP VALUES (2, 'com.other', 'com.other.TEAM', \(other.timeIntervalSinceReferenceDate));
            """, nil, nil, nil)
        // база відкрита, зміни ще в журналі — так само, коли працює AltStore
        XCTAssertEqual(Signing.altDate(in: dir, ids: ["ua.svitlo.app.TEAM", "ua.svitlo.app"]), own)
        XCTAssertNil(Signing.altDate(in: dir, ids: ["nema"]))

        let now = own.addingTimeInterval(-86400 * 6)
        XCTAssertEqual(Signing.latest(own, other, now: now), other)
        XCTAssertEqual(Signing.latest(own, own.addingTimeInterval(-9), now: now), own, "стара дата AltStore")
        XCTAssertEqual(Signing.latest(own, own.addingTimeInterval(86400 * 900), now: now), own, "неймовірна дата")
        XCTAssertNil(Signing.latest(nil, other, now: now))
        XCTAssertEqual(Signing.left(own, now), "6 дн 0 год")
        XCTAssertNil(Signing.left(own, own))
        XCTAssertTrue(Signing.viaAltStore(["ALTBundleIdentifier": "ua.svitlo.app"]))
        XCTAssertTrue(Signing.viaAltStore(["UTExportedTypeDeclarations": [["UTTypeDescription": "AltStore Installed App"]]]))
        XCTAssertFalse(Signing.viaAltStore(["CFBundleName": "Svitlo"]), "через Sideloadly напису про AltStore немає")
    }

    /// енергозбереження спиняє анімації, доки не вимкнули в «Налаштуваннях»; гарячий телефон — завжди
    func testCalm() {
        XCTAssertFalse(calmNow(lowPower: false, hot: false, keepMoving: false))
        XCTAssertTrue(calmNow(lowPower: true, hot: false, keepMoving: false))
        XCTAssertFalse(calmNow(lowPower: true, hot: false, keepMoving: true))
        XCTAssertTrue(calmNow(lowPower: false, hot: true, keepMoving: true))
    }

    func testBeat() {
        let t = Date(timeIntervalSince1970: 1_800_000_059.7)
        XCTAssertEqual(Array(Beat(60).entries(from: t, mode: .normal).prefix(2)).map(\.timeIntervalSince1970), [1_800_000_000, 1_800_000_060])
        XCTAssertEqual(Array(Beat(1, on: false).entries(from: t, mode: .normal)).count, 1, "за екраном відлік стоїть")
        XCTAssertEqual(WaitDots.wave(0), 0, accuracy: 0.001)
        XCTAssertEqual(WaitDots.wave(0.45), 1, accuracy: 0.001)
        XCTAssertEqual(WaitDots.wave(1.2), 0, accuracy: 0.001)
        XCTAssertEqual(WaitDots.wave(-0.2), 0, accuracy: 0.001)   // друга крапка на самому початку
        XCTAssertEqual(CountdownLive.text(Date(timeIntervalSince1970: 3725), Date(timeIntervalSince1970: 0)), "1:02:05")
    }

    func testWidgetTimeline() {
        let d = doc([K.key(Date()): ["3.1": [[0, 1440]]], d1: ["3.1": [[0, 120]]]])
        let L = SvitloTL(d)
        XCTAssertLessThanOrEqual(L.count, 60, "зайвих записів не робимо")
        XCTAssertTrue(L.contains { $0.date == K.at(d1, 120) && $0.items[0].v == 0 }, "мить зміни є в розкладі")
        XCTAssertEqual(L.map(\.date), L.map(\.date).sorted())
    }
    private func SvitloTL(_ d: Doc) -> [Entry] { timeline(d, [("3.1", "Дім")], stale: false).entries }

    /// збереження йде у фоновій черзі: останній стан має бути записаний, і саме останній
    func testSaveKeepsLastState() {
        Store.flushSave()
        let ud = UserDefaults.standard, old = ud.data(forKey: "svitlo.v1"), oldFile = try? Data(contentsOf: Store.backupURL)
        defer {
            if let old { ud.set(old, forKey: "svitlo.v1") } else { ud.removeObject(forKey: "svitlo.v1") }
            if let oldFile { try? oldFile.write(to: Store.backupURL) }
        }
        let s = store(doc([d1: ["3.1": [[600, 840]]]]))
        for i in 1...20 { s.S.profiles[0].name = "Дім \(i)"; s.save() }
        Store.flushSave()
        XCTAssertEqual(Store.readSaved()?.profiles.first?.name, "Дім 20")
        XCTAssertEqual(Store.readSaved()?.data?.today?.date, d1)
    }

    func testTapOpensRightSchedule() {
        let two = [Profile(id: "a", name: "Дім", q: "3.1"), Profile(id: "b", name: "Батьки", q: "4.2")]
        let s = store(doc([d1: ["3.1": [], "4.2": []]]), profiles: two)
        s.ob = nil
        AppLinks.openNotif(id: "lead-b-x", profile: "b", day: d1, s)
        XCTAssertEqual(s.S.active, "b"); XCTAssertEqual(s.selDay, 1); XCTAssertEqual(s.view, "today")
        AppLinks.openQueue("3.1", "Дім", s)
        XCTAssertEqual(s.S.active, "a"); XCTAssertEqual(s.selDay, 0)
        AppLinks.openQueue("6.2", "", s)
        XCTAssertEqual(s.S.active, "a", "черги немає в «Моїх графіках» — нічого не перемикаємо")
        Store.flushSave()
    }

    /// перелік змін відповідає похвилинному стану й для сповіщень «дали / вимкнули»
    func testFlipsAcrossMidnight() {
        let s = store(doc([d1: ["3.1": [[1320, 1440]]], d2: ["3.1": [[0, 120]]]]), lead: 0)
        let F = Notifier.shared.buildLead(s).filter { $0.identifier.hasPrefix("flip-") }
        XCTAssertEqual(F.filter { $0.content.title.hasSuffix("світло вимкнули") }.count, 1, "опівночі нічого не вимикають удруге")
        XCTAssertTrue(F.contains { $0.content.title.hasSuffix("світло вимкнули") && $0.content.body.contains("02:00 (4 год)") })
    }

    /// на сьогодні графіка немає, на завтра є: опівночі не «світло дали», перша зміна — саме відключення
    func testUnknownThenKnownDay() {
        let tr = Track(Sched.dayMap(doc([d1: ["3.1": [[600, 840]]]]), "3.1")), now = Date()
        XCTAssertEqual(tr.v(now), -1)
        XCTAssertEqual(tr.next(now)?.t, K.at(d1, 600))
        XCTAssertEqual(tr.changes(from: now, limit: 8).map(\.v), [1, 0, -1])
        XCTAssertNil(Track(Sched.dayMap(doc([d1: ["3.1": []]]), "3.1")).next(now))
    }

    // MARK: сервер мовчить

    private func srv(_ via: String?, ok: Date, _ days: [(Int, String, [[Int]])], source: String, now: Date) throws -> Doc {
        let iso = ISO8601DateFormatter().string(from: ok)
        let parts = days.map { n, name, off -> String in
            let outs = off.map { "{\"from\":\"\(fm($0[0]))\",\"to\":\"\(fm($0[1]))\"}" }.joined(separator: ",")
            return "\"\(name)\":{\"date\":\"\(K.key(K.addDays(now, n)))\",\"sourceStatus\":\"live\",\"source\":\"\(source)\",\"queues\":{\"3.1\":{\"outages\":[\(outs)]}}}"
        }
        let head = via.map { "\"via\":\"\($0)\",\"okAt\":\"\(iso)\"," } ?? ""
        return try JSONDecoder().decode(Doc.self, from: Data("{\(head)\"updatedAt\":\"\(iso)\",\(parts.joined(separator: ","))}".utf8))
    }

    /// 23.12.2026: Pixel-Svitla мав неправильні години. Поки сервер мовчить, перевірений графік лишається.
    func testServerDaysSurviveOutage() throws {
        let now = Date(), td = K.key(now), tm = K.key(K.addDays(now, 1))
        let saved = try srv("hoe", ok: now.addingTimeInterval(-1800), [(0, "today", [[1080, 1200]])], source: "hoe.com.ua", now: now)
        let pix = try srv(nil, ok: now.addingTimeInterval(-60), [(0, "today", [[480, 600]]), (1, "tomorrow", [[600, 720]])], source: "https://hoe.com.ua/page", now: now)
        let m = Sched.dayMap(Sched.keepServerDays(saved, direct: pix, now: now), "3.1")
        XCTAssertEqual(m[td]?.off, [[1080, 1200]], "сьогодні — як дав сервер")
        XCTAssertEqual(m[tm]?.off, [[600, 720]], "завтра, якого не було, — із запасного")
        // друга спроба, сервер досі мовчить: сьогодні те саме, а завтра оновлюється із запасного
        let first = Sched.keepServerDays(saved, direct: pix, now: now)
        let pix2 = try srv(nil, ok: now, [(0, "today", [[480, 600]]), (1, "tomorrow", [[660, 780]])], source: "https://hoe.com.ua/page", now: now)
        let m2 = Sched.dayMap(Sched.keepServerDays(first, direct: pix2, now: now), "3.1")
        XCTAssertEqual(m2[td]?.off, [[1080, 1200]])
        XCTAssertEqual(m2[tm]?.off, [[660, 780]])
        // понад 3 год тиші, а в запасному джерелі новіша зміна — беремо його
        let old = try srv("hoe", ok: now.addingTimeInterval(-4 * 3600), [(0, "today", [[1080, 1200]])], source: "hoe.com.ua", now: now)
        XCTAssertEqual(Sched.dayMap(Sched.keepServerDays(old, direct: pix, now: now), "3.1")[td]?.off, [[480, 600]])
        // запасне не змінювалося відтоді — лишається перевірене
        let same = try srv(nil, ok: now.addingTimeInterval(-6 * 3600), [(0, "today", [[480, 600]])], source: "x", now: now)
        XCTAssertEqual(Sched.dayMap(Sched.keepServerDays(old, direct: same, now: now), "3.1")[td]?.off, [[1080, 1200]])
        // на телефоні ще нічого немає — запасне джерело
        XCTAssertEqual(Sched.dayMap(Sched.keepServerDays(nil, direct: pix, now: now), "3.1")[td]?.off, [[480, 600]])
    }

    func testSourceLabel() throws {
        let now = Date(), s = Store()
        s.S.data = try srv("hoe", ok: now, [(0, "today", []), (1, "tomorrow", [])], source: "hoe.com.ua", now: now)
        XCTAssertEqual(s.sourceLabel("3.1", K.key(now))?.contains("сайт Хмельницькобленерго"), true)
        s.S.data = try srv("pixel", ok: now, [(0, "today", [])], source: "x", now: now)
        XCTAssertEqual(s.sourceLabel("3.1", K.key(now))?.contains("запасне джерело"), true)
    }

    /// увечері дивилися «Завтра», а програму відкрили вже наступного дня
    func testNewDayReturnsToToday() {
        let s = store(doc([d1: ["3.1": [[600, 840]]]]))
        s.dayKey = K.key(Date()); s.selDay = 1
        XCTAssertFalse(s.dayRolled(), "той самий день — вкладка лишається")
        XCTAssertEqual(s.selDay, 1)
        s.dayKey = K.key(K.addDays(Date(), -1))
        XCTAssertTrue(s.dayRolled())
        XCTAssertEqual(s.selDay, 0)
        XCTAssertFalse(s.dayRolled())
        // сповіщення про завтра, торкнуте нового дня, відкриває саме «Завтра»
        s.dayKey = K.key(K.addDays(Date(), -1))
        AppLinks.openNotif(id: "tmr-3.1-" + d1, profile: "a", day: d1, s)
        XCTAssertEqual(s.selDay, 1)
        XCTAssertFalse(s.dayRolled())
        XCTAssertEqual(s.selDay, 1)
    }

    func testShareImageTomorrow() {
        let s = store(doc([d1: ["3.1": [[600, 840]]]]))
        XCTAssertNotNil(ShareImage.make(s))
        XCTAssertNotEqual(ShareImage.make(s, tomorrow: true)?.pngData(), ShareImage.make(s)?.pngData())
    }

    // MARK: аудит

    func testBadTimesAreSafe() {
        XCTAssertEqual(toMin("24:00"), 1440)
        XCTAssertEqual(toMin("07:05"), 425)
        XCTAssertEqual(toMin("999999999999999999:00"), 1440)
        XCTAssertEqual(toMin("26:30"), 1440)
        XCTAssertEqual(toMin("щось"), 0)
        XCTAssertEqual(cleanOff([[600, 840], [600], [], [-60, 90], [1380, 1600], [900, 800]]), [[600, 840], [0, 90], [1380, 1440]])
    }

    /// один зіпсований запис у пам'яті не стирає решту графіків
    func testBrokenProfileKeepsOthers() throws {
        let j = #"{"profiles":[{"id":"a","name":"Дім","q":"3.1"},{"id":5},{"id":"b","name":"Батьки","q":"4.2","on":false}],"hist":{"2026-12-20":{"3.1":[[600,840],[5]]}}}"#
        let s = try JSONDecoder().decode(Saved.self, from: Data(j.utf8))
        XCTAssertEqual(s.profiles.map(\.id), ["a", "b"])
        XCTAssertEqual(s.profiles.map(\.on), [true, false])
        XCTAssertEqual(s.hist["2026-12-20"]?["3.1"], [[600, 840]])
        let again = try JSONDecoder().decode(Saved.self, from: JSONEncoder().encode(s))
        XCTAssertEqual(again.profiles, s.profiles)
    }

    func testNextTextWhenTomorrowIsKnown() {
        let now = Date(), day0 = K.day0(now)
        XCTAssertEqual(Sched.nextText(Change(t: K.addDays(day0, 1), v: -1), now: now), "Графік на завтра ще не опубліковано")
        XCTAssertEqual(Sched.nextText(Change(t: K.addDays(day0, 2), v: -1), now: now), "До кінця завтра без відключень")
    }

    func testShortcutShowsToday() {
        let s = store(doc([d1: ["3.1": [[600, 840]]]]))
        s.dayKey = K.key(Date()); s.selDay = 1
        AppLinks.handleShortcut("p:a", s)
        XCTAssertEqual(s.selDay, 0)
        XCTAssertEqual(s.view, "today")
    }

    /// графік з'явився вночі, а повідомлення прийде вранці: «завтра» тоді вже «сьогодні»
    func testNightNoteSaysToday() {
        let quiet = Quiet(on: true, from: 1380, to: 420)
        let was = doc([d1: ["3.1": [[600, 840]]]])
        let now = doc([d1: ["3.1": [[600, 840]]], d2: ["3.1": [[960, 1200]]]])
        let s = store(now, quiet: quiet)
        let night = Notifier.shared.dayNotes(before: was, after: now, store: s, now: K.at(d1, 1410))
        XCTAssertEqual(night.map(\.title), ["Дім (3.1): графік на сьогодні"])
        XCTAssertEqual(night.first?.body, "Сьогодні без світла 16:00–20:00.")
        XCTAssertEqual(night.first?.fire, K.at(d2, 420))
        let day = Notifier.shared.dayNotes(before: was, after: now, store: s, now: K.at(d1, 1200))
        XCTAssertEqual(day.first?.title, "Дім (3.1): графік на завтра")
        XCTAssertNil(day.first?.fire)
        // зміна за день, що до ранку мине, нікому не потрібна
        let late = doc([d1: ["3.1": [[600, 900]]]])
        XCTAssertTrue(Notifier.shared.dayNotes(before: was, after: late, store: s, now: K.at(d1, 1410)).isEmpty)
    }

    /// графіка на сьогодні зранку не було, а вдень він з'явився — про це теж треба сказати
    func testScheduleAppearsDuringTheDay() throws {
        let was = doc([d1: [:]]), now = doc([d1: ["3.1": [[960, 1200]]]])
        let s = store(now)
        XCTAssertEqual(Notifier.shared.dayNotes(before: was, after: now, store: s, now: K.at(d1, 720)).map(\.title), ["Дім (3.1): графік на сьогодні"])
        // збережене — ще вчорашнє: графік на сьогодні міг бути відомий давно, тож мовчимо
        XCTAssertTrue(Notifier.shared.dayNotes(before: doc([d1: [:]]), after: doc([d2: ["3.1": [[960, 1200]]]]), store: s, now: K.at(d2, 720)).isEmpty)

        func empty(_ x: String) throws -> Doc {
            try JSONDecoder().decode(Doc.self, from: Data(("{\"okAt\":\"" + ISO8601DateFormatter().string(from: K.at(d1, 600)) + "\",\"today\":{\"date\":\"" + d1 + "\",\"sourceStatus\":\"not_published\",\"queues\":{}" + x + "}").utf8))
        }
        XCTAssertEqual(try empty("},\"via\":\"hoe\"").notAnnounced(K.at(d1, 630)), K.at(d1, 600))
        XCTAssertNil(try empty("},\"via\":\"hoe\"").notAnnounced(K.at(d1, 700)), "сайт перевірено давно")
        XCTAssertNil(try empty("},\"via\":\"stale\"").notAnnounced(K.at(d1, 630)))
        XCTAssertNil(try empty(",\"unread\":true},\"via\":\"hoe\"").notAnnounced(K.at(d1, 630)), "допис є, але не прочитано")
    }

    /// графік на сьогодні опублікували ввечері, а програма побачила його лише вранці: теж треба сказати
    func testScheduleMissedOvernight() {
        let was = doc([d1: [:], d2: [:]]), now = doc([d2: ["3.1": [[960, 1200]]]])
        let s = store(now)
        XCTAssertEqual(Notifier.shared.dayNotes(before: was, after: now, store: s, now: K.at(d2, 480)).map(\.title), ["Дім (3.1): графік на сьогодні"])
        XCTAssertTrue(Notifier.shared.dayNotes(before: was, after: now, store: s, now: K.at(d2, 1260)).isEmpty, "відключення вже минули")
    }

    /// ті самі години іншими шматками — не «графік змінено»
    func testSameHoursAreNotAChange() {
        let a = doc([d1: ["3.1": [[600, 840]]]]), b = doc([d1: ["3.1": [[600, 720], [720, 840]]]])
        XCTAssertTrue(Notifier.shared.dayNotes(before: a, after: b, store: store(b), now: K.at(d1, 480)).isEmpty)
    }

    /// датчик замовк: час після останнього сигналу — «невідомо», а не «світло було»
    func testSilentSensorIsUnknown() {
        let ms = { (d: Date) in d.timeIntervalSince1970 * 1000 }
        let p = Power(configured: true, on: nil, since: ms(K.at(d1, 300)), seen: ms(K.at(d1, 600)), log: [[ms(K.at(d1, 0)), 0], [ms(K.at(d1, 300)), 1]])
        let days = PowerCalc.days(p, now: K.at(d2, 720)) { _ in nil }
        XCTAssertEqual(days.count, 2)
        XCTAssertEqual(days[0].unk, [[0, 1440]])
        XCTAssertTrue(days[0].blind)
        XCTAssertEqual(days[1].off, [[0, 300]])
        XCTAssertEqual(days[1].unk, [[600, 1440]])
        XCTAssertFalse(days[1].blind)
    }

    /// після запуску вкладка «Вдома» показує збережене, але не видає його за теперішній стан
    func testSavedPower() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("pw-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        XCTAssertNil(PowerBox.read(dir))
        let ms = { (d: Date) in d.timeIntervalSince1970 * 1000 }
        let p = Power(configured: true, on: false, since: ms(K.at(d1, 300)), seen: ms(K.at(d1, 590)), log: [[ms(K.at(d1, 0)), 1], [ms(K.at(d1, 300)), 0]])
        PowerBox.write(p, at: ms(K.at(d1, 600)), dir)
        let s = try XCTUnwrap(PowerBox.read(dir))
        XCTAssertNil(s.on, "чи є світло зараз, ще невідомо")
        XCTAssertEqual(s.till, ms(K.at(d1, 600)))
        XCTAssertEqual(s.log, p.log)
        let days = PowerCalc.days(s, now: K.at(d1, 720)) { _ in nil }
        XCTAssertEqual(days[0].off, [[300, 600]])
        XCTAssertEqual(days[0].unk, [[600, 1440]], "після останньої перевірки — невідомо")
        // датчик мовчав уже тоді: відоме лише до його останнього сигналу
        var q = p; q.on = nil
        XCTAssertEqual(q.saved(at: ms(K.at(d1, 700))).till, p.seen)
        PowerBox.clear(dir)
        XCTAssertNil(PowerBox.read(dir), "вийшли з датчика — нічого не лишилося")
    }

    /// день без графіка: віджет і Live Activity пояснюють, чому порожньо
    func testEmptyDayText() {
        XCTAssertEqual(Sched.emptyText(nil), "Графік на сьогодні ще не опубліковано")
        XCTAssertEqual(Sched.emptyText(K.at(d1, 635)), "Станом на 10:35 відключень не оголошено")
        let now = Date()
        var s = QState(name: "Дім", q: "3.1", v: -1, since: now, next: nil, today: nil, tomorrow: nil)
        XCTAssertEqual(s.nextText(short: true), "ще не опубліковано")
        s.said = now
        XCTAssertEqual(s.nextText(short: true), "не оголошено")
        s.none = true
        XCTAssertEqual(s.nextText(short: true), "", "без зв'язку нічого не стверджуємо")
        XCTAssertEqual(QState(name: "", q: "3.1", v: 0, since: now, next: nil, today: [], tomorrow: nil).nextText(), "")
    }

    /// за ніч графік змінився кілька разів — уранці одне повідомлення з чинними годинами
    func testNightNotesSettle() {
        let x = Notifier.DayNote(q: "3.1", day: d1, profile: "a", label: "Дім (3.1)", word: "Сьогодні", list: "без світла 17:00–21:00", was: "16:00–20:00", fire: nil)
        let new = Notifier.settle(x, waiting: ["tmr-3.1-" + d1: ""], chg: false)
        XCTAssertEqual(new?.id, "tmr-3.1-" + d1)
        XCTAssertEqual(new?.body, "Сьогодні без світла 17:00–21:00.")
        let again = Notifier.settle(x, waiting: ["chg-3.1-" + d1: "14:00–18:00"], chg: true)
        XCTAssertEqual(again?.body, "Сьогодні без світла 17:00–21:00. Було: 14:00–18:00.")
        XCTAssertEqual(Notifier.settle(x, waiting: [:], chg: true), x)
        XCTAssertNil(Notifier.settle(x, waiting: [:], chg: false))
        // увечері 14–18, за ніч змінили й повернули назад — уранці мовчимо
        var back = x
        back.hours = "14:00–18:00"
        XCTAssertNil(Notifier.settle(back, waiting: ["chg-3.1-" + d1: "14:00–18:00"], chg: true))
    }

    /// Apple Watch: лише найважливіше, без застарілого «0:00» і без повтору того, що й так видно
    func testWatchText() {
        let now = Date(), end = now.addingTimeInterval(3600)
        func st(_ v: Int, _ until: Date?, home: String? = nil, on: Bool? = nil) -> SvitloAttributes.ContentState {
            SvitloAttributes.ContentState(v: v, since: now, until: until, nextV: v == 1 ? 0 : 1, nextText: "далі", home: home, homeOn: on)
        }
        let a = WatchText(st(1, end), stale: false)
        XCTAssertEqual([a.title, a.note], ["Світла немає", "далі"])
        XCTAssertEqual(a.until, end)
        // телефон не встиг оновити відлік: стан уже змінився за графіком
        let b = WatchText(st(1, end), stale: true)
        XCTAssertEqual([b.title, b.note], ["Світло є", "За графіком з " + K.tm(end)])
        XCTAssertNil(b.until)
        // датчик удома: пишемо лише тоді, коли він каже інше, ніж графік
        XCTAssertEqual(WatchText(st(0, end, home: "Вдома світло є · з 10:36", on: true), stale: false).note, "далі")
        XCTAssertEqual(WatchText(st(1, end, home: "Вдома світло є · з 10:36", on: true), stale: false).note, "Вдома світло є · з 10:36")
        // день без графіка
        let d = WatchText(st(-1, nil, home: "Вдома світло є · з 10:36", on: true), stale: false)
        XCTAssertEqual([d.title, d.main, d.note], ["Графіка немає", "Вдома світло є", "з 10:36"])
        XCTAssertEqual(WatchText(st(-1, nil), stale: false).note, "далі")
        // екран блокування й острів після зміни теж не лишаються зі старим станом і «0:00»
        let s = st(1, end, home: "Вдома світла немає · з 10:36", on: false)
        XCTAssertEqual(s.shown(stale: false), s)
        let x = s.shown(stale: true)
        XCTAssertEqual(x.v, 0)
        XCTAssertNil(x.until)
        XCTAssertEqual(x.nextText, "За графіком з " + K.tm(end))
        XCTAssertEqual(x.home, s.home, "датчик удома лишається")
        XCTAssertEqual(st(-1, nil).shown(stale: true).nextText, "далі")
    }

    /// від перерваного читання AltStore не лишається копії бази, решта файлів ціла
    func testSweepAltCopies() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("sweep-" + UUID().uuidString)
        defer { try? fm.removeItem(at: dir) }
        for n in ["alt-1", "keep"] { try fm.createDirectory(at: dir.appendingPathComponent(n), withIntermediateDirectories: true) }
        Signing.sweep(dir)
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: dir.path), ["keep"])
    }

    /// відлік, запущений попередньою версією, читається й після оновлення програми
    func testOldLiveStateDecodes() throws {
        let old = #"{"v":1,"since":0,"until":3600,"nextV":0,"nextText":"Увімкнуть о 16:00"}"#
        let s = try JSONDecoder().decode(SvitloAttributes.ContentState.self, from: Data(old.utf8))
        XCTAssertNil(s.homeOn)
        XCTAssertEqual(s.nextText, "Увімкнуть о 16:00")
    }

    // MARK: віджети з програми, бот

    func testAppBox() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("box-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        XCTAssertNil(AppBox.read(dir), "папка порожня — віджет налаштовують руками")
        XCTAssertNil(AppBox.read(nil))
        XCTAssertFalse(AppBox.write(WidgetCfg(), nil))
        let one = WidgetCfg.One(q: "3.1", name: "Дім")
        let bad = WidgetCfg.One(q: "9.9", name: "?")
        XCTAssertTrue(AppBox.write(WidgetCfg(list: [one, bad, one, one, one, one], code: "код", winterOff: true), dir))
        let c = try XCTUnwrap(AppBox.read(dir))
        XCTAssertEqual(c.list, [one, one, one, one], "лише справжні черги, до чотирьох")
        XCTAssertEqual(c.code, "код")
        XCTAssertTrue(c.winterOff)
        XCTAssertTrue(AppBox.write(WidgetCfg(list: [one]), dir))
        XCTAssertEqual(AppBox.read(dir)?.code, "", "вийшли з датчика — коду немає і тут")
    }

    /// Віджет бере графік програми, лише коли він новіший за його власний
    func testAppBoxDoc() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("box-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let json = #"{"today":{"date":"2026-12-26","queues":{"3.1":{"outages":[{"from":"15:30","to":"19:00"}]}}}}"#
        let doc = try JSONDecoder().decode(Doc.self, from: Data(json.utf8))
        XCTAssertNil(AppBox.readDoc(after: 0, now: 1000, dir))
        XCTAssertFalse(AppBox.writeDoc(doc, at: 1000, nil))
        XCTAssertTrue(AppBox.writeDoc(doc, at: 1000, dir))
        let b = try XCTUnwrap(AppBox.readDoc(after: 900, now: 1010, dir))
        XCTAssertEqual(b.at, 1000)
        XCTAssertEqual(b.doc.today?.queues?["3.1"]?.outages?.first?.from, "15:30")
        XCTAssertNil(AppBox.readDoc(after: 1000, now: 1010, dir), "у віджета такий самий або новіший")
        XCTAssertNil(AppBox.readDoc(after: 0, now: 800, dir), "годинник переводили: графік «з майбутнього» не беремо")
    }

    /// AltStore дописує до назви групи код команди
    func testGroupName() {
        let p: [String: Any] = ["Entitlements": ["com.apple.security.application-groups": ["group.com.rileytestut.AltStore.ABC", "group.ua.svitlo.app.ABC"]]]
        XCTAssertEqual(Provision.group(AppBox.group, in: p), "group.ua.svitlo.app.ABC")
        XCTAssertEqual(Provision.group(Signing.altGroup, in: p), "group.com.rileytestut.AltStore.ABC")
        XCTAssertNil(Provision.group(AppBox.group, in: [:]))
    }

    func testWidgetSnowFollowsApp() {
        let d = doc([d1: ["3.1": [[600, 840]]]])
        XCTAssertTrue(timeline(d, [("3.1", "Дім")], stale: false, snow: false).entries.allSatisfy { !$0.snow })
        XCTAssertTrue(timeline(d, [("3.1", "Дім")], stale: false).entries.allSatisfy { $0.snow })
    }

    func testBotLink() {
        let a = Profile(id: "a", name: "Дім", q: "3.1"), b = Profile(id: "b", name: "Батьки", q: "4.2")
        let same = Profile(id: "c", name: "Дача", q: "3.1"), off = Profile(id: "d", name: "", q: "6.1", on: false)
        XCTAssertEqual(BotCard.link([a, b, same, off], active: "b").absoluteString, "https://t.me/svitlo_khmbot?start=q42-31")
        XCTAssertEqual(BotCard.link([a, off], active: "d").absoluteString, "https://t.me/svitlo_khmbot?start=q61-31")
        XCTAssertEqual(BotCard.link([], active: nil).absoluteString, "https://t.me/svitlo_khmbot")
    }

    /// Про зміни пише бот: програма мовчить, а попередження перед відключенням лишаються
    func testBotReplacesChangeNotes() throws {
        let was = doc([d1: ["3.1": [[600, 840]]]]), now = doc([d1: ["3.1": [[600, 900]]]])
        let s = store(now)
        XCTAssertEqual(Notifier.shared.dayNotes(before: was, after: now, store: s, now: K.at(d1, 480)).count, 1)
        s.S.notif.bot = true
        XCTAssertTrue(Notifier.shared.dayNotes(before: was, after: now, store: s, now: K.at(d1, 480)).isEmpty)
        let old = try JSONDecoder().decode(NotifS.self, from: Data(#"{"on":true}"#.utf8))
        XCTAssertFalse(old.bot, "після оновлення нічого не вимикається саме")
    }

    /// Водять пальцем по смузі: крок і краї
    func testScrubMinute() {
        XCTAssertEqual(scrubMinute(0, step: 30), 0)
        XCTAssertEqual(scrubMinute(0.5, step: 30), 720)
        XCTAssertEqual(scrubMinute(0.51, step: 30), 720)
        XCTAssertEqual(scrubMinute(1, step: 30), 1410)
        XCTAssertEqual(scrubMinute(1, step: 5), 1435)
        XCTAssertEqual(scrubMinute(0.501, step: 5), 720)
        // на «Графіку» — пів години, на якій стоїть риска
        XCTAssertEqual(scrubHalf(0), 0)
        XCTAssertEqual(scrubHalf(0.5), 720)
        XCTAssertEqual(scrubHalf(0.519), 720)
        XCTAssertEqual(scrubHalf(0.521), 750)
        XCTAssertEqual(scrubHalf(1), 1410)
        for h in 0..<48 { XCTAssertEqual(scrubHalf(CGFloat(h * 30) / 1440), h * 30) }
    }
}
