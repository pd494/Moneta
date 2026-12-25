import XCTest

@MainActor final class BarUITests: XCTestCase {
    var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = true
        app = XCUIApplication()
        app.launchArguments = ["-calendarData", "busy", "-calendarMode", "Day"]
        app.launch()
        sleep(3)
    }

    func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name; a.lifetime = .keepAlways
        add(a)
    }

    func at(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y))
    }

    func bar(_ dy: CGFloat, dx: CGFloat = 0, from label: String) {
        let c = app.buttons[label].firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        c.press(forDuration: 0.05, thenDragTo: c.withOffset(CGVector(dx: dx, dy: dy)), withVelocity: 700, thenHoldForDuration: 0.1)
        sleep(1)
    }

    func testBar() {
        shot("01-day")
        app.buttons["To-dos"].firstMatch.tap(); sleep(1); shot("02-todos")
        bar(0, dx: -120, from: "To-dos"); shot("03-slid-back")
        bar(-340, from: "Calendar"); shot("04-split")
        let row = app.buttons["Fix event card shadow"].firstMatch
        XCTAssertTrue(row.exists)
        let start = row.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.5))
        start.press(forDuration: 0.6, thenDragTo: at(220, 290), withVelocity: 300, thenHoldForDuration: 0.3)
        sleep(1); shot("05-dropped")
        app.buttons["Call mom"].firstMatch.tap(); sleep(1); shot("06-done")
        bar(340, from: "Calendar"); shot("07-closed")
        app.buttons["To-dos"].firstMatch.tap(); sleep(1)
        bar(-340, from: "To-dos"); shot("08-split-from-todos")
        app.buttons["New to-do"].firstMatch.tap(); sleep(1)
        app.typeText("Wrap presents"); shot("09-typing"); app.typeText("\n"); sleep(1)
        XCTAssertTrue(app.buttons["Wrap presents"].exists)
        app.buttons["Cancel new to-do"].firstMatch.tap(); sleep(1); shot("10-added")
        print("SEARCHES", app.buttons.matching(identifier: "Search").count)
        at(323, 85).tap(); sleep(1); shot("11-search")
        app.typeText("re"); sleep(1); shot("12-results")
        app.buttons["Close search"].tap(); sleep(1)
        at(367, 85).tap(); sleep(1); shot("13-profile")
        at(60, 500).tap(); sleep(1)
    }

    func testRecording() {
        print("RECORD")
        app.buttons["To-dos"].firstMatch.tap(); sleep(1)
        bar(0, dx: -120, from: "To-dos")
        bar(-340, from: "Calendar")
        let row = app.buttons["Fix event card shadow"].firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.5))
        row.press(forDuration: 0.6, thenDragTo: at(220, 390), withVelocity: 180, thenHoldForDuration: 0.4)
        sleep(1)
        bar(340, from: "Calendar")
        app.buttons["To-dos"].firstMatch.tap(); sleep(1); shot("30-scheduled")
        bar(-340, from: "To-dos"); bar(340, from: "To-dos")
    }

    func testMonthAndCard() {
        app.terminate(); app.launchArguments = ["-calendarData", "card"]; app.launch(); sleep(3)
        for name in ["Day", "Week", "Month"] where app.buttons[name].firstMatch.exists { app.buttons[name].firstMatch.tap(); break }
        sleep(1); app.buttons["Month"].firstMatch.tap(); sleep(2)
        shot("20-month")
        bar(-340, from: "Calendar"); shot("21-month-split")
        bar(340, from: "Calendar"); shot("22-month-back")
        app.terminate(); app.launchArguments = ["-calendarData", "busy", "-calendarMode", "Week"]; app.launch(); sleep(3)
        shot("23-week")
        bar(-340, from: "Calendar"); shot("24-week-split")
        app.terminate(); app.launchArguments = ["-calendarData", "busy", "-calendarMode", "Day"]; app.launch(); sleep(3)
        at(200, 420).press(forDuration: 0.8); sleep(2); shot("25-editor")
    }
}
// round 5
