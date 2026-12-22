import XCTest

/// Going back by swiping right. Run in the simulator by the iOS build
/// workflow (`.github/workflows/ios.yml`, job "ui").
/// It uses the made-up story of the store screenshots (`-StoreShot key`):
/// Alex's page, on top of Keys in your hand, on top of home. No account and
/// no network.
final class BackSwipeUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-StoreShot", "key"]
        app.launch()
        XCTAssertTrue(endTheirBlock.waitForExistence(timeout: 20), "Alex's page didn't open")
    }

    /// Only on Alex's page.
    private var endTheirBlock: XCUIElement { app.buttons["End their block"] }
    /// Only on Keys in your hand.
    private var keysTitle: XCUIElement {
        app.staticTexts.containing(NSPredicate(format: "label CONTAINS[c] %@", "Keys in your")).firstMatch
    }

    /// From the middle of the screen, as Marc tried it.
    private func swipeRight(from x: CGFloat, distance: CGFloat = 0.45, velocity: XCUIGestureVelocity = .default) {
        let window = app.windows.firstMatch
        let start = window.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.55))
        let end = window.coordinate(withNormalizedOffset: CGVector(dx: x + distance, dy: 0.56))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: velocity, thenHoldForDuration: 0)
    }

    func testSwipeRightFromTheMiddleGoesBackOnePage() {
        swipeRight(from: 0.4)
        XCTAssertTrue(endTheirBlock.waitForNonExistence(timeout: 5), "Still on Alex's page")
        XCTAssertTrue(keysTitle.waitForExistence(timeout: 5), "Not on Keys in your hand")
    }

    func testQuickFlickFromTheMiddleGoesBack() {
        swipeRight(from: 0.3, distance: 0.3, velocity: .fast)
        XCTAssertTrue(endTheirBlock.waitForNonExistence(timeout: 5), "Still on Alex's page")
    }

    func testSwipeFromTheLeftEdgeStillGoesBack() {
        swipeRight(from: 0.01, distance: 0.7)
        XCTAssertTrue(endTheirBlock.waitForNonExistence(timeout: 5), "Still on Alex's page")
    }

    func testScrollingUpAndDownStaysOnThePage() {
        app.swipeUp()
        app.swipeDown()
        // A scroll that drifts a little to the right is still a scroll.
        let window = app.windows.firstMatch
        window.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.75))
            .press(forDuration: 0.05, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)))
        XCTAssertTrue(endTheirBlock.exists, "A scroll went back")
        XCTAssertFalse(keysTitle.exists, "A scroll went back")
    }

    func testSwipingLeftStaysOnThePage() {
        let window = app.windows.firstMatch
        window.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.55))
            .press(forDuration: 0.05, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.55)))
        XCTAssertTrue(endTheirBlock.exists, "Swiping left went back")
    }

    func testTwoSwipesGoBackToHome() {
        swipeRight(from: 0.4)
        XCTAssertTrue(keysTitle.waitForExistence(timeout: 5), "Not on Keys in your hand")
        swipeRight(from: 0.4)
        XCTAssertTrue(keysTitle.waitForNonExistence(timeout: 5), "Still on Keys in your hand")
    }
}
