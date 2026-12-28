import XCTest

/// Changing the daily allowance once locked: less is saved alone, more is a
/// request to the keyholder. Run in the simulator by the iOS build workflow
/// (`.github/workflows/ios.yml`, job "ui"), on the made-up story of the store
/// screenshots with 45 minutes a day: no account, nothing is sent.
final class AllowanceUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
    }

    private func open(_ page: [String]) {
        app = XCUIApplication()
        app.launchArguments = ["-StoreShot", "home", "-ScreenTimeAllowed", "-PageAllowance", "45",
                               "-AppleLanguages", "(en)", "-AppleLocale", "en_US"] + page
        app.launch()
    }

    private func openAllowance() {
        open(["-PageOpen", "allowance"])
        XCTAssertTrue(change.waitForExistence(timeout: 20), "The Daily allowance page didn't open")
        XCTAssertTrue(text("45 min").exists, "It doesn't say 45 minutes a day")
    }

    private var change: XCUIElement { app.buttons["Change your allowance"] }

    private func text(_ words: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch
    }

    /// Opens the week, then its list of amounts, and picks one.
    private func choose(_ amount: String) {
        openAllowance()
        change.tap()
        let save = app.buttons["Save"]
        XCTAssertTrue(save.waitForExistence(timeout: 5), "The week didn't open")
        XCTAssertFalse(save.isEnabled, "Nothing changed yet, but it can be saved")
        // The row, not the choice of the same name above it ("Every day, Weekends,
        // Each day") nor the allowance on the home screen behind the page.
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@ AND NOT label CONTAINS 'allowance'", "45 min")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5), "No amount to change")
        row.tap()
        let choice = app.buttons[amount]
        XCTAssertTrue(choice.waitForExistence(timeout: 5), "\(amount) isn't offered")
        choice.tap()
    }

    func testTheHomeCardOpensIt() {
        open([])
        let card = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Daily allowance: ")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 20), "No allowance on the home screen")
        let picture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        picture.name = "allowance-home"
        picture.lifetime = .keepAlways
        add(picture)
        card.tap()
        XCTAssertTrue(change.waitForExistence(timeout: 5), "Tapping the allowance opens nothing")
    }

    func testLessIsSavedAlone() {
        choose("15 min")
        let save = app.buttons["Save"]
        XCTAssertTrue(save.waitForExistence(timeout: 5) && save.isEnabled, "Less can't be saved")
        XCTAssertFalse(text("request to Sam").exists, "Less says it's a request")
        save.tap()
        XCTAssertTrue(change.waitForExistence(timeout: 5), "The week stayed open")
        XCTAssertTrue(text("15 min").waitForExistence(timeout: 5), "The page still shows the old amount")
    }

    func testMoreIsARequest() {
        choose("1 h")
        let ask = app.buttons["Ask Sam for 1 h a day"]
        XCTAssertTrue(ask.waitForExistence(timeout: 5) && ask.isEnabled, "More can't be asked for")
        XCTAssertTrue(text("request to Sam").exists, "More doesn't say it's a request")
        ask.tap()
        XCTAssertTrue(change.waitForExistence(timeout: 5), "The week stayed open")
        XCTAssertTrue(text("45 min").exists, "The amount changed before Sam approved")
    }
}
