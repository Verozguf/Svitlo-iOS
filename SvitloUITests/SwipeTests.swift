import XCTest

/// Автоперевірка в симуляторі перед кожним релізом: жести мають справді працювати,
/// а не лише компілюватися.
final class SwipeTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private func launch(_ extra: [String] = []) -> XCUIApplication {
        let seed = Data(#"{"profiles":[{"id":"a","name":"Дім","q":"3.1","on":true},{"id":"b","name":"Батьки","q":"4.2","on":true}],"active":"a","theme":"auto"}"#.utf8).base64EncodedString()
        let app = XCUIApplication()
        // -shotDemo 1: тестовий графік без інтернету
        app.launchArguments = ["-svitloSeed", seed, "-view", "today", "-shotDemo", "1"] + extra
        app.launch()
        return app
    }

    private func waitLabel(_ e: XCUIElement, prefix: String, _ msg: String) {
        let p = NSPredicate(format: "label BEGINSWITH %@", prefix)
        let r = XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: p, object: e)], timeout: 8)
        XCTAssertEqual(r, .completed, msg + " (зараз: «\(e.label)»)")
    }

    /// Свайп убік перемикає «Дім» ↔ «Батьки»
    func testSwipeSwitchesProfile() {
        let app = launch()
        let name = app.staticTexts["heroName"]
        XCTAssertTrue(name.waitForExistence(timeout: 20), "Верхній блок не з'явився")
        waitLabel(name, prefix: "Дім", "Спочатку має бути «Дім»")

        app.swipeLeft()
        waitLabel(name, prefix: "Батьки", "Свайп уліво не перемкнув на «Батьки»")

        app.swipeRight()
        waitLabel(name, prefix: "Дім", "Свайп управо не повернув на «Дім»")
    }

    /// Вкладки внизу перемикаються
    func testTabs() {
        let app = launch()
        XCTAssertTrue(app.staticTexts["heroName"].waitForExistence(timeout: 20))
        app.buttons["Налаштування"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Сповіщення"].firstMatch.waitForExistence(timeout: 8), "Не відкрились «Налаштування»")
    }

    /// Вкладка «Вдома»: є лише з розеткою і відкривається
    func testPowerTab() {
        let plain = launch()
        XCTAssertTrue(plain.staticTexts["heroName"].waitForExistence(timeout: 20))
        XCTAssertFalse(plain.buttons["tab-power"].exists, "Без коду розетки вкладки «Вдома» не має бути")
        plain.terminate()
        let app = launch(["-demoPower", "1"])
        XCTAssertTrue(app.staticTexts["heroName"].waitForExistence(timeout: 20))
        let tab = app.buttons["tab-power"].firstMatch
        XCTAssertTrue(tab.waitForExistence(timeout: 10), "З розеткою має з'явитися вкладка «Вдома»")
        tab.tap()
        XCTAssertTrue(app.staticTexts["Світло вдома"].firstMatch.waitForExistence(timeout: 8), "Вкладка «Вдома» не відкрилась")
        XCTAssertTrue(app.staticTexts["Сьогодні"].firstMatch.waitForExistence(timeout: 5), "Немає дня «Сьогодні»")
        // торкання смуги «Вдома» показує час (крок 5 хв) і стан
        let bar = app.descendants(matching: .any)["powerBar"].firstMatch
        XCTAssertTrue(bar.waitForExistence(timeout: 5), "Немає смуги «Вдома»")
        var n = 0
        while bar.frame.maxY > app.frame.maxY - 120 && n < 6 { app.swipeUp(); n += 1 }
        bar.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let tip = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH '12:00 · '")).firstMatch
        XCTAssertTrue(tip.waitForExistence(timeout: 4), "Після торкання смуги «Вдома» посередині немає підказки «12:00 · …»")
    }

    /// «Мої графіки» → «Перевірити адресу» відкриває пошук
    func testAddressCheckOpens() {
        let app = launch()
        XCTAssertTrue(app.staticTexts["heroName"].waitForExistence(timeout: 20))
        app.buttons["Мої графіки"].firstMatch.tap()
        let b = app.buttons["Перевірити адресу"].firstMatch
        XCTAssertTrue(b.waitForExistence(timeout: 15), "Немає кнопки «Перевірити адресу»")
        var i = 0
        while !b.isHittable && i < 8 { app.swipeUp(); i += 1 }
        b.tap()
        XCTAssertTrue(app.staticTexts["Населений пункт"].firstMatch.waitForExistence(timeout: 8), "Пошук адреси не відкрився")
    }

    /// Торкання смуги дня показує час і стан над пальцем
    func testBarTapShowsTip() {
        let app = launch()
        XCTAssertTrue(app.staticTexts["heroName"].waitForExistence(timeout: 20))
        let bar = app.descendants(matching: .any)["dayBar"]
        XCTAssertTrue(bar.waitForExistence(timeout: 10), "Смуги дня немає")
        // смуга дня — під верхнім блоком, на екрані її може не бути: прокручуємо потроху, доки вона не стане над нижнім меню
        let win = app.windows.firstMatch.frame
        var i = 0
        while bar.frame.maxY > win.maxY - 160 && i < 10 {
            let s = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))
            s.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)))
            i += 1
        }
        XCTAssertLessThan(bar.frame.maxY, win.maxY - 100, "Не вдалося докрутити до смуги дня")
        sleep(1)
        bar.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        // підказка ховається за кілька секунд: шукаємо одразу текст із потрібним часом
        let tip = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH '12:00' AND label CONTAINS 'світл'")).firstMatch
        XCTAssertTrue(tip.waitForExistence(timeout: 4), "Після торкання смуги посередині немає підказки «12:00 · світл…»")
        // ведемо пальцем, не відпускаючи: час іде за ним, а графік не перемикається
        let who = app.staticTexts["heroName"].label
        bar.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.5))
            .press(forDuration: 0.05, thenDragTo: bar.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.5)))
        let moved = app.staticTexts.matching(NSPredicate(format: "(label BEGINSWITH '18:00' OR label BEGINSWITH '17:30') AND label CONTAINS 'світл'")).firstMatch
        XCTAssertTrue(moved.waitForExistence(timeout: 2.5), "Підказка не йде за пальцем до «18:00»")
        XCTAssertEqual(app.staticTexts["heroName"].label, who, "Рух по смузі перемкнув графік")
    }

    /// «Налаштування»: картка нової версії і кнопка «Скопіювати код для віджета»
    func testUpdateCardAndCopyKey() {
        let app = launch(["-demoPower", "1", "-demoUpdate", "1"])
        XCTAssertTrue(app.staticTexts["heroName"].waitForExistence(timeout: 20))
        app.buttons["Налаштування"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Є нова версія"].firstMatch.waitForExistence(timeout: 10), "Немає картки «Є нова версія»")
        XCTAssertTrue(app.links["Скачати .ipa"].firstMatch.exists || app.buttons["Скачати .ipa"].firstMatch.exists, "Немає кнопки «Скачати .ipa»")
        let copy = app.buttons["copyPowerKey"].firstMatch
        XCTAssertTrue(copy.waitForExistence(timeout: 8), "Немає кнопки «Скопіювати код для віджета»")
        var n = 0
        while !copy.isHittable && n < 10 { app.swipeUp(); n += 1 }
        copy.tap()
        let toast = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Код скопійовано'")).firstMatch
        XCTAssertTrue(toast.waitForExistence(timeout: 4), "Після копіювання немає підказки")
    }

    private func ticks(_ app: XCUIApplication, _ msg: String) {
        let c = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Залишилося '")).firstMatch
        XCTAssertTrue(c.waitForExistence(timeout: 10), "Немає відліку: " + msg)
        let was = c.label
        let r = XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "label != %@", was), object: c)], timeout: 6)
        XCTAssertEqual(r, .completed, "Відлік стоїть на «\(was)»: " + msg)
    }

    /// Відлік іде одразу, після прокрутки вниз і назад (там він спиняється) і після згортання програми
    func testCountdownKeepsTicking() {
        let app = launch()
        XCTAssertTrue(app.staticTexts["heroName"].waitForExistence(timeout: 20))
        ticks(app, "після запуску")
        for _ in 0..<4 { app.swipeUp() }
        for _ in 0..<6 { app.swipeDown() }
        ticks(app, "після прокрутки")
        XCUIDevice.shared.press(.home)
        sleep(4)
        app.activate()
        ticks(app, "після повернення в програму")
    }
}
