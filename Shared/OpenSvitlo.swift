import AppIntents

/// Відкриває програму. Лежить у Shared, бо кнопка Пункту керування запускає її з віджета,
/// а виконується вона в самій програмі.
struct OpenSvitlo: AppIntent {
    static var title: LocalizedStringResource = "Відкрити «Світло»"
    static var description = IntentDescription("Відкриває програму на графіку.")
    static var openAppWhenRun: Bool = true
    static var isDiscoverable: Bool = false
    func perform() async throws -> some IntentResult { .result() }
}
