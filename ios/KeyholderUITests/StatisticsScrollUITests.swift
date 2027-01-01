import XCTest

/// The statistics page scrolls wherever the finger lands. The screen time
/// report on it is drawn by another process, which takes every touch on it
/// unless the app keeps them. The simulator never starts the report, so
/// something else from another process takes its place (`-PageReport`).
final class StatisticsScrollUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = true
        open("-PageReport")
    }

    private func open(_ report: String) {
        app = XCUIApplication()
        app.launchArguments = ["-StoreShot", "home", "-PageOpen", "statistics", report]
        app.launch()
        XCTAssertTrue(cardTitle.waitForExistence(timeout: 20), "No screen time card")
        // The report comes from its own process, a little after the page.
        Thread.sleep(forTimeInterval: 4)
    }

    private var cardTitle: XCUIElement { app.staticTexts["Screen time, whole iPhone"] }

    private func point(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y))
    }

    /// How far the page moved up for a finger that went up by `distance`.
    private func drag(from x: CGFloat, _ y: CGFloat, up distance: CGFloat) -> CGFloat {
        let before = cardTitle.frame.minY
        point(x, y).press(forDuration: 0.05, thenDragTo: point(x, y - distance), withVelocity: .slow, thenHoldForDuration: 0.2)
        Thread.sleep(forTimeInterval: 0.8)
        return before - cardTitle.frame.minY
    }

    /// The card near the top of the screen, dragged there by the page's edge.
    /// On a Monday the page is shorter: no day of the week is over, so the card
    /// has no "That's 3 whole days" yet, and it stops a little lower.
    private func bringUpTheCard() {
        let height = app.frame.height
        for _ in 0..<6 where cardTitle.frame.minY > height * 0.4 {
            _ = drag(from: 8, height * 0.75, up: min(cardTitle.frame.minY - height * 0.3, height * 0.5))
        }
        XCTAssertLessThan(cardTitle.frame.minY, height * 0.55, "The page's edge doesn't scroll it")
    }

    private func picture(_ name: String) {
        let picture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        picture.name = name
        picture.lifetime = .keepAlways
        add(picture)
    }

    func testTheReportScrollsThePage() {
        bringUpTheCard()
        let title = cardTitle.frame
        picture("statistics-report")
        // Back down the page, so there is room whatever the card's height.
        for (x, below) in [(app.frame.midX, 60), (app.frame.width * 0.2, 140), (app.frame.width * 0.8, 200)] as [(CGFloat, CGFloat)] {
            let moved = drag(from: x, cardTitle.frame.maxY + below, up: -110)
            XCTAssertLessThan(moved, -60, "A finger \(below) points into the report doesn't scroll the page")
            _ = drag(from: 8, app.frame.height * 0.7, up: cardTitle.frame.minY - title.minY)
        }
    }

    /// The checks here mean something only while this holds: without the app's
    /// layer, a finger on the other process's view doesn't scroll the page.
    func testWithoutTheLayerTheReportTakesTheTouches() {
        open("-PageBareReport")
        bringUpTheCard()
        picture("statistics-report-bare")
        let moved = drag(from: app.frame.midX, cardTitle.frame.maxY + 140, up: -110)
        XCTAssertLessThan(abs(moved), 20, "The stand-in doesn't take touches: it can't stand in for the report")
    }

    func testAFlickOnTheReportScrollsThePage() {
        bringUpTheCard()
        let before = cardTitle.frame
        let from = point(app.frame.midX, before.maxY + 60)
        from.press(forDuration: 0.02, thenDragTo: from.withOffset(CGVector(dx: 0, dy: 160)), withVelocity: .fast, thenHoldForDuration: 0)
        Thread.sleep(forTimeInterval: 1.5)
        XCTAssertGreaterThan(cardTitle.frame.minY - before.minY, 60, "A flick on the report doesn't scroll the page")
    }

    func testSwipingRightOnTheReportGoesBack() {
        bringUpTheCard()
        let from = point(app.frame.width * 0.3, cardTitle.frame.maxY + 80)
        from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: app.frame.width * 0.45, dy: 4)))
        XCTAssertTrue(cardTitle.waitForNonExistence(timeout: 5), "Still on the statistics page")
    }

    /// The bars and the calendar are buttons: a drag on one is still a scroll.
    func testTheChartsScrollThePage() {
        for span in ["Week", "Month"] {
            app.buttons[span].tap()
            Thread.sleep(forTimeInterval: 1.5)
            for part in [0.45, 0.55, 0.65] as [CGFloat] {
                let moved = drag(from: app.frame.width * 0.45, app.frame.height * part, up: 110)
                XCTAssertGreaterThan(moved, 60, "\(span): a finger at \(part) of the screen doesn't scroll the page")
                _ = drag(from: 8, app.frame.height * 0.4, up: -110)
            }
        }
    }

    /// The day's bars: a tap or a slide along them picks the hour, a slide to
    /// the right doesn't go back a page, and up and down still scrolls.
    func testTheDaysBarsFollowTheFinger() {
        app.buttons["Day"].tap()
        // Two days ago: an allowance used up, and time given twice after it.
        app.buttons["Earlier"].tap()
        app.buttons["Earlier"].tap()
        let chart = app.descendants(matching: .any)["dayHours"].firstMatch
        XCTAssertTrue(chart.waitForExistence(timeout: 5), "No bars")
        // iOS puts a narrow space before PM.
        func value() -> String { (chart.value as? String ?? "").replacingOccurrences(of: "\u{202F}", with: " ") }
        XCTAssertTrue(value().hasPrefix("12 – 1 PM, 25 min"), "Not on the fullest hour first: \(value())")
        let bars = { (x: CGFloat) in chart.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.6)) }
        // 16 hours, from seven to eleven.
        bars(1.5 / 16).tap()
        XCTAssertTrue(value().hasPrefix("8 – 9 AM, 15 min"), "A tap on eight: \(value())")
        bars(1.5 / 16).press(forDuration: 0.05, thenDragTo: bars(14.5 / 16), withVelocity: .slow, thenHoldForDuration: 0.2)
        XCTAssertTrue(chart.exists, "A slide to the right went back")
        XCTAssertTrue(value().hasPrefix("9 – 10 PM, 10 min"), "A slide to nine in the evening: \(value())")
        picture("statistics-day-touched")
        let moved = drag(from: chart.frame.midX, chart.frame.minY + chart.frame.height * 0.6, up: 90)
        XCTAssertGreaterThan(moved, 40, "A finger on the bars doesn't scroll the page")
    }

    /// The week's squares: a touch says the day, the part of it and the minutes.
    func testTheWeeksSquaresSayTheirMinutes() {
        app.buttons["Earlier"].tap()
        let squares = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", " morning, 5"))
        XCTAssertTrue(squares.firstMatch.waitForExistence(timeout: 5), "No squares")
        XCTAssertEqual(squares.count, 7, "Not a morning for each day")
        for _ in 0..<4 where !squares.element(boundBy: 2).isHittable {
            _ = drag(from: 8, app.frame.height * 0.75, up: app.frame.height * 0.3)
        }
        let wednesday = squares.element(boundBy: 2)
        wednesday.tap()
        XCTAssertTrue(wednesday.isSelected, "The touched square isn't marked")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Wednesday morning, 5")).firstMatch.exists,
                      "Its day isn't written above")
        picture("statistics-week-touched")
    }

    /// iOS takes seconds to bring a report up: it isn't thrown away on going
    /// to another day, or from the week to the month and back.
    func testReportsStayLoaded() {
        func expect(_ number: Int, _ place: String) {
            XCTAssertTrue(app.staticTexts["Report \(number)"].waitForExistence(timeout: 5), "\(place): not report \(number)")
            XCTAssertFalse(app.staticTexts["Report \(number + 1)"].exists, "\(place): a new report")
        }
        expect(1, "This week")
        app.buttons["Month"].tap()
        expect(2, "This month")
        app.buttons["Week"].tap()
        expect(1, "Back to this week")
        app.buttons["Earlier"].tap()
        expect(1, "Last week")
        app.buttons["Later"].tap()
        app.buttons["Day"].tap()
        expect(3, "Today")
        app.buttons["Earlier"].tap()
        expect(3, "Yesterday")
        app.buttons["Later"].tap()
        expect(3, "Back to today")
        app.buttons["Month"].tap()
        expect(2, "Back to this month")
        app.buttons["Week"].tap()
        expect(1, "Back to this week again")
    }
}
