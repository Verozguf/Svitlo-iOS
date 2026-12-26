import Foundation

/// Термін дії підпису програми. Sideloadly/AltStore кладуть у програму embedded.mobileprovision
/// з датою ExpirationDate (для безкоштовного Apple ID — 7 днів від встановлення).
/// Refresh в AltStore 2.2+ ставить на iPhone лише новий профіль, а цей файл лишається старим: нової дати програма не бачить.
enum Signing {
    static let expires: Date? = {
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url),
              let s = String(data: data, encoding: .isoLatin1),
              let a = s.range(of: "<?xml"), let b = s.range(of: "</plist>"),
              let xml = String(s[a.lowerBound..<b.upperBound]).data(using: .isoLatin1),
              let pl = try? PropertyListSerialization.propertyList(from: xml, format: nil) as? [String: Any]
        else { return nil }
        return pl["ExpirationDate"] as? Date
    }()

    /// «5 дн 3 год», «7 год 20 хв»
    static func left(_ now: Date = Date()) -> String? {
        guard let e = expires else { return nil }
        let m = Int(e.timeIntervalSince(now) / 60)
        if m <= 0 { return nil }
        let d = m / 1440, h = (m % 1440) / 60, mm = m % 60
        return d > 0 ? "\(d) дн \(h) год" : h > 0 ? "\(h) год \(mm) хв" : "\(mm) хв"
    }
}
