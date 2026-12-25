import XCTest

/// The habit test is only there when tests are shown, and does nothing until
/// it's turned on. The simulator has no Screen Time, so the counting itself is
/// only seen on a phone; `-HabitSample` fills the pages with made-up weeks.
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

    private func open(_ app: XCUIApplication) {
        let row = row(app)
        XCTAssertTrue(row.waitForExistence(timeout: 5), "No habit test row in Settings")
        for _ in 0..<8 where !row.isHittable { app.swipeUp() }
        row.tap()
    }

    private func words(_ app: XCUIApplication, _ text: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    /// Kept with the results: scripts can take the pages out of them.
    private func picture(_ name: String) {
        let picture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        picture.name = name
        picture.lifetime = .keepAlways
        add(picture)
    }

    func testHiddenWithoutTests() {
        XCTAssertFalse(row(settings([])).waitForExistence(timeout: 3), "The habit test shows outside test builds")
    }

    func testOpensAndIsOff() {
        let app = settings(["-ShowTests"])
        open(app)
        let off = app.staticTexts["Off. Nothing is counted."]
        XCTAssertTrue(off.waitForExistence(timeout: 5), "The habit test isn't off to begin with")
        picture("habits-off")
    }

    /// Apple's own list is empty in the simulator; what's above it isn't.
    func testRecommendationsAboveThePicker() {
        let app = settings(["-ShowTests", "-HabitSample"])
        open(app)
        let count = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Apps to count")).firstMatch
        XCTAssertTrue(count.waitForExistence(timeout: 10), "No row to choose the apps")
        for _ in 0..<6 where !count.isHittable { app.swipeUp() }
        count.tap()
        XCTAssertTrue(words(app, "Social, Games, Entertainment").waitForExistence(timeout: 10), "No recommendation")
        XCTAssertTrue(words(app, "Productivity & Finance, Travel, Utilities").exists, "Nothing about what to leave out")
        picture("habit-picker")
        app.buttons["Cancel"].tap()
        XCTAssertTrue(count.waitForExistence(timeout: 5), "Cancel didn't close the list")
    }

    /// Three made-up weeks: one app turning into a habit, maps, a late game,
    /// and one marked useful.
    func testThePagesWithThreeWeeksOfNumbers() {
        let app = settings(["-ShowTests", "-HabitSample"])
        open(app)
        let habit = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Keeps coming back, late at night, climbing")).firstMatch
        XCTAssertTrue(habit.waitForExistence(timeout: 10), "The habit isn't found")
        XCTAssertTrue(words(app, "No warning sign").exists, "Maps isn't left alone")
        XCTAssertTrue(words(app, "One sign: late at night").exists, "The late game isn't left alone")
        XCTAssertTrue(words(app, "Never mentioned").exists, "The useful app isn't listed")
        picture("habits")

        habit.tap()
        XCTAssertTrue(words(app, "Why Keyholder asks").waitForExistence(timeout: 5), "The page about the app didn't open")
        XCTAssertTrue(words(app, "At least 25 returns on a normal day").waitForExistence(timeout: 5), "No returns")
        XCTAssertTrue(words(app, "After 22:00 on 4 of 7 nights").exists, "No late nights")
        picture("habit-ask")
        let useful = app.buttons["No, this one’s useful"]
        for _ in 0..<4 where !useful.isHittable { app.swipeUp() }
        picture("habit-ask-bottom")
        useful.tap()
        XCTAssertTrue(words(app, "Nothing yet").waitForExistence(timeout: 10), "A useful app is still worth a look")

        let time = app.buttons["Time spent"]
        for _ in 0..<6 where !time.isHittable { app.swipeUp() }
        picture("habits-bottom")
        time.tap()
        let before = app.buttons["Day before"]
        XCTAssertTrue(before.waitForExistence(timeout: 5), "Time spent didn't open")
        before.tap()
        XCTAssertTrue(words(app, "Yesterday").waitForExistence(timeout: 5))
        XCTAssertTrue(words(app, "At least 25 returns, late at night").waitForExistence(timeout: 5), "No returns yesterday")
        picture("habit-time")
    }
}
