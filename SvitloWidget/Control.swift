import WidgetKit
import SwiftUI
import AppIntents

// Кнопка в Пункті керування (iOS 18+): стан світла для вибраної черги і час наступної зміни.
// Натискання відкриває програму. Значення оновлюється, коли програма оновлює графік,
// і в моменти зміни за розкладом (разом із віджетами).

@available(iOS 18.0, *)
struct ControlQueue: ControlConfigurationIntent {
    static var title: LocalizedStringResource = "Черга"
    static var description = IntentDescription("Для якої черги показувати стан світла.")
    @Parameter(title: "Черга", default: .q31) var queue: QueueOpt
    @Parameter(title: "Назва", default: "") var name: String
}

struct CtlValue {
    let title: String
    let sub: String
    let icon: String
    let off: Bool
}

@available(iOS 18.0, *)
struct CtlProvider: AppIntentControlValueProvider {
    func previewValue(configuration c: ControlQueue) -> CtlValue {
        CtlValue(title: "Світло є", sub: "до 19:00 · " + c.queue.rawValue, icon: "lightbulb.fill", off: false)
    }
    func currentValue(configuration c: ControlQueue) async throws -> CtlValue {
        let (doc, _) = await loadDoc()
        let s = QState.at(doc, q: c.queue.rawValue, name: c.name, Date(), stale: false)
        let who = c.name.isEmpty ? c.queue.rawValue : c.name
        let nx = s.nextText(short: true)
        return CtlValue(title: s.label,
                        sub: (nx.isEmpty ? "" : nx + " · ") + who,
                        icon: s.none ? "wifi.slash" : s.v == 0 ? "lightbulb.fill" : s.v == 1 ? "lightbulb.slash" : "lightbulb",
                        off: s.v == 1)
    }
}

@available(iOS 18.0, *)
struct SvitloControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        AppIntentControlConfiguration(kind: "svitlo.control", provider: CtlProvider()) { v in
            ControlWidgetButton(action: OpenSvitlo()) {
                Label {
                    Text(v.title)
                    Text(v.sub)
                } icon: {
                    Image(systemName: v.icon)
                }
            }
            .tint(v.off ? Color(hex: 0x86b6ff) : Theme.y)
        }
        .displayName("Світло")
        .description("Стан світла й час наступної зміни для вибраної черги.")
        .promptsForUserConfiguration()
    }
}

/// Та сама кнопка для Apple Watch (watchOS 26+). Годинник показує лише ті кнопки з iPhone, що не відкривають
/// програму, тож ця натисканням перечитує графік. Окрема програма на годиннику не потрібна.
@available(iOS 18.0, *)
struct SvitloWatchControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        AppIntentControlConfiguration(kind: "svitlo.watch", provider: CtlProvider()) { v in
            ControlWidgetButton(action: RefreshWidget()) {
                Label {
                    Text(v.title)
                    Text(v.sub)
                } icon: {
                    Image(systemName: v.icon)
                }
            }
            .tint(v.off ? Color(hex: 0x86b6ff) : Theme.y)
        }
        .displayName("Світло для Apple Watch")
        .description("Стан світла на годиннику чи iPhone. Натискання оновлює графік, програма не відкривається.")
        .promptsForUserConfiguration()
    }
}

/// Попросити iOS оновити кнопку в Пункті керування
func reloadControls() {
    if #available(iOS 18.0, *) { ControlCenter.shared.reloadAllControls() }
}
