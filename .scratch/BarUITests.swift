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
        pick("to-do")
        app.typeText("Wrap presents"); shot("09-typing"); app.typeText("\n"); sleep(1)
        XCTAssertTrue(app.buttons["Wrap presents"].exists)
        app.buttons["Close"].firstMatch.tap(); sleep(1); shot("10-added")
        bar(340, from: "Calendar")
        app.buttons["Calendar"].firstMatch.tap(); sleep(1)
        app.buttons["Day"].firstMatch.tap(); sleep(1); shot("13-menu")
        XCTAssertTrue(app.buttons["Sign out"].exists)
        XCTAssertTrue(app.buttons["Calendars"].exists)
    }

    func testRecording() {
        bar(-200, from: "Calendar"); bar(-250, from: "Calendar"); bar(150, from: "Calendar")
        let row = app.buttons["Fix event card shadow"].firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.5))
        row.press(forDuration: 0.6, thenDragTo: at(220, 300), withVelocity: 250, thenHoldForDuration: 0.4)
        sleep(1)
        pick("to-do"); app.typeText("Wrap presents"); usleep(500_000); app.typeText("\n"); sleep(1)
        app.buttons["Close"].firstMatch.tap(); sleep(1)
        pick("event"); app.typeText("Dinner"); sleep(1)
        outside(); sleep(1)
        bar(-(barY - 120), from: "Calendar"); sleep(1)
        tab("Work"); tab("Personal"); tab("GitHub"); tab("All")
        lift("Buy groceries", onto: "Personal"); sleep(1); tab("Personal"); sleep(1)
        app.buttons["Calendar"].firstMatch.tap(); sleep(1)
        at(200, 420).press(forDuration: 0.6, thenDragTo: at(200, 520), withVelocity: 200, thenHoldForDuration: 0.2); sleep(1)
        outside(); sleep(1)
    }

    func tab(_ name: String) { app.buttons[name].firstMatch.tap(); usleep(700_000) }

    func lift(_ title: String, onto name: String) {
        app.buttons[title].firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.5))
            .press(forDuration: 0.6, thenDragTo: app.buttons[name].firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)), withVelocity: 250, thenHoldForDuration: 0.4)
    }

    func testCategories() {
        app.buttons["To-dos"].firstMatch.tap(); sleep(1); shot("c-all")
        tab("Work"); shot("c-work")
        XCTAssertTrue(app.buttons["Fix event card shadow"].exists)
        XCTAssertFalse(app.buttons["Call mom"].exists)
        pick("to-do"); shot("c-adding"); app.typeText("Send invoice\n"); sleep(1)
        XCTAssertTrue(app.buttons["Send invoice"].exists)
        app.buttons["Close"].firstMatch.tap(); sleep(1)
        tab("GitHub"); shot("c-github")
        XCTAssertTrue(app.buttons["Review the drag code"].exists)
        tab("All")
        lift("Buy groceries", onto: "Personal"); sleep(1); shot("c-dropped")
        tab("Personal"); shot("c-personal")
        XCTAssertTrue(app.buttons["Buy groceries"].exists, "A to-do dropped on a category should move there")
        app.buttons["New category"].firstMatch.tap(); sleep(1); shot("c-new")
        XCTAssertTrue(app.keyboards.firstMatch.exists)
        app.buttons["Errands"].firstMatch.tap(); sleep(1); shot("c-errands")
        XCTAssertTrue(app.buttons["Errands"].firstMatch.isSelected)
        app.buttons["New category"].firstMatch.tap(); sleep(1); app.typeText("Trip to Lisbon\n"); sleep(1); shot("c-typed")
        XCTAssertTrue(app.buttons["Trip to Lisbon"].firstMatch.isSelected)
        tab("Personal"); app.buttons["Personal"].firstMatch.press(forDuration: 1); sleep(1); shot("c-menu")
        app.buttons["Remove category"].firstMatch.tap(); sleep(1); shot("c-removed")
        XCTAssertFalse(app.buttons["Personal"].exists)
        XCTAssertTrue(app.buttons["Call mom"].exists, "Removing a category keeps its to-dos")
        bar(-340, from: "Calendar"); shot("c-split")
        app.terminate(); app.launchArguments = ["-calendarData", "busy", "-calendarMode", "Day", "-todoData", "worst"]; app.launch(); sleep(3)
        app.buttons["To-dos"].firstMatch.tap(); sleep(1); shot("c-worst")
    }

    func outside() { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.09)).tap() }

    func testTapOutsideClosesTheEvent() {
        let create = app.buttons["Create"].firstMatch
        at(200, 420).press(forDuration: 0.8); sleep(2)
        XCTAssertTrue(create.exists)
        outside(); sleep(2); shot("o-held")
        XCTAssertFalse(create.exists, "A held event should close")
        if create.exists { app.terminate(); app.launch(); sleep(3) }
        pick("event"); XCTAssertTrue(create.exists)
        outside(); sleep(2); shot("o-plus")
        XCTAssertFalse(create.exists, "An event from plus should close")
        if create.exists { app.terminate(); app.launch(); sleep(3) }
        bar(-340, from: "Calendar"); pick("event"); app.typeText("Dinner"); sleep(1)
        outside(); sleep(2); shot("o-typed")
        XCTAssertFalse(create.exists, "A typed event in the split should close")
    }

    var barY: CGFloat { app.buttons["Calendar"].firstMatch.frame.midY }

    func pick(_ kind: String) {
        app.buttons["New"].firstMatch.tap(); usleep(500_000); shot("menu-\(kind)")
        app.buttons["New \(kind)"].firstMatch.tap(); sleep(1)
    }

    func testAnyHeight() {
        let rest = barY
        for tab in ["Calendar", "To-dos"] {
            app.buttons[tab].firstMatch.tap(); sleep(1)
            XCTAssertEqual(barY, rest, accuracy: 6)
            var y = rest
            for step in [-180.0, -160.0, -170.0, 230.0, 100.0] {
                bar(step, from: "Calendar"); y += step
                XCTAssertEqual(barY, y, accuracy: 24, "\(tab): the bar should stay where it was let go")
                y = barY
                shot("a-\(tab)-\(Int(rest - y))")
            }
            bar(rest - barY - 20, from: "Calendar"); shot("a-\(tab)-closed")
            XCTAssertEqual(barY, rest, accuracy: 6, "\(tab): let go near the bottom, the split should close")
            bar(-(rest - 120), from: "Calendar"); shot("a-\(tab)-full")
            XCTAssertEqual(barY, rest, accuracy: 6, "\(tab): dragged to the top, the other page should be full")
            let other = tab == "Calendar" ? "To-dos" : "Calendar"
            XCTAssertTrue(app.buttons[other].firstMatch.isSelected)
            XCTAssertFalse(app.buttons[tab].firstMatch.isSelected)
            app.buttons[tab].firstMatch.tap(); sleep(1); shot("a-\(tab)-back")
            XCTAssertTrue(app.buttons[tab].firstMatch.isSelected)
            bar(-300, from: "Calendar")
            let open = barY
            for name in ["Calendar", "To-dos"] { app.buttons[name].firstMatch.tap(); sleep(1) }
            shot("a-\(tab)-tapped-in-split")
            XCTAssertEqual(barY, open, accuracy: 6, "\(tab): a tap should not close or switch the split")
            bar(rest - barY, from: "Calendar"); app.buttons[other].firstMatch.tap(); sleep(1)
            XCTAssertFalse(app.buttons[tab].firstMatch.isSelected)
        }
    }

    func testDragLine() {
        let rest = barY
        let line = at(app.frame.width / 2, rest - 40)
        line.press(forDuration: 0.05, thenDragTo: line.withOffset(CGVector(dx: 0, dy: -300)), withVelocity: 700, thenHoldForDuration: 0.1)
        sleep(1); shot("a-line")
        XCTAssertEqual(barY, rest - 300, accuracy: 16, "The line above the bar should drag it")
    }

    func testPlusFloats() {
        bar(-340, from: "Calendar")
        let y = barY
        pick("to-do"); shot("p-todo")
        XCTAssertEqual(barY, y, accuracy: 6, "Plus moved the split")
        XCTAssertTrue(app.keyboards.firstMatch.exists)
        app.typeText("Wrap presents"); shot("p-typed"); app.typeText("\n"); sleep(1); shot("p-added")
        XCTAssertTrue(app.buttons["Wrap presents"].exists)
        app.typeText("Second one\n"); sleep(1)
        XCTAssertTrue(app.buttons["Second one"].exists)
        app.buttons["Close"].firstMatch.tap(); sleep(1); shot("p-closed")
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        pick("event"); shot("p-event")
        XCTAssertEqual(barY, y, accuracy: 6, "Plus moved the split")
        app.typeText("Dinner"); sleep(1); shot("p-event-typed")
        outside(); sleep(1); shot("p-event-closed")
        bar(340, from: "Calendar")
        pick("event"); shot("p-event-full")
        outside(); sleep(1)
        app.buttons["To-dos"].firstMatch.tap(); sleep(1)
        pick("event"); shot("p-event-on-todos")
        outside(); sleep(1)
        pick("to-do"); shot("p-todo-on-todos")
    }

    func testScheduleOnTheLowerCalendar() {
        app.buttons["To-dos"].firstMatch.tap(); sleep(1)
        bar(-420, from: "Calendar"); shot("l-split")
        let row = app.buttons["Fix event card shadow"].firstMatch
        row.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.5))
            .press(forDuration: 0.6, thenDragTo: at(220, app.frame.height - 150), withVelocity: 300, thenHoldForDuration: 0.3)
        sleep(1); shot("l-dropped")
        XCTAssertTrue((row.value as? String ?? "").contains("Scheduled"), "A drop on the calendar below should schedule")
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
