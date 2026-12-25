import XCTest

@MainActor final class WorstUITests: XCTestCase {
    var app: XCUIApplication!

    func launch(_ data: String, _ more: [String] = []) {
        app = XCUIApplication()
        app.launchArguments = ["-calendarData", "breaks", "-calendarMode", "Day", "-todoData", data] + more
        app.launch()
        sleep(3)
    }

    func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name; a.lifetime = .keepAlways
        add(a)
    }

    func spot(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
        app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y))
    }

    func split() {
        let c = app.buttons["Calendar"].firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        c.press(forDuration: 0.05, thenDragTo: c.withOffset(CGVector(dx: 0, dy: -app.frame.height * 0.39)), withVelocity: 700, thenHoldForDuration: 0.1)
        sleep(1)
    }

    func testWorstTodos() {
        launch("worst")
        app.buttons["To-dos"].firstMatch.tap(); sleep(1); shot("w01-todos")
        app.buttons["New to-do"].firstMatch.tap(); sleep(1)
        app.typeText("Ask Aleksandra Wisniewska-Kowalczyk about the northwind-industries-holdings renewal"); shot("w02-long-new")
        app.typeText("\n"); sleep(1); XCTAssertFalse((app.textFields.firstMatch.value as? String ?? "").contains("Ask")); XCTAssertTrue(app.keyboards.firstMatch.exists); shot("w02b-returned"); app.buttons["Close"].firstMatch.tap(); sleep(1)
        split(); shot("w03-split")
        app.buttons["J"].firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.6, thenDragTo: spot(0.6, 0.34), withVelocity: 300, thenHoldForDuration: 0.3)
        sleep(1); shot("w04-one-minute-dropped")
        spot(0.5, 0.63).press(forDuration: 0.6, thenDragTo: spot(0.6, 0.30), withVelocity: 300, thenHoldForDuration: 0.3)
        sleep(1); shot("w05-second-dropped")
    }

    func testWorstSearch() {
        launch("worst")
        spot(323.0 / 402, 85.0 / 874).tap(); sleep(1); shot("w10-search")
        app.typeText("a"); sleep(1); shot("w11-results")
        app.typeText("zzzz"); sleep(1); shot("w12-nothing")
    }

    func testCounts() {
        launch("empty")
        app.buttons["To-dos"].firstMatch.tap(); sleep(1); shot("w20-empty")
        split(); shot("w21-empty-split")
        app.terminate(); launch("one")
        app.buttons["To-dos"].firstMatch.tap(); sleep(1); shot("w22-one")
        app.terminate(); launch("many")
        app.buttons["To-dos"].firstMatch.tap(); sleep(1); shot("w23-many")
        for _ in 0..<4 { spot(0.5, 0.75).press(forDuration: 0.02, thenDragTo: spot(0.5, 0.2), withVelocity: 3000, thenHoldForDuration: 0) }
        shot("w24-many-scrolled")
    }

    func testEnvironments() {
        launch("worst", ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        app.buttons["To-dos"].firstMatch.tap(); sleep(1); shot("w30-large-text")
        app.terminate(); launch("worst", ["-AppleTextDirection", "YES", "-NSForceRightToLeftWritingDirection", "YES"])
        shot("w31-rtl-calendar")
        app.buttons["To-dos"].firstMatch.tap(); sleep(1); shot("w32-rtl-todos")
        app.terminate(); launch("worst", ["-AppleLanguages", "(de)", "-AppleLocale", "de_DE"])
        app.buttons["To-dos"].firstMatch.tap(); sleep(1); shot("w33-german")
        split(); shot("w34-german-split")
    }
}
