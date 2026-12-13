import SwiftUI

@main
struct SvitloApp: App {
    @StateObject private var store = Store()

    init() { AppFont.register() }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(store)
                .tint(Theme.b)
        }
    }
}

@MainActor
final class Store: ObservableObject {
    @Published var data: NowResponse?
    @Published var error: String?
    @Published var loading = false
    @Published var lastLoad: Date?

    @Published var queue: String {
        didSet { UserDefaults.standard.set(queue, forKey: "queue") }
    }
    @Published var base: String {
        didSet { UserDefaults.standard.set(base, forKey: "base") }
    }
    @Published var key: String {
        didSet { Keychain.save(key) }
    }

    init() {
        queue = UserDefaults.standard.string(forKey: "queue") ?? "3.1"
        base = UserDefaults.standard.string(forKey: "base") ?? SvitloAPI.defaultBase
        key = Keychain.read()
    }

    var needsSetup: Bool { key.isEmpty }

    func load() async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        do {
            let r = try await SvitloAPI(base: base, key: key).now(queue: queue)
            data = r
            error = nil
            lastLoad = Date()
        } catch is CancellationError {
        } catch let e as URLError where e.code == .cancelled {
            _ = e
        } catch {
            self.error = error.localizedDescription
        }
    }
}
