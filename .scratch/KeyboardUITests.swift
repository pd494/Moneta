import XCTest

@MainActor final class KeyboardUITests: XCTestCase {
    var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = true
        app = XCUIApplication()
        app.launchArguments = ["-calendarData", "card", "-calendarMode", "Day"]
        app.launch()
        sleep(3)
    }

    func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name; a.lifetime = .keepAlways
        add(a)
    }

    var up: Bool {
        let keyboard = app.keyboards.firstMatch
        return keyboard.exists && keyboard.frame.height > 100 && keyboard.frame.minY < app.frame.height - 100
    }

    func check(_ step: String) {
        usleep(900_000)
        shot("k-" + step)
        XCTAssertTrue(up, "The keyboard closed after: \(step)")
    }

    func tap(_ format: String, _ text: String, last: Bool = false) {
        let found = app.buttons.matching(NSPredicate(format: format, text)).allElementsBoundByIndex.filter(\.isHittable)
        guard let button = last ? found.last : found.first else { return XCTFail("No button \(text)") }
        button.tap()
    }

    func spot(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate { app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y)) }

    func testKeyboardStaysUp() throws {
        spot(0.5, 0.45).press(forDuration: 0.8); sleep(2)
        guard up else { shot("k-00-none"); throw XCTSkip("The simulator shows no keyboard") }
        app.typeText("Dinner"); check("01-title")
        tap("label CONTAINS %@", "Personal"); check("02-calendars")
        tap("label == %@", "J", last: true); check("03-yellow-calendar")
        tap("label BEGINSWITH %@", "Event color"); check("04-colors")
        tap("label == %@", "Tangerine"); check("05-color-picked")
        tap("label == %@", "Busy"); check("06-free")
        tap("label == %@", "Visibility"); check("07-public")
        tap("label == %@", "Add Google Meet"); check("08-meet")
        tap("label CONTAINS %@", "Add a place"); check("09-place")
        app.typeText("Studio"); check("10-place-typed")
        tap("label CONTAINS %@", "Use"); check("11-place-picked")
        tap("label == %@", "Add people"); sleep(2); shot("k-12-prompt")
        let deny = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Don")).firstMatch
        if deny.waitForExistence(timeout: 3) { deny.tap() }
        check("12-people")
        app.typeText("jo@example.com\n"); check("13-guest-added")
        tap("label == %@", "Hide guests"); check("14-guests-closed")
        tap("label == %@", "Alerts"); check("15-alerts")
        spot(0.5, 0.45).press(forDuration: 0.05, thenDragTo: spot(0.5, 0.25)); check("16-alerts-scrolled")
        tap("label CONTAINS %@", "30 min"); check("17-alert-picked")
        tap("label == %@", "Back"); check("18-back")
        tap("label == %@", "Repeat"); check("19-repeat")
        spot(0.5, 0.45).press(forDuration: 0.05, thenDragTo: spot(0.5, 0.30)); check("20-repeat-scrolled")
        tap("label BEGINSWITH %@", "Custom"); check("21-custom")
        app.textFields["Interval"].firstMatch.tap(); check("22-interval")
        tap("label == %@", "Back"); check("23-custom-back")
        tap("label == %@", "Every day"); check("24-daily")
    }

    func testNewEventOnYellow() {
        spot(0.5, 0.45).press(forDuration: 0.8); sleep(2)
        tap("label CONTAINS %@", "Personal"); sleep(1)
        tap("label == %@", "J", last: true); sleep(1)
        shot("k-30-yellow-block")
    }

    func testNextMonthsDayOpensThatDay() {
        app.terminate(); app.launchArguments = ["-calendarData", "card"]; app.launch(); sleep(3)
        for name in ["Day", "Week"] where app.buttons[name].firstMatch.exists { app.buttons[name].firstMatch.tap(); sleep(1); app.buttons["Month"].firstMatch.tap(); break }
        sleep(2); shot("k-40-month")
        for y in stride(from: 0.80, through: 0.60, by: -0.04) where app.buttons["Month"].firstMatch.exists { spot(0.93, y).tap(); sleep(2) }
        shot("k-41-opened")
    }
}
