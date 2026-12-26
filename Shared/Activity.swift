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
        var homeOn: Bool? = nil // те саме для порівняння з графіком (Apple Watch)
    }
    var name: String
    var q: String
}

extension SvitloAttributes.ContentState {
    /// Що показати на екрані блокування й у Динамічному острові. Час зміни минув, а телефон ще не оновив відлік:
    /// показуємо стан за графіком, а не попередній із «0:00».
    func shown(stale: Bool) -> Self {
        guard stale, let u = until else { return self }
        var x = self
        x.v = nextV
        x.since = u
        x.until = nil
        x.nextText = nextV == -1 ? "Оновиться, коли відкриєте програму" : "За графіком з " + K.tm(u)
        return x
    }
}

/// Що написати на Apple Watch: місця там на три короткі рядки, тож лише найважливіше.
/// stale — час зміни минув, а телефон ще не оновив відлік: годинник уже показує стан за графіком, а не «0:00».
struct WatchText: Equatable {
    let v: Int
    let title: String
    let until: Date?        // до якого часу йде таймер
    let main: String?       // великий рядок замість таймера
    let note: String

    init(_ s: SvitloAttributes.ContentState, stale: Bool) {
        let over = stale && s.until != nil
        v = over ? s.nextV : s.v
        title = v == 0 ? "Світло є" : v == 1 ? "Світла немає" : "Графіка немає"
        until = over ? nil : s.until
        let home = s.home.map { $0.components(separatedBy: " · ") } ?? []
        if over {
            main = nil
            note = v == -1 ? "Оновиться, коли відкриєте програму" : "За графіком з " + K.tm(s.until ?? s.since)
        } else if v == -1, let h = home.first {
            main = h                                             // «Вдома світло є»
            note = home.count > 1 ? home[1] : s.nextText         // «з 10:36»
        } else {
            main = nil
            // датчик каже інше, ніж графік, — це й є новина
            if let on = s.homeOn, let h = s.home, v != -1, on != (v == 0) { note = h } else { note = s.nextText }
        }
    }
}
#endif
