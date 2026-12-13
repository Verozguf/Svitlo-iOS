import Foundation
import SwiftUI
import Security
import UserNotifications
import ActivityKit
import WidgetKit

struct Profile: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var queue: String
}

@MainActor
final class AppModel: ObservableObject {
    @Published var profiles: [Profile] {
        didSet {
            save(profiles, "profiles")
            if !profiles.contains(where: { $0.id == activeID }) { activeID = profiles.first?.id }
        }
    }
    @Published var activeID: UUID? { didSet { UserDefaults.standard.set(activeID?.uuidString, forKey: "active") } }
    @Published var schedules: [String: QueueSchedule] = [:]
    @Published var loading = false
    @Published var error: String?
    @Published var base: String { didSet { UserDefaults.standard.set(base, forKey: "base") } }
    @Published var apiKey: String { didSet { Keychain.save(apiKey.trimmingCharacters(in: .whitespacesAndNewlines)) } }
    @Published var notifyOn: Bool {
        didSet {
            UserDefaults.standard.set(notifyOn, forKey: "notifyOn")
            let turnedOn = notifyOn && !oldValue
            Task {
                if turnedOn {
                    let ok = await Notifier.request()
                    if !ok { notifyOn = false }
                }
                await reschedule()
            }
        }
    }
    @Published var lead: Int {
        didSet { UserDefaults.standard.set(lead, forKey: "lead"); Task { await reschedule() } }
    }

    var active: Profile? { profiles.first { $0.id == activeID } ?? profiles.first }

    init() {
        let d = UserDefaults.standard
        profiles = d.data(forKey: "profiles").flatMap { try? JSONDecoder().decode([Profile].self, from: $0) } ?? []
        activeID = d.string(forKey: "active").flatMap { UUID(uuidString: $0) }
        base = d.string(forKey: "base") ?? API.defaultBase
        apiKey = Keychain.load() ?? ""
        notifyOn = d.bool(forKey: "notifyOn")
        lead = (d.object(forKey: "lead") as? Int) ?? 30
        if let data = d.data(forKey: "cache"), let c = try? JSONDecoder().decode([String: QueueSchedule].self, from: data) {
            schedules = c
        }
        if AppModel.demo { loadDemo() }
    }

    // знімки екрана в симуляторі (запуск з аргументом -demo): готовий графік без мережі
    static let demo = ProcessInfo.processInfo.arguments.contains("-demo")
    private func loadDemo() {
        let a = Profile(name: "Дім", queue: "3.1"), b = Profile(name: "Батьки", queue: "4.2")
        profiles = [a, b]
        activeID = a.id
        let day = Kyiv.dayString(Date())
        schedules = [
            "3.1": QueueSchedule(queue: "3.1", day: day, today: [Interval(a: 0, b: 180), Interval(a: 360, b: 600), Interval(a: 840, b: 1080)],
                                 tomorrow: [Interval(a: 480, b: 720)], updated: Date(), fetchedAt: Date(), corrected: true),
            "4.2": QueueSchedule(queue: "4.2", day: day, today: [Interval(a: 600, b: 780), Interval(a: 1020, b: 1200)],
                                 tomorrow: nil, updated: Date(), fetchedAt: Date()),
        ]
    }

    private func save<T: Encodable>(_ v: T, _ key: String) {
        if let data = try? JSONEncoder().encode(v) { UserDefaults.standard.set(data, forKey: key) }
    }

    func refresh() async {
        if loading || AppModel.demo { return }
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { error = "Вкажіть ключ API в налаштуваннях"; return }
        guard !profiles.isEmpty else { error = nil; return }
        loading = true
        defer { loading = false }
        var errs: [String] = []
        for q in Set(profiles.map(\.queue)) {
            do { schedules[q] = try await API.fetch(queue: q, base: base, key: key) }
            catch { errs.append(error.localizedDescription) }
        }
        error = errs.first
        save(schedules, "cache")
        await reschedule()
        await LiveActivityController.update(schedules: schedules)
        WidgetCenter.shared.reloadAllTimelines()
    }

