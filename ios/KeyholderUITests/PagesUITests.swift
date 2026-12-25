import XCTest

/// Photographs every page, for a person to look at: words cut off, buttons
/// off the screen, French that doesn't fit. It checks nothing by itself, so it
/// only runs when asked (the "pages" job of .github/workflows/ios.yml, which
/// sets PAGES_LANG and PAGES_TEXT).
final class PagesUITests: XCTestCase {
    private let environment = ProcessInfo.processInfo.environment
    private var french: Bool { environment["PAGES_LANG"] == "fr" }

    override func setUpWithError() throws {
        try XCTSkipUnless(environment["PAGES_LANG"] != nil, "Only for the page check")
        continueAfterFailure = true
    }

    private func open(_ arguments: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = arguments + (french ? ["-AppleLanguages", "(fr)", "-AppleLocale", "fr_FR"]
                                                  : ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"])
        if let size = environment["PAGES_TEXT"], !size.isEmpty {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", size]
        }
        app.launch()
        // The page or sheet opens 0.6 s in; then it has to come to rest.
        Thread.sleep(forTimeInterval: 3)
        return app
    }

    private func picture(_ name: String) {
        let picture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        picture.name = "page-" + name
        picture.lifetime = .keepAlways
        add(picture)
    }

    /// Up by about half a screen, without the throw a swipe gives.
    private func scroll(_ app: XCUIApplication) {
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.78))
        let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.22))
        from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.2)
        Thread.sleep(forTimeInterval: 0.6)
    }

    private func shoot(_ name: String, _ arguments: [String], screens: Int = 1) {
        let app = open(arguments)
        for screen in 1...screens {
            if screen > 1 { scroll(app) }
            picture(screens == 1 ? name : "\(name)-\(screen)")
        }
    }

    private func button(_ app: XCUIApplication, _ english: String, _ inFrench: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", french ? inFrench : english)).firstMatch
    }

    func testHome() {
        shoot("home-locked", ["-StoreShot", "home"], screens: 2)
        shoot("home-focus", ["-StoreShot", "focusHome"])
        // `request` is the story without Alex asking for time.
        for state in ["nobody", "ready", "grace", "waiting", "refused", "open", "saved", "emergency", "plusEnded", "trial", "quiet", "offer"] {
            shoot("home-\(state)", ["-StoreShot", "request", "-PageState", state, "-PageOpen", "home"])
        }
        shoot("home-requests", ["-StoreShot", "home", "-PageState", "requests"], screens: 2)
    }

    func testPages() {
        shoot("keys", ["-StoreShot", "home", "-PageOpen", "keys"])
        shoot("key", ["-StoreShot", "key"], screens: 3)
        shoot("settings", ["-StoreShot", "home", "-PageOpen", "settings", "-ScreenTimeAllowed"], screens: 5)
        shoot("settings-ready", ["-StoreShot", "home", "-PageState", "nobody", "-PageOpen", "settings"], screens: 2)
        shoot("account", ["-StoreShot", "home", "-PageOpen", "account"], screens: 3)
        shoot("feedback", ["-StoreShot", "home", "-PageOpen", "feedback"], screens: 2)
    }

    func testSheets() {
        shoot("request", ["-StoreShot", "request"], screens: 2)
        shoot("decide", ["-StoreShot", "decide"], screens: 3)
        shoot("emergency", ["-StoreShot", "home", "-PageOpen", "breakGlass"])
        shoot("emergency-running", ["-StoreShot", "home", "-PageState", "emergency", "-PageOpen", "breakGlass"])
        shoot("emergency-plus", ["-StoreShot", "home", "-PageState", "plusEnded", "-PageOpen", "breakGlass"])
        shoot("invite", ["-StoreShot", "home", "-PageState", "nobody", "-PageOpen", "invite"], screens: 2)
        shoot("invite-code", ["-StoreShot", "home", "-PageState", "nobody", "-PageOpen", "accept"])
        shoot("edit-apps", ["-StoreShot", "home", "-PageOpen", "editApps", "-ScreenTimeAllowed"])
        shoot("allowance", ["-StoreShot", "home", "-PageOpen", "allowance", "-ScreenTimeAllowed"], screens: 3)
        shoot("focus", ["-StoreShot", "focus"], screens: 3)
        shoot("websites", ["-StoreShot", "websites"], screens: 3)
        shoot("paywall", ["-StoreShot", "paywall"], screens: 2)
    }

    /// Everything-except, as it needs no apps picked: the simulator has none.
    func testLocking() {
        shoot("lock-permission", ["-StoreShot", "home", "-PageState", "ready", "-PageOpen", "lock"])
        let app = open(["-StoreShot", "home", "-PageState", "ready", "-PageOpen", "lock", "-ScreenTimeAllowed"])
        picture("lock-1")
        button(app, "Everything except essentials", "Tout sauf l’essentiel").tap()
        picture("lock-1-except")
        button(app, "Choose what stays open", "Choisir ce qui reste ouvert").tap()
        Thread.sleep(forTimeInterval: 2)
        picture("lock-2")
        for step in 3...6 {
            button(app, "Next", "Suivant").tap()
            Thread.sleep(forTimeInterval: 1)
            picture("lock-\(step)")
            scroll(app)
            picture("lock-\(step)-end")
        }
    }

    func testTour() {
        let app = open(["-StoreShot", "home", "-PageOpen", "settings", "-ScreenTimeAllowed"])
        let again = button(app, "Show the tour again", "Revoir la visite guidée")
        for _ in 0..<8 where !again.isHittable { scroll(app) }
        again.tap()
        for step in 1...14 {
            Thread.sleep(forTimeInterval: 1.6)
            picture("tour-\(step)")
            let next = app.buttons[french ? "Suivant" : "Next"]
            guard next.exists else { break }
            next.tap()
        }
    }

    func testWelcome() {
        let app = open(["-hasSeenWelcome", "NO"])
        for beat in 1...9 {
            Thread.sleep(forTimeInterval: 4)
            picture("welcome-\(beat)")
            button(app, beat == 9 ? "Get started" : "Next", beat == 9 ? "Commencer" : "Suivant").tap()
        }
        // The argument above keeps the welcome on, whatever is tapped.
        shoot("sign-in", ["-hasSeenWelcome", "YES"])
    }
}
