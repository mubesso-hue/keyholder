import XCTest

/// Settings › Report a bug or suggest an idea. Run in the simulator by the iOS
/// build workflow (`.github/workflows/ios.yml`, job "ui"), on the made-up
/// story of the store screenshots (`-StoreShot home`): no account, and the
/// message goes nowhere.
final class FeedbackUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-StoreShot", "home"]
        app.launch()
        let settings = app.buttons["Settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 20), "Home didn't open")
        settings.tap()
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Report a bug or suggest an idea")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5), "No feedback row in Settings")
        for _ in 0..<6 where !row.isHittable { app.swipeUp() }
        row.tap()
        XCTAssertTrue(sendButton.waitForExistence(timeout: 5), "The feedback page didn't open")
    }

    private var sendButton: XCUIElement { app.buttons["Send"] }
    private var sentNote: XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Sent. Thank you")).firstMatch
    }

    func testSendStaysOffUntilSomethingIsWritten() {
        XCTAssertFalse(sendButton.isEnabled, "Send works with nothing written")
        let box = app.textViews.firstMatch
        box.tap()
        box.typeText("   ")
        XCTAssertFalse(sendButton.isEnabled, "Send works with only spaces")
        box.typeText("The shield stayed on.")
        XCTAssertTrue(sendButton.isEnabled, "Send stays off after writing")
    }

    func testSendingClearsTheBoxAndSaysThanks() {
        app.buttons["An idea"].tap()
        let box = app.textViews.firstMatch
        box.tap()
        box.typeText("A widget with today's time left.")
        sendButton.tap()
        XCTAssertTrue(sentNote.waitForExistence(timeout: 5), "No thank-you note")
        XCTAssertFalse(sendButton.isEnabled, "The box wasn't cleared")
    }

    func testSwipeRightFromTheMiddleGoesBackToSettings() {
        let window = app.windows.firstMatch
        window.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.3))
            .press(forDuration: 0.05, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.31)))
        XCTAssertTrue(sendButton.waitForNonExistence(timeout: 5), "Still on the feedback page")
        XCTAssertTrue(app.staticTexts["Settings"].waitForExistence(timeout: 5), "Not back on Settings")
    }
}