    func reschedule() async {
        await Notifier.reschedule(profiles: profiles, schedules: schedules, on: notifyOn, lead: lead)
    }
}

// ---------- ключ API у Keychain ----------
enum Keychain {
    private static let base: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "ua.svitlo",
        kSecAttrAccount as String: "api-key",
    ]

    static func save(_ v: String) {
        SecItemDelete(base as CFDictionary)
        guard !v.isEmpty else { return }
        var a = base
        a[kSecValueData as String] = Data(v.utf8)
        a[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(a as CFDictionary, nil)
    }

    static func load() -> String? {
        var q = base
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var r: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &r) == errSecSuccess, let d = r as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }
}

// ---------- сповіщення ----------
// Плануються на телефоні з останнього графіка, тож приходять навіть без інтернету.
enum Notifier {
    static func request() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])) ?? false
    }

    static func reschedule(profiles: [Profile], schedules: [String: QueueSchedule], on: Bool, lead: Int) async {
        let c = UNUserNotificationCenter.current()
        let old = await c.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix("svitlo.") }
        c.removePendingNotificationRequests(withIdentifiers: old)
        guard on else { return }
        let now = Date()
        var count = 0
        for p in profiles {
            guard let s = schedules[p.queue] else { continue }
            var t = now
            while count < 60, let n = s.nextChange(after: t) {
                t = n.at
                guard let v = n.value else { break }
                let content = UNMutableNotificationContent()
                content.sound = .default
                let when: Date
                if v == 1 {
                    when = n.at.addingTimeInterval(-Double(lead) * 60)
                    content.title = "\(p.name): через \(lead >= 60 ? "1 год" : "\(lead) хв") вимкнуть світло"
                    content.body = "Відключення о \(Kyiv.hm(n.at)) за графіком черги \(p.queue)."
                } else {
                    when = n.at
                    content.title = "\(p.name): мають дати світло"
                    content.body = "За графіком черги \(p.queue) світло з \(Kyiv.hm(n.at))."
                }
                let dt = when.timeIntervalSince(now)
                guard dt > 5 else { continue }
                let id = "svitlo.\(p.id.uuidString).\(Int(n.at.timeIntervalSince1970))"
                let req = UNNotificationRequest(identifier: id, content: content,
                                                trigger: UNTimeIntervalNotificationTrigger(timeInterval: dt, repeats: false))
                try? await c.add(req)
                count += 1
            }
        }
    }
}

// ---------- живий відлік ----------
@MainActor
enum LiveActivityController {
    static var running: Bool { !Activity<SvitloAttributes>.activities.isEmpty }

    static func state(for s: QueueSchedule, now: Date = Date()) -> SvitloAttributes.ContentState? {
        guard let v = s.value(at: now), let n = s.nextChange(after: now) else { return nil }
        let light = v == 0
        let day = Kyiv.isSameDay(n.at, now) ? "" : " завтра"
        let text = (n.value == 1 ? "Вимкнуть" : n.value == 0 ? "Увімкнуть" : "Графік до") + day + " о " + Kyiv.hm(n.at)
        return .init(light: light, since: s.since(now), changeAt: n.at, nextText: text)
    }

    static func start(profile: Profile, schedule: QueueSchedule) async throws {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            throw APIError(message: "Живі активності вимкнено: Параметри → Світло → Живі активності.")
        }
        guard let st = state(for: schedule) else { throw APIError(message: "Немає графіка для відліку.") }
        await stop()
        _ = try Activity.request(attributes: SvitloAttributes(name: profile.name, queue: profile.queue),
                                 content: .init(state: st, staleDate: st.changeAt), pushType: nil)
    }

    static func update(schedules: [String: QueueSchedule]) async {
        for a in Activity<SvitloAttributes>.activities {
            guard let s = schedules[a.attributes.queue], let st = state(for: s) else { continue }
            await a.update(.init(state: st, staleDate: st.changeAt))
        }
    }

    static func stop() async {
        for a in Activity<SvitloAttributes>.activities { await a.end(nil, dismissalPolicy: .immediate) }
    }
}
