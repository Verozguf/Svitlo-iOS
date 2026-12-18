import Foundation
#if canImport(ActivityKit)
import ActivityKit

/// Live Activity: Динамічний острів і екран блокування
struct SvitloAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var v: Int              // 0 — світло є, 1 — немає, -1 — графіка немає
        var since: Date         // з якого моменту поточний стан
        var until: Date?        // коли зміниться
        var nextV: Int          // яким буде стан після зміни
        var nextText: String    // «Відключення о 16:00»
        var winter: Bool? = nil // зимове оформлення (грудень–лютий, якщо не вимкнено в налаштуваннях)
        var home: String? = nil // справжній стан удома з датчика (лише з кодом): «Вдома світла немає з 18:20»
    }
    var name: String
    var q: String
}
#endif
