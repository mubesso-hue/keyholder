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

    /// Switching keyholders, for all three people.
    func testSwitch() {
        for state in ["switchAsked", "switchYes", "switchHandedBack", "switchSent", "switchNo", "switchSilent",
                      "switchLastDay", "switchSentBack", "switchRanOut", "switchReleased",
                      "switchDone", "switchDoneOpen", "switchReady"] {
            shoot("home-\(state)", ["-StoreShot", "request", "-PageState", state, "-PageOpen", "home"])
        }
        shoot("home-switchAsks", ["-StoreShot", "request", "-PageState", "switchAsks", "-PageOpen", "home"])
        shoot("key-switchLeaves", ["-StoreShot", "key", "-PageState", "switchLeaves"], screens: 3)
        shoot("key-switchLeavesBack", ["-StoreShot", "key", "-PageState", "switchLeavesBack"])

        let app = open(["-StoreShot", "home", "-PageOpen", "switch"])
        picture("switch-1")
        // By its second sentence: the home page behind has an emergency button too.
        button(app, "can't refuse", "ne peut pas refuser").tap()
        Thread.sleep(forTimeInterval: 0.6)
        picture("switch-2-emergency")
        button(app, "Continue", "Continuer").tap()
        Thread.sleep(forTimeInterval: 2.5)
        picture("switch-3-emergency")

        shoot("key-handBack", ["-StoreShot", "key"], screens: 3)

        shoot("switch-ready", ["-StoreShot", "home", "-PageState", "ready", "-PageOpen", "switch"])
        shoot("switch-send", ["-StoreShot", "home", "-PageState", "switchSent", "-PageOpen", "switchInvite"], screens: 2)
        shoot("switch-invited", ["-StoreShot", "home", "-PageOpen", "invited"])
        shoot("switch-settings", ["-StoreShot", "home", "-PageState", "switchYes", "-PageOpen", "settings", "-ScreenTimeAllowed"], screens: 3)
    }

    /// A keyholder whose name is too long for the buttons, then the longest one allowed.
    func testLongNames() {
        for (size, name) in [("long", "Grand-mère Marie ❤️"), ("longest", "Marie-Antoinette de la Tour Auvergne ❤️")] {
            let holder = ["-PageHolder", name]
            shoot("\(size)-home", ["-StoreShot", "request", "-PageOpen", "home"] + holder)
            for state in ["saved", "waiting", "refused", "switchAsked", "switchHandedBack"] {
                shoot("\(size)-home-\(state)", ["-StoreShot", "request", "-PageState", state, "-PageOpen", "home"] + holder)
            }
            shoot("\(size)-switch", ["-StoreShot", "home", "-PageOpen", "switch"] + holder)
            shoot("\(size)-request", ["-StoreShot", "request"] + holder)
            shoot("\(size)-allowance", ["-StoreShot", "home", "-PageOpen", "allowance", "-ScreenTimeAllowed"] + holder)

            let app = open(["-StoreShot", "websites"] + holder)
            // The blocked websites are under the popular ones.
            scroll(app)
            scroll(app)
            picture("\(size)-websites")
            // The home page behind the sheet has a button to ask too.
            let asks = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", french ? "Demander" : "Ask"))
            asks.allElementsBoundByIndex.first { $0.isHittable }?.tap()
            Thread.sleep(forTimeInterval: 1)
            picture("\(size)-websites-ask")
        }
    }

    /// "Your time": the week it opens on, the last whole week, a day and a
    /// month, from the line at the bottom of the home screen.
    func testStatistics() {
        let app = open(["-StoreShot", "request", "-PageOpen", "home"])
        let status = button(app, "Locked", "Verrouill")
        if status.exists { status.tap() } else { XCTFail("No status line to tap") }
        Thread.sleep(forTimeInterval: 1.5)
        func both(_ name: String, screens: Int = 2) {
            picture(name)
            for screen in 2...screens {
                scroll(app)
                picture("\(name)-\(screen)")
            }
            for _ in 2...screens { app.swipeDown(velocity: .fast) }
            Thread.sleep(forTimeInterval: 1)
        }
        both("statistics-week", screens: 3)
        let earlier = button(app, "Earlier", "Avant")
        earlier.tap()
        Thread.sleep(forTimeInterval: 1)
        both("statistics-lastweek", screens: 4)
        button(app, "Day", "Jour").tap()
        Thread.sleep(forTimeInterval: 1)
        both("statistics-day")
        button(app, "Month", "Mois").tap()
        Thread.sleep(forTimeInterval: 1)
        both("statistics-month", screens: 3)
        // A lot of screen time: whole days instead of a share of the hours awake.
        let heavy = open(["-StoreShot", "home", "-PageOpen", "statistics", "-PageHeavy"])
        for (period, tap) in [("lastweek", ("Earlier", "Avant")), ("month", ("Month", "Mois"))] {
            button(heavy, tap.0, tap.1).tap()
            Thread.sleep(forTimeInterval: 1)
            scroll(heavy)
            // The month's calendar, with all four colours.
            if period == "month" { picture("statistics-heavy-calendar") }
            scroll(heavy)
            picture("statistics-heavy-\(period)")
            for _ in 1...2 { heavy.swipeDown(velocity: .fast) }
            Thread.sleep(forTimeInterval: 1)
        }
        shoot("statistics-longest", ["-StoreShot", "home", "-PageOpen", "statistics", "-PageHolder", "Marie-Antoinette de la Tour Auvergne ❤️"])
    }

    func testPages() {
        shoot("keys", ["-StoreShot", "home", "-PageOpen", "keys"])
        shoot("key", ["-StoreShot", "key"], screens: 3)
        shoot("key-given", ["-StoreShot", "key", "-PageState", "given"])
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

    /// Changing the daily allowance: what a smaller and a bigger one say.
    func testAllowance() {
        let app = open(["-StoreShot", "home", "-ScreenTimeAllowed", "-PageAllowance", "45"])
        picture("allowance-home")
        // The allowance on the home screen opens its page.
        button(app, "Daily allowance: ", "Quota quotidien").tap()
        Thread.sleep(forTimeInterval: 1.5)
        picture("allowance-set")
        button(app, "Change your allowance", "Modifier votre quota").tap()
        Thread.sleep(forTimeInterval: 1)
        picture("allowance-plan")
        // The row is found by its amount: "Each day" is also the name of a tab
        // above it. The home screen behind says its amount too.
        for (name, now, amount) in [("less", "45 min", "15 min"), ("more", "15 min", "1 h")] {
            app.buttons.matching(NSPredicate(format: "label CONTAINS %@ AND NOT label CONTAINS[c] 'allowance' AND NOT label CONTAINS[c] 'quota'", now))
                .firstMatch.tap()
            Thread.sleep(forTimeInterval: 1)
            if name == "less" { picture("allowance-amounts") }
            app.buttons[amount].tap()
            Thread.sleep(forTimeInterval: 1)
            picture("allowance-\(name)")
        }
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

    /// The widgets' own views, in every state (`WidgetBoard`).
    func testWidgets() {
        for page in ["small", "medium", "states", "streak", "lock"] {
            shoot("widgets-\(page)", ["-WidgetBoard", page])
        }
    }

    /// The real thing: both widgets from iOS's gallery, onto the Home Screen.
    /// It shows that the extension starts and has its fonts. Pictures only, as
    /// Apple's own screens change: wherever it stops, the last one shows why.
    func testWidgetsOnTheHomeScreen() {
        _ = open(["-hasSeenWelcome", "YES"])
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 2)
        let board = XCUIApplication(bundleIdentifier: "com.apple.springboard")

        func tap(_ names: [String], in query: XCUIElementQuery, wait: TimeInterval = 5) -> Bool {
            let found = query.matching(NSPredicate(format: "label IN %@", names)).firstMatch
            guard found.waitForExistence(timeout: wait) else { return false }
            found.tap()
            Thread.sleep(forTimeInterval: 1.5)
            return true
        }

        // Hold an empty part of the Home Screen until the icons shake.
        board.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.72)).press(forDuration: 2.5)
        Thread.sleep(forTimeInterval: 1.5)
        picture("widget-1-editing")
        // "Edit", then "Add Widget" from iOS 18; a plus before.
        if tap(["Edit", "Modifier"], in: board.buttons) { picture("widget-2-menu") }
        guard tap(["Add Widget", "Ajouter un widget", "Ajouter widget"], in: board.buttons) else {
            return picture("widget-stopped")
        }
        let search = board.searchFields.firstMatch
        guard search.waitForExistence(timeout: 8) else { return picture("widget-stopped") }
        search.tap()
        search.typeText("Keyholder")
        Thread.sleep(forTimeInterval: 3)
        picture("widget-3-search")
        let ours = board.cells.matching(NSPredicate(format: "label CONTAINS 'Keyholder'")).firstMatch
        let row = ours.exists ? ours : board.staticTexts["Keyholder"].firstMatch
        guard row.waitForExistence(timeout: 5) else { return picture("widget-stopped") }
        row.tap()
        // Each size of each widget is a page: photograph them all, then add the first.
        for page in 1...4 {
            Thread.sleep(forTimeInterval: 2.5)
            picture("widget-4-gallery-\(page)")
            board.swipeLeft()
        }
        for _ in 1...4 { board.swipeRight() }
        let add = board.buttons.matching(NSPredicate(format: "label CONTAINS 'Add Widget' OR label CONTAINS 'Ajouter'")).firstMatch
        guard add.waitForExistence(timeout: 5) else { return picture("widget-stopped") }
        add.tap()
        Thread.sleep(forTimeInterval: 3)
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 4)
        picture("widget-5-home")
    }
}
