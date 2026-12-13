import SwiftUI

struct ContentView: View {
    @EnvironmentObject var m: AppModel
    @State private var showSettings = false
    @State private var dayOffset = 0
    @State private var liveOn = false
    @State private var liveError: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if m.profiles.isEmpty {
                        EmptyCard { showSettings = true }
                    } else {
                        ProfileChips()
                        if let p = m.active {
                            HeroCard(profile: p, schedule: m.schedules[p.queue])
                            if let s = m.schedules[p.queue] {
                                if s.corrected { CorrectedNote() }
                                DaySection(schedule: s, offset: $dayOffset)
                                liveButton(p, s)
                            }
                        }
                    }
                    if let e = m.error {
                        Label(e, systemImage: "exclamationmark.triangle.fill")
                            .font(.subheadline)
                            .padding(14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.orange.opacity(0.18)))
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .refreshable { await m.refresh() }
            .navigationTitle("Світло")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showSettings = true } label: { Image(systemName: "gearshape.fill") }
                        .accessibilityLabel("Налаштування")
                }
                ToolbarItem(placement: .topBarLeading) {
                    if m.loading { ProgressView() }
                }
            }
            .sheet(isPresented: $showSettings, onDismiss: { Task { await m.refresh() } }) {
                SettingsView().environmentObject(m)
            }
        }
        .tint(.svBlue)
        .task {
            liveOn = LiveActivityController.running
            if !AppModel.demo && (m.apiKey.isEmpty || m.profiles.isEmpty) { showSettings = true }
            if ProcessInfo.processInfo.arguments.contains("-settings") { showSettings = true }
            await m.refresh()
        }
    }

    @ViewBuilder
    private func liveButton(_ p: Profile, _ s: QueueSchedule) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                Task {
                    liveError = nil
                    if liveOn { await LiveActivityController.stop() }
                    else {
                        do { try await LiveActivityController.start(profile: p, schedule: s) }
                        catch { liveError = error.localizedDescription }
                    }
                    liveOn = LiveActivityController.running
                }
            } label: {
                Label(liveOn ? "Прибрати відлік з екрана блокування" : "Відлік на екрані блокування",
                      systemImage: liveOn ? "xmark.circle.fill" : "timer")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.roundedRectangle(radius: 16))
            if let liveError { Text(liveError).font(.footnote).foregroundStyle(.red) }
        }
    }
}

