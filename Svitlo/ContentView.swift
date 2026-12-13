import SwiftUI

struct ContentView: View {
    @EnvironmentObject var store: Store
    @Environment(\.scenePhase) private var scenePhase
    @State private var showSettings = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    if store.needsSetup {
                        SetupCard { showSettings = true }
                    } else {
                        if let err = store.error {
                            ErrorBanner(text: err)
                        }
                        if let d = store.data {
                            StatusCard(data: d)
                            if d.checked?.mayBeInaccurate == true {
                                Note(text: "Джерела графіка розходяться, години можуть бути неточними.", system: "exclamationmark.triangle.fill", tint: .orange)
                            } else if d.checked?.correctedFromOblenergo == true {
                                Note(text: "Графік звірено з сайтом обленерго" + (d.checked?.byAI == true ? " (ШІ)." : "."), system: "checkmark.seal.fill", tint: .blue)
                            }
                            DayCard(title: "Сьогодні", outages: d.today)
                            DayCard(title: "Завтра", outages: d.tomorrow)
                            Footer(data: d, lastLoad: store.lastLoad)
                        } else if store.error == nil {
                            ProgressView().padding(.top, 60)
                        }
                    }
                }
                .padding()
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Черга \(store.queue)")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button { showSettings = true } label: { Image(systemName: "gearshape") }
                        .accessibilityLabel("Налаштування")
                }
            }
            .refreshable { await store.load() }
        }
        .sheet(isPresented: $showSettings, onDismiss: { Task { await store.load() } }) {
            SettingsView().environmentObject(store)
        }
        // Оновлення: щодві хвилини або одразу після наступної зміни, що раніше.
        .task(id: store.queue + store.key) {
            guard !store.needsSetup else { return }
            while !Task.isCancelled {
                await store.load()
                var wait: TimeInterval = 120
                if let at = store.data?.next?.date, at.timeIntervalSinceNow > 0, store.error == nil {
                    wait = min(wait, at.timeIntervalSinceNow + 5)
                }
                try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            }
        }
        .onChange(of: scenePhase) { phase in
            if phase == .active, !store.needsSetup { Task { await store.load() } }
        }
    }
}

// MARK: - Стан зараз

struct StatusCard: View {
    let data: NowResponse

