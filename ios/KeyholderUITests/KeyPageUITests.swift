import XCTest

/// The page of someone whose key you hold: giving them time is one tap away,
/// and their daily allowance isn't yours to change. Run in the simulator by the
/// iOS build workflow (`.github/workflows/ios.yml`, job "ui"), on the made-up
/// story of the store screenshots: no account, nothing is sent.
final class KeyPageUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
    }

    private func open(_ page: [String] = []) {
        app = XCUIApplication()
        app.launchArguments = ["-StoreShot", "key", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"] + page
        app.launch()
        XCTAssertTrue(give.waitForExistence(timeout: 20), "No Give time button on the page")
    }

    private var give: XCUIElement { app.buttons["Give time"] }

    func testGiveTimeIsOnThePage() {
        open()
        XCTAssertTrue(app.staticTexts["None right now"].exists, "It doesn't say that no time is left")
        XCTAssertFalse(app.staticTexts["Daily allowance"].exists, "Their allowance is still on the page")
        XCTAssertFalse(app.buttons["Change"].exists, "Their allowance can still be changed")
        give.tap()
        XCTAssertTrue(app.buttons["30 min"].waitForExistence(timeout: 5), "Give time opens nothing")
        XCTAssertTrue(app.buttons["5 min"].exists, "5 minutes can't be given")
    }

    func testItSaysWhatIsLeft() {
        open(["-PageState", "given"])
        XCTAssertTrue(app.staticTexts["25 min left"].exists, "It doesn't say what's left")
    }
}
