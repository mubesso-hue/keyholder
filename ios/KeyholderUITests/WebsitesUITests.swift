import XCTest

/// Blocked websites: searching Keyholder's list and typing an address. Runs
/// on the made-up story of the store screenshots (`-StoreShot websites`),
/// where you are locked: nothing here adds a site, so no request is made.
/// The sheet opens straight away: the simulator has no Screen Time access,
/// so Settings hides its row.
final class WebsitesUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-StoreShot", "websites"]
        app.launch()
        XCTAssertTrue(field.waitForExistence(timeout: 20), "The websites sheet didn't open")
    }

    private var field: XCUIElement { app.textFields.firstMatch }

    /// Rows are buttons, so their words are in the button's label.
    private func button(containing text: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    private func label(_ text: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", text)).firstMatch
    }

    /// The card is one element, so its label holds both lines.
    func testWarningSaysWebsitesStayBlocked() {
        let card = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", "Blocked for the whole lock")).firstMatch
        XCTAssertTrue(card.exists, "No warning card")
        XCTAssertTrue(card.label.contains("not these websites"), "The warning doesn't say what stays blocked")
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
