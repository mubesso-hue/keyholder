import XCTest

/// Settings › Blocked websites: searching Keyholder's list and typing an
/// address. Runs on the made-up story of the store screenshots
/// (`-StoreShot home`), where you are locked: nothing here adds a site, so
/// no request is made.
final class WebsitesUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-StoreShot", "home"]
        app.launch()
        let settings = app.buttons["Settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 20), "Home didn't open")
        settings.tap()
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Blocked websites")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5), "No websites row in Settings")
        for _ in 0..<6 where !row.isHittable { app.swipeUp() }
        row.tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5), "The websites sheet didn't open")
    }

    private var field: XCUIElement { app.textFields.firstMatch }

    /// Rows are buttons, so their words are in the button's label.
    private func button(containing text: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    private func label(_ text: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", text)).firstMatch
    }

    func testPopularSitesShowBeforeTyping() {
        XCTAssertTrue(label("Popular").exists, "No popular sites")
        XCTAssertTrue(app.buttons["Instagram"].exists, "Instagram isn't a popular chip")
    }

    func testSearchFindsListedSites() {
        field.tap()
        field.typeText("insta")
        XCTAssertTrue(label("In Keyholder's list").waitForExistence(timeout: 3), "No results from the list")
        XCTAssertTrue(button(containing: "Instagram").exists, "Instagram not found")
        XCTAssertFalse(label("Popular").exists, "Popular still shown while searching")
    }

    func testAnAddressNotInTheListCanBeTyped() {
        field.tap()
        field.typeText("https://www.myforum.net/threads/1")
        XCTAssertTrue(label("Not in the list").waitForExistence(timeout: 3), "No row for a typed address")
        XCTAssertTrue(button(containing: "Block myforum.net").exists, "The address wasn't cleaned up")
    }
}
