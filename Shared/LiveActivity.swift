import ActivityKit
import Foundation

// Живий відлік на екрані блокування і в Dynamic Island
struct SvitloAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable {
        var light: Bool          // світло є зараз
        var since: Date          // з якого часу поточний стан
        var changeAt: Date       // коли зміниться
        var nextText: String     // «Вимкнуть о 14:00»
    }
    var name: String
    var queue: String
}
