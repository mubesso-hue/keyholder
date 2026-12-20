import XCTest

/// TEMPORARY, on a throwaway branch only: opens the app the way a new person
/// would and goes through the welcome with Next, while the workflow
/// (`.github/workflows/welcome-recording.yml`) records the simulator's screen.
///
/// The build machine draws everything for the first time slowly, so the test
/// goes through the welcome once to warm up, returns to it with "How it
/// works" on the sign-up screen, and the second time through is the one kept.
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
        XCTAssertTrue(next.waitForExistence(timeout: 60), "The welcome didn't open")
        let nextFrame = next.frame
        mark("next at \(Int(nextFrame.midX)),\(Int(nextFrame.midY))")

        // The welcome never stops moving, so taps go to the screen itself:
        // nothing waits for the app to hold still.
        let screen = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        func point(_ frame: CGRect) -> XCUICoordinate {
            screen.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: frame.midX, dy: frame.midY))
        }
        let nextPoint = point(nextFrame)

        // Once through to warm up: every scene plays to its end.
        Thread.sleep(forTimeInterval: 1)
        for beat in 1..<lengths.count {
            nextPoint.tap()
            Thread.sleep(forTimeInterval: flight + lengths[beat])
        }
        nextPoint.tap()
        mark("warm-up done")

        // Back to the start, from the sign-up screen.
        let how = app.buttons["How it works"]
        XCTAssertTrue(how.waitForExistence(timeout: 30), "The sign-up screen didn't open")
        let howFrame = how.frame
        let howPoint = point(howFrame)
        mark("how at \(Int(howFrame.midX)),\(Int(howFrame.midY))")
        Thread.sleep(forTimeInterval: 4)
        mark("tapping How it works")
        howPoint.tap()
        mark("welcome restarted")

        // The take that is kept.
        Thread.sleep(forTimeInterval: lengths[0] + reading + 1.2)
        for beat in 1..<lengths.count {
            mark("tapping Next on beat \(beat)")
            nextPoint.tap()
            mark("tapped Next, flying to beat \(beat + 1)")
            Thread.sleep(forTimeInterval: flight + lengths[beat] + reading)
        }
        mark("tapping Get started")
        nextPoint.tap()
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
