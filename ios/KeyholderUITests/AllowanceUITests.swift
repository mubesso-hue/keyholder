import XCTest

/// Changing the daily allowance once locked: less is saved alone, more is a
/// request to the keyholder. Run in the simulator by the iOS build workflow
/// (`.github/workflows/ios.yml`, job "ui"), on the made-up story of the store
/// screenshots with 45 minutes a day: no account, nothing is sent.
final class AllowanceUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-StoreShot", "home", "-PageOpen", "allowance", "-ScreenTimeAllowed", "-PageAllowance", "45",
                               "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        XCTAssertTrue(plan.waitForExistence(timeout: 20), "The Daily allowance page didn't open")
        XCTAssertTrue(text("45 min").exists, "It doesn't say 45 minutes a day")
    }

    private var plan: XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Plan your allowance")).firstMatch
    }

    private func text(_ words: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch
    }

    /// Opens the week, then its list of amounts, and picks one.
    private func choose(_ amount: String) {
        plan.tap()
        let save = app.navigationBars.buttons["Save"]
        XCTAssertTrue(save.waitForExistence(timeout: 5), "The week didn't open")
        XCTAssertFalse(save.isEnabled, "Nothing changed yet, but it can be saved")
        // The row, below the choice of the same name ("Every day, Weekends, Each day").
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "45 min")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5), "No amount to change")
        row.tap()
        let choice = app.buttons[amount]
        XCTAssertTrue(choice.waitForExistence(timeout: 5), "\(amount) isn't offered")
        choice.tap()
    }

    func testLessIsSavedAlone() {
        choose("15 min")
        let save = app.navigationBars.buttons["Save"]
        XCTAssertTrue(save.waitForExistence(timeout: 5) && save.isEnabled, "Less can't be saved")
        XCTAssertFalse(text("request to Sam").exists, "Less says it's a request")
        save.tap()
        XCTAssertTrue(plan.waitForExistence(timeout: 5), "The week stayed open")
        XCTAssertTrue(text("15 min").waitForExistence(timeout: 5), "The page still shows the old amount")
    }

    func testMoreIsARequest() {
        choose("1 h")
        let ask = app.navigationBars.buttons["Ask"]
        XCTAssertTrue(ask.waitForExistence(timeout: 5) && ask.isEnabled, "More can't be asked for")
        XCTAssertTrue(text("request to Sam").exists, "More doesn't say it's a request")
        ask.tap()
        XCTAssertTrue(plan.waitForExistence(timeout: 5), "The week stayed open")
        XCTAssertTrue(text("45 min").exists, "The amount changed before Sam approved")
    }
}
