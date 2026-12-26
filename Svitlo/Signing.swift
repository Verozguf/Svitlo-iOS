import Foundation
import SQLite3

/// Термін дії підпису програми. Sideloadly/AltStore кладуть у програму embedded.mobileprovision
/// з датою ExpirationDate (для безкоштовного Apple ID — 7 днів від встановлення).
/// Refresh в AltStore 2.2+ ставить на iPhone лише новий профіль, а цей файл лишається старим. Нову дату AltStore
/// записує у свою базу в спільній папці (App Group), яку програма, підписана тим самим Apple ID, може прочитати
/// (дозволив користувач 26.12.2026). У тій базі є й дані Apple ID, тому беремо звідти лише дату свого підпису.
enum Signing {
    static let altGroup = "group.com.rileytestut.AltStore"

    private static let embedded = Provision.plist?["ExpirationDate"] as? Date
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

    @MainActor private static var readAt: Date?
    @MainActor private static var swept = false

    /// Перечитати дату з AltStore; не вийшло — лишається те, що було. Нагадування перебудовуються часто,
    /// а підпис змінюється раз на кілька днів, тож базу копіюємо не частіше ніж раз на 5 хв (force — картка в «Налаштуваннях»).
    @MainActor static func refresh(force: Bool = false) async {
        guard embedded != nil, let dir = altFolder else { return }
        if !force, let r = readAt, abs(r.timeIntervalSinceNow) < 300 { return }
        if !swept { swept = true; sweep() }
        readAt = Date()
        let ids = [Bundle.main.bundleIdentifier ?? "", "ua.svitlo.app"]
        if let d = await Task.detached(priority: .utility, operation: { Signing.altDate(in: dir, ids: ids) }).value { alt = d }
    }

    /// Програму могли закрити посеред читання: копії чужої бази не мають лишатися
    static func sweep(_ dir: URL = FileManager.default.temporaryDirectory) {
        let fm = FileManager.default
        for n in (try? fm.contentsOfDirectory(atPath: dir.path)) ?? [] where n.hasPrefix("alt-") {
            try? fm.removeItem(at: dir.appendingPathComponent(n))
        }
    }

    private static var altFolder: URL? { Provision.folder(altGroup)?.appendingPathComponent("Database") }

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
