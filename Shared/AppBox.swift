import Foundation

/// Профіль підпису (embedded.mobileprovision), який кладе AltStore чи Sideloadly: у програмі свій, у віджетах свій
enum Provision {
    static let plist: [String: Any]? = {
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url),
              let s = String(data: data, encoding: .isoLatin1),
              let a = s.range(of: "<?xml"), let b = s.range(of: "</plist>"),
              let xml = String(s[a.lowerBound..<b.upperBound]).data(using: .isoLatin1)
        else { return nil }
        return try? PropertyListSerialization.propertyList(from: xml, format: nil) as? [String: Any]
    }()

    /// AltStore додає до назви групи код команди, тож справжню назву беремо з профілю
    static func group(_ name: String, in plist: [String: Any]? = Provision.plist) -> String? {
        let ent = plist?["Entitlements"] as? [String: Any]
        let all = ent?["com.apple.security.application-groups"] as? [String] ?? []
        return all.first { $0 == name || $0.hasPrefix(name + ".") }
    }

    static func folder(_ name: String) -> URL? {
        group(name).flatMap { FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: $0) }
    }
}

/// Що віджети беруть із програми
struct WidgetCfg: Codable, Equatable {
    struct One: Codable, Equatable { var q: String; var name: String }
    var list: [One] = []
    var code = ""            // код датчика вдома
    var winterOff = false
}

/// Спільна папка програми й віджетів (App Group, 26.12.2026). Її може й не бути: тоді folder == nil,
/// і віджети налаштовують руками, як до 1.0.4.7.
enum AppBox {
    static let group = "group.ua.svitlo.app"
    static let folder: URL? = Provision.folder(group)   // у симуляторі профілю немає, тож і папки теж

    private static func file(_ dir: URL) -> URL { dir.appendingPathComponent("widgets.json") }

    static func read(_ dir: URL? = folder) -> WidgetCfg? {
        guard let dir, let d = try? Data(contentsOf: file(dir)), var c = try? JSONDecoder().decode(WidgetCfg.self, from: d) else { return nil }
        c.list = Array(c.list.filter { QS.contains($0.q) }.prefix(4))
        return c
    }

    /// Файл зашифрований до першого розблокування телефона і не потрапляє в резервні копії: у ньому є код датчика
    @discardableResult
    static func write(_ c: WidgetCfg, _ dir: URL? = folder) -> Bool {
        guard let dir, let d = try? JSONEncoder().encode(c) else { return false }
        return put(d, file(dir))
    }

    // MARK: графік для віджетів

    private struct DocFile: Codable { var at: Double; var doc: Doc }
    private static func docFile(_ dir: URL) -> URL { dir.appendingPathComponent("doc.json") }

    /// Графік, який щойно взяла програма: віджети показують його одразу, навіть без інтернету. at — секунди 1970
    @discardableResult
    static func writeDoc(_ doc: Doc, at: Double, _ dir: URL? = folder) -> Bool {
        guard let dir, let d = try? JSONEncoder().encode(DocFile(at: at, doc: doc)) else { return false }
        return put(d, docFile(dir))
    }
    /// Графік програми, якщо він новіший за after (і не «з майбутнього», коли переводили годинник)
    static func readDoc(after: Double, now: Double = Date().timeIntervalSince1970, _ dir: URL? = folder) -> (doc: Doc, at: Double)? {
        guard let dir, let d = try? Data(contentsOf: docFile(dir)), let f = try? JSONDecoder().decode(DocFile.self, from: d),
              f.at > after, f.at <= now + 60 else { return nil }
        return (f.doc, f.at)
    }

    /// Запис зашифрованого файла, який не потрапляє в резервні копії
    static func put(_ d: Data, _ to: URL) -> Bool {
        var u = to
        do { try d.write(to: u, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]) } catch { return false }
        var v = URLResourceValues()
        v.isExcludedFromBackup = true
        try? u.setResourceValues(v)
        return true
    }
}