    private var tint: Color {
        switch data.light {
        case .some(true): return Color(red: 0.16, green: 0.72, blue: 0.40)
        case .some(false): return Color(red: 0.86, green: 0.24, blue: 0.24)
        case .none: return .gray
        }
    }
    private var title: String {
        switch data.light {
        case .some(true): return "Світло є"
        case .some(false): return "Світла немає"
        case .none: return "Графіка ще немає"
        }
    }
    private var icon: String {
        switch data.light {
        case .some(true): return "bolt.fill"
        case .some(false): return "bolt.slash.fill"
        case .none: return "questionmark"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Image(systemName: icon).font(.system(size: 34, weight: .bold))
                Text(title).font(.system(size: 30, weight: .heavy, design: .rounded))
            }
            if let n = data.next, let l = n.light {
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(l ? "Увімкнуть" : "Вимкнуть") \(n.tomorrow ? "завтра " : "")о \(n.time)")
                        .font(.title3.weight(.semibold))
                    if let at = n.date {
                        TimelineView(.periodic(from: .now, by: 30)) { ctx in
                            Text(Countdown.text(to: at, from: ctx.date))
                                .font(.subheadline)
                                .opacity(0.85)
                        }
                    }
                }
            } else if data.light != nil {
                Text("Змін за графіком не очікується").font(.title3.weight(.semibold))
            } else {
                Text(data.text).font(.subheadline)
            }
        }
        .foregroundColor(.white)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(20)
        .background(tint, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

enum Countdown {
    static func text(to target: Date, from now: Date) -> String {
        let m = max(0, Int((target.timeIntervalSince(now) / 60).rounded(.up)))
        if m == 0 { return "ось-ось" }
        return "через " + duration(minutes: m)
    }

    static func duration(minutes m: Int) -> String {
        let h = m / 60, mm = m % 60
        if h == 0 { return "\(mm) хв" }
        if mm == 0 { return "\(h) год" }
        return "\(h) год \(mm) хв"
    }
}

// MARK: - Графік на день

struct DayCard: View {
    let title: String
    let outages: [Outage]?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(title).font(.headline)
                Spacer()
                if let o = outages, !o.isEmpty {
                    Text("без світла " + Countdown.duration(minutes: o.reduce(0) { $0 + $1.minutes }))
                        .font(.subheadline).foregroundColor(.secondary)
                }
            }
            if let o = outages {
                if o.isEmpty {
                    Label("Відключень немає", systemImage: "sun.max.fill")
                        .foregroundColor(.green)
                } else {
                    DayBar(outages: o)
                    ForEach(o) { x in
                        HStack {
                            Image(systemName: "bolt.slash").foregroundColor(.red)
                            Text("\(x.from) – \(x.to)").font(.body.monospacedDigit().weight(.medium))
                            Spacer()
                            Text(Countdown.duration(minutes: x.minutes)).foregroundColor(.secondary)
                        }
                    }
                }
            } else {
                Text("Графік ще не опубліковано").foregroundColor(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

// Смужка доби 00–24: червоне — без світла.
struct DayBar: View {
    let outages: [Outage]

    private func minutes(_ s: String) -> CGFloat {
        let p = s.split(separator: ":").compactMap { Int($0) }
        guard p.count == 2 else { return 0 }
        return CGFloat(p[0] * 60 + p[1])
    }

    var body: some View {
        VStack(spacing: 4) {
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.green.opacity(0.35))
                    ForEach(outages) { o in
                        let a = minutes(o.from) / 1440 * g.size.width
                        let b = minutes(o.to) / 1440 * g.size.width
                        Rectangle().fill(Color.red.opacity(0.85))
                            .frame(width: max(2, b - a))
                            .offset(x: a)
                    }
                }
                .clipShape(Capsule())
            }
            .frame(height: 12)
            HStack {
                ForEach(["00", "06", "12", "18", "24"], id: \.self) { t in
                    Text(t).font(.caption2).foregroundColor(.secondary)
                    if t != "24" { Spacer() }
                }
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Дрібниці

struct Note: View {
    let text: String
    let system: String
    let tint: Color
    var body: some View {
        Label(text, systemImage: system)
            .font(.subheadline)
            .foregroundColor(tint)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

struct ErrorBanner: View {
    let text: String
    var body: some View { Note(text: text, system: "wifi.exclamationmark", tint: .red) }
}

struct SetupCard: View {
    let open: () -> Void
    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "key.fill").font(.system(size: 40)).foregroundColor(.accentColor)
            Text("Потрібен API-ключ").font(.title2.weight(.bold))
            Text("Вставте ключ (секрет API_KEY з Cloudflare) і виберіть свою чергу.")
                .multilineTextAlignment(.center).foregroundColor(.secondary)
            Button("Відкрити налаштування", action: open).buttonStyle(.borderedProminent)
        }
        .padding(24)
        .frame(maxWidth: .infinity)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .padding(.top, 40)
    }
}

struct Footer: View {
    let data: NowResponse
    let lastLoad: Date?

    var body: some View {
        VStack(spacing: 2) {
            if let u = data.updated, let d = APIDates.parse(u) {
                Text("Графік оновлено: " + d.formatted(date: .abbreviated, time: .shortened))
            }
            if let s = data.source { Text("Джерело: " + s) }
            if let l = lastLoad { Text("Перевірено: " + l.formatted(date: .omitted, time: .shortened)) }
        }
        .font(.caption)
        .foregroundColor(.secondary)
        .frame(maxWidth: .infinity)
        .padding(.top, 4)
    }
}
