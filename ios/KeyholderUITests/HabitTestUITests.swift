import XCTest

/// The habit test is only there when tests are shown, and does nothing until
/// it's turned on. The simulator has no Screen Time, so the counting itself
/// is only seen on a phone.
final class HabitTestUITests: XCTestCase {
    private func settings(_ arguments: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-StoreShot", "home"] + arguments
        app.launch()
        let settings = app.buttons["Settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 20), "Home didn't open")
        settings.tap()
        XCTAssertTrue(app.buttons["Show the tour again"].waitForExistence(timeout: 5), "Settings didn't open")
        return app
    }

    private func row(_ app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Habit test")).firstMatch
    }

    func testHiddenWithoutTests() {
        XCTAssertFalse(row(settings([])).waitForExistence(timeout: 3), "The habit test shows outside test builds")
    }

    func testOpensAndIsOff() {
        let app = settings(["-ShowTests"])
        let row = row(app)
        XCTAssertTrue(row.waitForExistence(timeout: 5), "No habit test row in Settings")
        for _ in 0..<8 where !row.isHittable { app.swipeUp() }
        row.tap()
        let off = app.staticTexts["Off. Nothing is counted."]
        XCTAssertTrue(off.waitForExistence(timeout: 5), "The habit test isn't off to begin with")
    }
}
