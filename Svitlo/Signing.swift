import Foundation
import SQLite3

/// Термін дії підпису програми. Sideloadly/AltStore кладуть у програму embedded.mobileprovision
/// з датою ExpirationDate (для безкоштовного Apple ID — 7 днів від встановлення).
/// Refresh в AltStore 2.2+ ставить на iPhone лише новий профіль, а цей файл лишається старим. Нову дату AltStore
/// записує у свою базу в спільній папці (App Group), яку програма, підписана тим самим Apple ID, може прочитати
/// (дозволив користувач 26.12.2026). У тій базі є й дані Apple ID, тому беремо звідти лише дату свого підпису.
enum Signing {
    static let altGroup = "group.com.rileytestut.AltStore"

    private static let profile: [String: Any]? = {
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url),
              let s = String(data: data, encoding: .isoLatin1),
              let a = s.range(of: "<?xml"), let b = s.range(of: "</plist>"),
              let xml = String(s[a.lowerBound..<b.upperBound]).data(using: .isoLatin1)
        else { return nil }
        return try? PropertyListSerialization.propertyList(from: xml, format: nil) as? [String: Any]
    }()
    private static let embedded = profile?["ExpirationDate"] as? Date
    /// дата з AltStore; живе лише в пам'яті
    @MainActor private static var alt: Date?

    @MainActor static var expires: Date? { latest(embedded, alt) }

    /// AltStore лише продовжує підпис: дата, старіша за файл, — від попереднього встановлення
    static func latest(_ embedded: Date?, _ alt: Date?, now: Date = Date()) -> Date? {
        guard let embedded else { return nil }
        guard let alt, alt > embedded, alt < now.addingTimeInterval(400 * 86400) else { return embedded }
        return alt
    }

    /// програму ставив AltStore, а його дату прочитати не вдалося (дивитися після refresh)
    @MainActor static var altFailed: Bool { alt == nil && viaAltStore(Bundle.main.infoDictionary ?? [:]) }

    /// AltStore лишає в Info.plist свої ключі (ALTBundleIdentifier) і тип «AltStore Installed App»; Sideloadly — ні
    static func viaAltStore(_ info: [String: Any]) -> Bool {
        if info.keys.contains(where: { $0.hasPrefix("ALT") }) { return true }
        let types = info["UTExportedTypeDeclarations"] as? [[String: Any]] ?? []
        return types.contains { ($0["UTTypeDescription"] as? String)?.contains("AltStore") == true }
    }

    /// перечитати дату з AltStore; не вийшло — лишається те, що було
    @MainActor static func refresh() async {
        guard embedded != nil, let dir = altFolder else { return }
        let ids = [Bundle.main.bundleIdentifier ?? "", "ua.svitlo.app"]
        if let d = await Task.detached(priority: .utility, operation: { Signing.altDate(in: dir, ids: ids) }).value { alt = d }
    }

    /// AltStore додає до назви групи код команди, тож справжню назву беремо з профілю
    private static var altFolder: URL? {
        let ent = profile?["Entitlements"] as? [String: Any]
        let groups = ent?["com.apple.security.application-groups"] as? [String] ?? []
        guard let g = groups.first(where: { $0.hasPrefix(altGroup) }) else { return nil }
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: g)?.appendingPathComponent("Database")
    }

    /// Читаємо копію: чужу базу не відкриваємо й не блокуємо. Копію одразу стираємо.
    static func altDate(in dir: URL, ids: [String]) -> Date? {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("alt-" + UUID().uuidString)
        defer { try? fm.removeItem(at: tmp) }
        do {
            try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
            try fm.copyItem(at: dir.appendingPathComponent("AltStore.sqlite"), to: tmp.appendingPathComponent("a.sqlite"))
        } catch { return nil }
        // останні зміни можуть бути ще в журналі (WAL)
        try? fm.copyItem(at: dir.appendingPathComponent("AltStore.sqlite-wal"), to: tmp.appendingPathComponent("a.sqlite-wal"))

        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open_v2(tmp.appendingPathComponent("a.sqlite").path, &db, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK else { return nil }
        var q: OpaquePointer?
        defer { sqlite3_finalize(q) }
        let marks = ids.map { _ in "?" }.joined(separator: ",")
        let sql = "SELECT MAX(ZEXPIRATIONDATE) FROM ZINSTALLEDAPP WHERE ZRESIGNEDBUNDLEIDENTIFIER IN (\(marks)) OR ZBUNDLEIDENTIFIER IN (\(marks))"
        guard sqlite3_prepare_v2(db, sql, -1, &q, nil) == SQLITE_OK else { return nil }
        let copy = unsafeBitCast(-1, to: sqlite3_destructor_type.self)   // SQLITE_TRANSIENT
        for (i, id) in (ids + ids).enumerated() { sqlite3_bind_text(q, Int32(i + 1), id, -1, copy) }
        guard sqlite3_step(q) == SQLITE_ROW, sqlite3_column_type(q, 0) != SQLITE_NULL else { return nil }
        return Date(timeIntervalSinceReferenceDate: sqlite3_column_double(q, 0))   // так дати зберігає Core Data
    }

    /// «5 дн 3 год», «7 год 20 хв»
    static func left(_ e: Date, _ now: Date = Date()) -> String? {
        let m = Int(e.timeIntervalSince(now) / 60)
        if m <= 0 { return nil }
        let d = m / 1440, h = (m % 1440) / 60, mm = m % 60
        return d > 0 ? "\(d) дн \(h) год" : h > 0 ? "\(h) год \(mm) хв" : "\(mm) хв"
    }
}
