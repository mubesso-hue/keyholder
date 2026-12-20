import XCTest

/// TEMPORARY, on a throwaway branch only: opens the app the way a new person
/// would and goes through the welcome with Next, while the workflow
/// (`.github/workflows/welcome-recording.yml`) records the simulator's screen.
final class WelcomeRecordingUITests: XCTestCase {
    /// Seconds each scene takes to play, as in `WelcomeBeat.all`.
    private let lengths: [Double] = [2.6, 2.2, 3.2, 2.4, 2.5, 2.3, 3.9, 3.5, 1.8]
    /// The flight from one beat to the next.
    private let flight = 1.4
    /// A moment to read after the scene has played.
    private let reading = 1.3

    func testWalkThroughTheWelcome() {
        continueAfterFailure = true
        let app = XCUIApplication()
        app.launch()
        mark("launched")

        let next = app.buttons.matching(NSPredicate(format: "label BEGINSWITH[c] %@", "Next")).firstMatch
        XCTAssertTrue(next.waitForExistence(timeout: 40), "The welcome didn't open")
        let frame = next.frame
        mark("next at \(Int(frame.midX)),\(Int(frame.midY))")

        // The welcome never stops moving, so taps go to the screen itself:
        // nothing waits for the app to hold still.
        let screen = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let button = screen.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: frame.midX, dy: frame.midY))

        // The first scene has been playing since launch.
        Thread.sleep(forTimeInterval: 2.5)
        for beat in 1..<lengths.count {
            button.tap()
            mark("tapped Next, flying to beat \(beat + 1)")
            Thread.sleep(forTimeInterval: flight + lengths[beat] + reading)
        }
        button.tap()
        mark("tapped Get started")
        Thread.sleep(forTimeInterval: 5)
        mark("done")
    }

    private func mark(_ what: String) {
        let line = String(format: "WELCOME_MARK %.3f %@", Date().timeIntervalSince1970, what)
        print(line)
        XCTContext.runActivity(named: line) { _ in }
    }
}
