import XCTest

@MainActor final class BreakUITests: XCTestCase {
    var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = true
        launch(["-calendarMode", "Day"])
    }

    func launch(_ more: [String] = []) {
        app = XCUIApplication()
        app.launchArguments = ["-calendarData", "busy"] + more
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

    /// A point in the window, as a share of its size, so the tests hold on small phones.
    func spot(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate { at(app.frame.width * x, app.frame.height * y) }

    func bar(_ dy: CGFloat, dx: CGFloat = 0, from label: String) {
        let c = app.buttons[label].firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        c.press(forDuration: 0.05, thenDragTo: c.withOffset(CGVector(dx: dx, dy: dy)), withVelocity: 700, thenHoldForDuration: 0.1)
        sleep(1)
    }

    var barY: CGFloat { app.buttons["Calendar"].firstMatch.frame.midY }

    func split() {
        bar(-app.frame.height * 0.39, from: "Calendar")
        XCTAssertEqual(barY, app.frame.height / 2, accuracy: 6, "The bar should sit on the seam")
    }

    func carry(_ title: String, to end: XCUICoordinate) {
        app.buttons[title].firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.5))
            .press(forDuration: 0.6, thenDragTo: end, withVelocity: 300, thenHoldForDuration: 0.3)
        sleep(1)
    }

    /// In the split, true when the grid above the bar holds a block with this title. The to-do's own row is below the bar.
    func scheduled(_ title: String) -> Bool {
        let seam = barY
        return app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", title))
            .allElementsBoundByIndex.contains { $0.frame.height > 0 && $0.frame.minY < seam }
    }

    /// Relaunches without pinning the mode, then picks Month in the menu.
    func launchInMonth() {
        app.terminate()
        launch()
        if !app.buttons["Month"].firstMatch.exists {
            for name in ["Day", "Week"] where app.buttons[name].firstMatch.exists { app.buttons[name].firstMatch.tap(); break }
            sleep(1)
            app.buttons["Month"].firstMatch.tap()
            sleep(2)
        }
        XCTAssertTrue(app.buttons["Month"].firstMatch.exists)
    }

    func testCancelDropsTheHalfTypedTodo() {
        app.buttons["New to-do"].firstMatch.tap(); sleep(1)
        app.typeText("Half typed"); shot("40-half-typed")
        let cancel = app.buttons["Close"].firstMatch
        XCTAssertTrue(cancel.exists)
        let keyboard = app.keyboards.firstMatch
        if keyboard.exists, keyboard.frame.intersects(app.frame) {
            XCTAssertFalse(keyboard.frame.intersects(cancel.frame), "The keyboard covers the cancel button")
            spot(0.5, 0.35).press(forDuration: 0.05, thenDragTo: spot(0.5, 0.98), withVelocity: 900, thenHoldForDuration: 0.1)
            sleep(1); shot("41-keyboard-swiped-away")
        }
        cancel.tap(); sleep(1); shot("42-cancelled")
        XCTAssertTrue(app.buttons["New to-do"].firstMatch.exists, "Cancel should close the field")
        XCTAssertFalse(app.buttons["Half typed"].exists, "Cancel saved the half-typed to-do")
    }

    func testAddWhileScrolledDown() {
        app.buttons["New to-do"].firstMatch.tap(); sleep(1)
        let field = app.textFields.firstMatch
        for n in 1...14 {
            field.typeText("Item \(n)\n")
            usleep(300_000)
        }
        XCTAssertTrue(app.buttons["Item 14"].exists)
        field.typeText("\n"); sleep(1)
        for _ in 0..<2 { spot(0.5, 0.75).press(forDuration: 0.05, thenDragTo: spot(0.5, 0.25)) }
        sleep(1); shot("50-scrolled-down")
        app.buttons["New to-do"].firstMatch.tap(); sleep(1); shot("51-add-while-scrolled")
        XCTAssertTrue(field.exists && field.isHittable, "Plus should show the add field when the list is scrolled down")
    }

    func testDropWhileAnEventIsSelected() {
        split()
        carry("Reply to landlord", to: spot(0.55, 0.343)); shot("60-first-dropped")
        XCTAssertTrue(scheduled("Reply to landlord"), "The first drop should schedule")
        spot(0.55, 0.343).press(forDuration: 0.6, thenDragTo: spot(0.55, 0.40), withVelocity: 200, thenHoldForDuration: 0.3)
        sleep(1); shot("61-event-moved-and-selected")
        carry("Fix event card shadow", to: spot(0.7, 0.32)); shot("62-second-dropped")
        XCTAssertTrue(scheduled("Fix event card shadow"), "A drop should schedule while an event is selected")
    }

    func testDropsThatMissTheGrid() {
        split()
        let held = app.buttons["Reply to landlord"].firstMatch
        held.press(forDuration: 0.6); sleep(1); shot("70-held-in-place")
        XCTAssertNotEqual(held.value as? String, "Done", "Holding a to-do without moving should not tick it")
        carry("Fix event card shadow", to: spot(0.55, 0.225)); shot("71-on-all-day-row")
        XCTAssertFalse(scheduled("Fix event card shadow"), "The all-day row should not schedule a time")
        let tab = app.buttons["Calendar"].firstMatch.frame
        carry("Book flights to Austin", to: at(tab.midX, tab.minY + 8)); shot("72-on-bar")
        XCTAssertFalse(scheduled("Book flights to Austin"), "A drop on the bar scheduled a block behind it")
    }

    func testSecondFingerOnTheBar() {
        let rest = barY
        app.buttons["Calendar"].firstMatch.pinch(withScale: 4, velocity: 4)
        sleep(2); shot("80-pinched-bar")
        let y = barY
        XCTAssertTrue(abs(y - rest) < 6 || abs(y - app.frame.height / 2) < 6, "The bar is stuck between its two places at \(y)")
        app.buttons["Calendar"].firstMatch.tap(); sleep(1)
        XCTAssertEqual(barY, rest, accuracy: 6)
        split(); shot("81-split-after-pinch")
        bar(app.frame.height * 0.39, from: "Calendar"); shot("82-closed-after-pinch")
        XCTAssertEqual(barY, rest, accuracy: 6)
    }

    func testMonthSplitShowsDay() {
        launchInMonth()
        split(); shot("90-month-split")
        XCTAssertTrue(app.buttons["Day"].firstMatch.exists, "The split should show Day in place of Month")
    }

    func testMonthSurvivesARelaunchInTheSplit() {
        launchInMonth()
        split()
        app.terminate()
        launch(); shot("100-relaunched")
        XCTAssertTrue(app.buttons["Month"].firstMatch.exists, "Quitting in the split should not replace the saved Month view")
    }

    func testMonthPickedInTheSplit() {
        launchInMonth()
        split()
        app.buttons["Day"].firstMatch.tap(); sleep(1); shot("110-menu-in-split")
        let month = app.buttons["Month"].firstMatch
        guard month.exists else { return }
        month.tap(); sleep(2); shot("111-month-in-split")
        carry("Reply to landlord", to: spot(0.55, 0.32)); shot("112-dropped-on-month")
        XCTAssertTrue(scheduled("Reply to landlord"), "Month can be picked in the split, but a drop on it does nothing")
    }

    func testTypeRightAfterClosingTheSplit() {
        for n in 1...8 {
            app.buttons["To-dos"].firstMatch.tap(); sleep(1)
            bar(-app.frame.height * 0.39, from: "To-dos")
            app.buttons["New to-do"].firstMatch.tap()
            sleep(n % 2 == 0 ? 3 : 1)
            app.typeText("Quick \(n)"); usleep(500_000)
            let typed = app.textFields.firstMatch.value as? String ?? "none"
            shot("120-typed-\(n)")
            app.typeText("\n"); sleep(1)
            print("ROUND", n, "typed:", typed, "added:", app.buttons["Quick \(n)"].exists, "field open:", app.buttons["Close"].firstMatch.exists)
            XCTAssertTrue(app.buttons["Quick \(n)"].exists, "Round \(n) lost the text")
            if app.buttons["Close"].firstMatch.exists { app.buttons["Close"].firstMatch.tap(); sleep(1) }
        }
    }
}