// ---------- перемикач графіків ----------
struct ProfileChips: View {
    @EnvironmentObject var m: AppModel
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(m.profiles) { p in
                    let on = p.id == m.active?.id
                    Button {
                        withAnimation(.snappy) { m.activeID = p.id }
                    } label: {
                        HStack(spacing: 6) {
                            Text(p.name).fontWeight(.bold)
                            Text(p.queue).font(.caption.weight(.semibold)).opacity(0.7)
                        }
                        .padding(.horizontal, 14).padding(.vertical, 9)
                        .background(Capsule().fill(on ? Color.svInk : Color.gray.opacity(0.15)))
                        .foregroundStyle(on ? Color.svYellow : Color.primary)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

// ---------- головна картка ----------
struct HeroCard: View {
    let profile: Profile
    let schedule: QueueSchedule?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let now = ctx.date
            let v = schedule?.value(at: now)
            let n = schedule?.nextChange(after: now)
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("\(profile.name) · черга \(profile.queue)")
                        .font(.subheadline.weight(.semibold)).opacity(0.75)
                    Spacer()
                    Image(systemName: v == 0 ? "lightbulb.max.fill" : v == 1 ? "lightbulb.slash.fill" : "lightbulb")
                        .font(.title2)
                        .symbolEffect(.pulse, isActive: v == 0)
                }
                Text(title(v))
                    .font(.system(size: 36, weight: .heavy, design: .rounded))
                    .contentTransition(.opacity)
                if let n {
                    Text(countdown(n.at.timeIntervalSince(now)))
                        .font(.system(size: 56, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .contentTransition(.numericText(countsDown: true))
                        .lineLimit(1).minimumScaleFactor(0.6)
                    Text(nextLine(n, now)).font(.headline)
                }
                if let s = schedule {
                    Text(updatedLine(s, now)).font(.footnote).opacity(0.65).padding(.top, 2)
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .fill(v == 0 ? Color.svYellow : v == 1 ? Color.svNavy : Color.gray.opacity(0.25))
            )
            .foregroundStyle(v == 1 ? Color.white : Color.svInk)
            .animation(.spring(duration: 0.5), value: v)
        }
    }

    private func title(_ v: Int?) -> String {
        if schedule == nil { return "Завантаження…" }
        return v == 0 ? "Світло є" : v == 1 ? "Світла немає" : "Немає графіка"
    }

    private func countdown(_ s: TimeInterval) -> String {
        let t = max(0, Int(s))
        return String(format: "%d:%02d:%02d", t / 3600, t / 60 % 60, t % 60)
    }

    private func nextLine(_ n: (at: Date, value: Int?), _ now: Date) -> String {
        let day = Kyiv.isSameDay(n.at, now) ? "" : " завтра"
        switch n.value {
        case 1: return "Вимкнуть\(day) о \(Kyiv.hm(n.at))"
        case 0: return "Увімкнуть\(day) о \(Kyiv.hm(n.at))"
        default: return "Графік далі ще не опубліковано"
        }
    }

    private func updatedLine(_ s: QueueSchedule, _ now: Date) -> String {
        let mins = Int(now.timeIntervalSince(s.fetchedAt) / 60)
        return mins < 1 ? "Оновлено щойно" : mins < 60 ? "Оновлено \(mins) хв тому" : "Оновлено о \(Kyiv.hm(s.fetchedAt))"
    }
}

// ---------- день: смуга і список ----------
struct DaySection: View {
    let schedule: QueueSchedule
    @Binding var offset: Int

    var body: some View {
        let L = schedule.intervals(offset: offset)
        let start = schedule.dayStart(offset: offset)
        VStack(alignment: .leading, spacing: 12) {
            Picker("День", selection: $offset.animation(.snappy)) {
                Text("Сьогодні").tag(0)
                Text("Завтра").tag(1)
            }
            .pickerStyle(.segmented)

            Text({ let t = Kyiv.dayTitle(start); return t.prefix(1).uppercased() + t.dropFirst() }()).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)

            TimelineView(.periodic(from: .now, by: 60)) { ctx in
                DayBar(intervals: L, now: offset == 0 ? ctx.date : nil, dayStart: start)
                    .frame(height: 30)
            }
            HStack {
                ForEach([0, 6, 12, 18, 24], id: \.self) { h in
                    Text(String(format: "%02d", h)).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                    if h < 24 { Spacer() }
                }
            }

            if let L {
                if L.isEmpty {
                    Label("Відключень немає", systemImage: "checkmark.seal.fill").foregroundStyle(.green).font(.headline)
                } else {
                    VStack(spacing: 0) {
                        ForEach(L, id: \.self) { x in
                            HStack {
                                Circle().fill(Color.svBlue).frame(width: 10, height: 10)
                                Text("\(Kyiv.hm(minutes: x.a)) – \(Kyiv.hm(minutes: x.b))").font(.body.monospacedDigit().weight(.semibold))
                                Spacer()
                                Text(durationText(x.minutes)).foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 10)
                            if x != L.last { Divider() }
                        }
                    }
                    let off = L.reduce(0) { $0 + $1.minutes }
                    HStack(spacing: 16) {
                        Label("\(durationText(off)) без світла", systemImage: "lightbulb.slash")
                        Label("\(durationText(1440 - off)) зі світлом", systemImage: "lightbulb.max")
                    }
                    .font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                }
            } else {
                Label(offset == 0 ? "Графік на сьогодні ще не опубліковано" : "Графік на завтра ще не опубліковано. Обленерго зазвичай публікує його ввечері.",
                      systemImage: "moon.stars.fill")
                    .foregroundStyle(.secondary)
            }
        }
        .padding(18)
        .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(Color.gray.opacity(0.1)))
    }
}

struct CorrectedNote: View {
    var body: some View {
        Label("Графік уточнено за сайтом обленерго", systemImage: "checkmark.shield.fill")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.green)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.green.opacity(0.12)))
    }
}

struct EmptyCard: View {
    let action: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Оберіть свою чергу").font(.system(size: 28, weight: .heavy, design: .rounded))
            Text("Номер черги є в рахунку за світло або на сайті hoe.com.ua за вашою адресою.").foregroundStyle(.secondary)
            Button("Відкрити налаштування", action: action).buttonStyle(.borderedProminent)
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 28, style: .continuous).fill(Color.svYellow.opacity(0.35)))
    }
}
