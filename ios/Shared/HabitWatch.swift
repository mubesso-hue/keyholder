import DeviceActivity
import FamilyControls
import Foundation
import ManagedSettings
import UserNotifications

/// The habit test (TestFlight only, off until it's turned on in Settings):
/// counts how long apps are used, how often they're opened again and which are
/// used late, and says when one is becoming a habit (`HabitRules`).
///
/// Kept apart from locks on purpose. It has two Screen Time activities of its
/// own (Screen Time allows an app 20; locks use 18 at most) and its own folder
/// in the App Group; it never shields anything, never talks to the server, and
/// reads and writes nothing in `SharedStore`. Taking it out: revert its commits.
enum HabitWatch {
    /// The whole day, from midnight.
    static let activity = DeviceActivityName("habitTest")
    /// From 22:00 to 5:00.
    static let night = DeviceActivityName("habitNight")
    static let notificationCategory = "HABIT_TEST"
    /// In a notification: which app it's about, by its place in `apps`.
    static let notificationApp = "habitApp"

    /// Bumped when what Screen Time is asked for changes, so a count already
    /// running on the phone is started again. 1: build 31.
    static let version = 2

    struct Settings: Codable, Equatable {
        var on = false
        /// The apps being counted, by their place in `apps`.
        var watched: [Int] = []
        /// The minutes at which most apps are heard of…
        var coarse: [Int] = []
        /// …the ones counted every minute instead…
        var close: [Int] = []
        /// …and the ones counted at night too.
        var night: [Int] = []
        /// How many alerts were set, for the day and for the night.
        var events = 0
        var startedAt: Date?
        var version = 1
        /// The day `close` and `night` were last chosen.
        var planned: String?
        /// Why iOS refused to count the nights, if it did.
        var nightFailure: String?

        init() {}

        var plan: HabitPlan { HabitPlan(watched: Set(watched), coarse: coarse, close: Set(close)) }

        /// Build 31 wrote fewer of these.
        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            on = try values.decodeIfPresent(Bool.self, forKey: .on) ?? false
            watched = try values.decodeIfPresent([Int].self, forKey: .watched) ?? []
            coarse = try values.decodeIfPresent([Int].self, forKey: .coarse) ?? []
            close = try values.decodeIfPresent([Int].self, forKey: .close) ?? []
            night = try values.decodeIfPresent([Int].self, forKey: .night) ?? []
            events = try values.decodeIfPresent(Int.self, forKey: .events) ?? 0
            startedAt = try values.decodeIfPresent(Date.self, forKey: .startedAt)
            version = try values.decodeIfPresent(Int.self, forKey: .version) ?? 1
            planned = try values.decodeIfPresent(String.self, forKey: .planned)
            nightFailure = try values.decodeIfPresent(String.self, forKey: .nightFailure)
        }
    }

    /// Starting comes from a button and from the app becoming active.
    private static let starting = NSRecursiveLock()

    // MARK: On and off

    /// Counts these apps every day from midnight, today included.
    static func start(_ selection: FamilyActivitySelection, now: Date = Date()) throws {
        try starting.withLock { try startCounting(selection, now: now) }
    }

    private static func startCounting(_ selection: FamilyActivitySelection, now: Date) throws {
        // An app keeps its place for good, so earlier days still read right.
        var apps = self.apps
        let places = Dictionary(apps.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        var watched: [Int] = []
        for token in selection.applicationTokens {
            if let place = places[token] {
                watched.append(place)
            } else {
                apps.append(token)
                watched.append(apps.count - 1)
            }
        }
        watched.sort()
        save(apps, as: File.apps)
        save(selection, as: File.selection)

        var settings = Settings()
        settings.on = true
        settings.watched = watched
        settings.coarse = HabitRules.room(apps: watched.count).coarse
        (settings.close, settings.night) = nearest(watched, now: now)
        settings.startedAt = now
        settings.version = version
        settings.planned = dayName(now)
        let plan = settings.plan

        var events: [DeviceActivityEvent.Name: DeviceActivityEvent] = [:]
        // No apps in an event means all of them (Apple's documentation): the whole phone.
        for minutes in HabitRules.phoneMarks {
            events[.init(HabitRules.eventName(app: nil, minutes: minutes))] = event([], minutes)
        }
        var lateEvents: [DeviceActivityEvent.Name: DeviceActivityEvent] = [:]
        for place in watched {
            for minutes in plan.marks(place) {
                events[.init(HabitRules.eventName(app: place, minutes: minutes))] = event([apps[place]], minutes)
            }
        }
        for place in settings.night {
            lateEvents[.init(HabitRules.lateEventName(app: place))] = event([apps[place]], HabitRules.lateMinutes)
        }
        settings.events = events.count + lateEvents.count
        save(settings, as: File.settings)

        let center = DeviceActivityCenter()
        let running = [activity, night].filter { center.activities.contains($0) }
        if !running.isEmpty { center.stopMonitoring(running) }
        // Written first: what was reached earlier today arrives straight away.
        write("start \(watched.count) \(events.count) \(countsPast ? "past" : "fresh")", now)
        write("plan \(plan.line)", now)
        do {
            try center.startMonitoring(activity, during: DeviceActivitySchedule(
                intervalStart: DateComponents(hour: 0, minute: 0),
                intervalEnd: DateComponents(hour: 23, minute: 59),
                repeats: true
            ), events: events)
        } catch {
            settings.on = false
            save(settings, as: File.settings)
            write("failed \(error)", now)
            throw error
        }
        // Without the nights the rest still counts.
        append("\(Int(now.timeIntervalSince1970)) late \(countsPast ? "past" : "fresh")", to: File.log(evening(now)))
        do {
            try center.startMonitoring(night, during: DeviceActivitySchedule(
                intervalStart: DateComponents(hour: HabitRules.lateFrom, minute: 0),
                intervalEnd: DateComponents(hour: HabitRules.lateUntil, minute: 0),
                repeats: true
            ), events: lateEvents)
        } catch {
            settings.nightFailure = "\(error)"
            settings.events = events.count
            save(settings, as: File.settings)
            write("failed-night \(error)", now)
        }
    }

    static func stop() {
        var settings = self.settings
        settings.on = false
        save(settings, as: File.settings)
        DeviceActivityCenter().stopMonitoring([activity, night])
        forgetMessages()
    }

    /// When the app opens: starts again a count that iOS dropped or an earlier
    /// build began, and once a day chooses again which apps to count closely.
    /// Does nothing when the test is off.
    static func keepGoing(now: Date = Date()) {
        starting.withLock {
            var settings = self.settings
            guard settings.on, !isSample, let selection else { return }
            think(now)
            let running = DeviceActivityCenter().activities
            var again = !running.contains(activity) || settings.version != version
            if !again, settings.planned != dayName(now) {
                let (close, night) = nearest(settings.watched, now: now)
                // Before iOS 17.4 starting again forgets the day so far.
                let harmless = countsPast || settings.close.isEmpty || Calendar.current.component(.hour, from: now) < 9
                again = harmless && (close != settings.close || night != settings.night || !running.contains(Self.night))
                settings.planned = dayName(now)
                save(settings, as: File.settings)
            }
            if again { try? startCounting(selection, now: now) }
        }
    }

    /// The apps to count every minute, and those to count at night too: the
    /// most used lately, as many as there's room for. The ones marked useful
    /// are never mentioned, so they come last.
    private static func nearest(_ watched: [Int], now: Date) -> (close: [Int], night: [Int]) {
        let answers = self.answers
        let used = HabitRules.nearest(days(now, HabitRules.window + 1), among: Set(watched.filter { !answers.isUseful($0) }))
        let others = watched.filter { !used.contains($0) && !answers.isUseful($0) } + watched.filter(answers.isUseful)
        return (used.prefix(HabitRules.room(apps: watched.count).close).sorted(),
                (used + others).prefix(HabitRules.maxNight).sorted())
    }

    /// Stops, and forgets the apps, the answers and every number.
    static func deleteEverything() {
        stop()
        if let folder { try? FileManager.default.removeItem(at: folder) }
    }

    private static func event(_ apps: Set<ApplicationToken>, _ minutes: Int) -> DeviceActivityEvent {
        let threshold = DateComponents(minute: minutes)
        if #available(iOS 17.4, *) {
            return DeviceActivityEvent(applications: apps, threshold: threshold, includesPastActivity: true)
        }
        return DeviceActivityEvent(applications: apps, threshold: threshold)
    }

    /// Whether time from before the start counts (iOS 17.4 and later).
    private static var countsPast: Bool {
        if #available(iOS 17.4, *) { return true }
        return false
    }

    // MARK: In the monitor extension

    /// The habit test's activities; the extension hands them over before any
    /// of the lock's code runs.
    static func owns(_ name: DeviceActivityName) -> Bool { name == activity || name == night }

    static func began(_ name: DeviceActivityName, now: Date = Date()) {
        let settings = self.settings
        guard settings.on, name == activity else { return }
        write("began", now)
        // So a day says by itself what was counted. (Not yet known in build 31.)
        if !settings.coarse.isEmpty { write("plan \(settings.plan.line)", now) }
    }

    /// At 5:00 the night is over: the moment to think.
    static func ended(_ name: DeviceActivityName, now: Date = Date()) {
        guard settings.on, name == night else { return }
        think(now)
    }

    /// Screen Time says an app reached a mark: one line, and nothing else.
    static func reached(_ name: String, now: Date = Date()) {
        guard settings.on else { return }
        let day = HabitRules.lateEvent(name) == nil ? now : evening(now)
        append("\(Int(now.timeIntervalSince1970)) \(name)", to: File.log(day))
    }

    // MARK: Once a day

    /// Looks at the full days so far, and if an app is becoming a habit sets
    /// one message for early this evening. At most one a week.
    static func think(_ now: Date = Date()) {
        // The day begins when the night ends. (Screen Time can be a bit early.)
        let morning = now.addingTimeInterval(-TimeInterval(HabitRules.lateUntil * 3600 - 600))
        let today = dayName(morning)
        guard text(File.thought) != today else { return }
        replace(File.thought, with: today)

        let calendar = Calendar.current
        let told = self.told
        if let last = told.last(where: \.habit)?.day, let weekAgo = calendar.date(byAdding: .day, value: -HabitRules.window, to: morning),
           last > dayName(weekAgo) { return }
        let answers = self.answers
        guard let verdict = strongest(verdicts(morning).filter { $0.isHabit && !answers.isQuiet($0.app, at: now) }) else { return }

        guard var at = calendar.date(bySettingHour: 18, minute: 30, second: 0, of: now) else { return }
        if at <= now { at = calendar.date(byAdding: .day, value: 1, to: at) ?? at }
        let day = dayName(at)
        append("\(day) \(verdict.app) habit", to: File.told)
        send("habit.\(verdict.app).\(day)", app: verdict.app, title: "One app is turning into a habit",
             body: HabitRules.message(verdict),
             trigger: UNCalendarNotificationTrigger(
                dateMatching: calendar.dateComponents([.year, .month, .day, .hour, .minute], from: at), repeats: false))
    }

    private static func strongest(_ verdicts: [HabitVerdict]) -> HabitVerdict? {
        verdicts.max { ($0.signs.count, $0.regularDays, $1.app) < ($1.signs.count, $1.regularDays, $0.app) }
    }

    /// For the test: a message now, about the app nearest to a habit. False
    /// when nothing has been counted yet.
    static func sendExample(now: Date = Date()) -> Bool {
        let answers = self.answers
        let known = verdicts(now).filter { !answers.isUseful($0.app) }
        var app = strongest(known)?.app
        if app == nil {
            app = HabitRules.nearest(days(now, 1), among: Set(settings.watched.filter { !answers.isUseful($0) })).first
        }
        guard let app else { return false }
        let verdict = known.first { $0.app == app }
        let reasons = verdict?.signs.isEmpty == false ? verdict.map(HabitRules.message) : nil
        send("habit.example", app: app, title: "Example: one app is turning into a habit",
             body: reasons ?? "This is where the reasons would be. Tap to see which one.",
             trigger: UNTimeIntervalNotificationTrigger(timeInterval: 5, repeats: false))
        return true
    }

    /// No app name in it: iOS only shows that inside Keyholder.
    private static func send(_ id: String, app: Int, title: String, body: String, trigger: UNNotificationTrigger) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.userInfo = ["category": notificationCategory, notificationApp: app]
        let sent = DispatchSemaphore(value: 0)
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: id, content: content, trigger: trigger)
        ) { _ in sent.signal() }
        // The extension can be put to sleep as soon as it returns.
        _ = sent.wait(timeout: .now() + 3)
    }

    /// Takes back messages that haven't been shown yet.
    private static func forgetMessages(about app: Int? = nil) {
        let ids = told.filter { $0.habit && (app == nil || $0.app == app) }.map { "habit.\($0.app).\($0.day)" }
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ids + (app == nil ? ["habit.example"] : []))
    }

    // MARK: Answers

    enum Answer: String {
        /// "Yes, add it to my lock". In the test it's only written down.
        case less
        /// "No, this one's useful": never mentioned again.
        case useful
        /// "Not now". Twice, and the app is left alone for a month.
        case later
        /// "Undo" on a useful app.
        case undo
    }

    struct Answers: Equatable {
        fileprivate(set) var all: [(at: Date, app: Int, answer: Answer)] = []

        static func == (a: Answers, b: Answers) -> Bool {
            a.all.count == b.all.count && zip(a.all, b.all).allSatisfy { $0.at == $1.at && $0.app == $1.app && $0.answer == $1.answer }
        }

        func last(_ app: Int) -> Answer? { all.last { $0.app == app }?.answer }
        func isUseful(_ app: Int) -> Bool { last(app) == .useful }
        var useful: [Int] { Set(all.map(\.app)).filter(isUseful).sorted() }

        /// Not to be mentioned now.
        func isQuiet(_ app: Int, at now: Date) -> Bool {
            let mine = all.filter { $0.app == app }
            guard let last = mine.last else { return false }
            let month = now.timeIntervalSince(last.at) < 30 * 86_400
            switch last.answer {
            case .useful: return true
            case .undo: return false
            case .less: return month
            case .later: return month && mine.suffix(2).filter { $0.answer == .later }.count == 2
            }
        }
    }

    static func answer(_ answer: Answer, _ app: Int, now: Date = Date()) {
        append("\(Int(now.timeIntervalSince1970)) \(app) \(answer.rawValue)", to: File.answers)
        if answer != .undo { forgetMessages(about: app) }
    }

    static var answers: Answers {
        var answers = Answers()
        for line in text(File.answers).split(separator: "\n") {
            let parts = line.split(separator: " ")
            guard parts.count == 3, let seconds = TimeInterval(parts[0]), let app = Int(parts[1]),
                  let answer = Answer(rawValue: String(parts[2])) else { continue }
            answers.all.append((Date(timeIntervalSince1970: seconds), app, answer))
        }
        return answers
    }

    /// The app tells the test when the current lock started, for "rising after
    /// a lock". Only read, never acted on.
    static func noteLock(_ startedAt: Date?) {
        guard settings.on, let startedAt else { return }
        let word = "\(Int(startedAt.timeIntervalSince1970))"
        if text(File.lock) != word { replace(File.lock, with: word) }
    }

    static var lockedAt: Date? { TimeInterval(text(File.lock)).map(Date.init(timeIntervalSince1970:)) }

    // MARK: What's kept

    struct Told: Equatable {
        var day: String
        var app: Int
        /// False for build 31's quick try.
        var habit: Bool
    }

    private enum File {
        static let settings = "settings.json"
        static let apps = "apps.json"
        static let selection = "selection.json"
        static let told = "told.txt"
        static let answers = "answers.txt"
        static let thought = "thought.txt"
        static let lock = "lock.txt"
        static func log(_ date: Date) -> String { "log-\(dayName(date)).txt" }
    }

    static var settings: Settings { load(File.settings) ?? Settings() }
    /// Every app ever counted here. Opaque: only iOS can turn one into a name.
    static var apps: [ApplicationToken] { load(File.apps) ?? [] }
    static var selection: FamilyActivitySelection? { load(File.selection) }

    /// The messages sent or set for this evening, oldest first.
    static var told: [Told] {
        text(File.told).split(separator: "\n").compactMap { line in
            let parts = line.split(separator: " ")
            guard parts.count == 3, let app = Int(parts[1]) else { return nil }
            return Told(day: String(parts[0]), app: app, habit: parts[2] == "habit")
        }
    }

    /// The last `count` days, today first.
    static func days(_ now: Date = Date(), _ count: Int = HabitRules.window) -> [HabitDay] {
        var days: [HabitDay] = []
        var plan: HabitPlan?
        // Oldest first: what was counted is only written when it changes.
        for back in (0..<max(count, HabitRules.history + 1)).reversed() {
            guard let date = Calendar.current.date(byAdding: .day, value: -back, to: now) else { continue }
            // A file at a time: iOS gives the monitor extension very little memory.
            let log = autoreleasepool { self.log(date) }
            plan = log.plan ?? plan
            guard back < count else { continue }
            days.append(HabitRules.day(log, dayStart: Calendar.current.startOfDay(for: date), carrying: plan))
        }
        return days.reversed()
    }

    /// What the full days before this one say about each app.
    static func verdicts(_ now: Date = Date()) -> [HabitVerdict] {
        HabitRules.judge(fullDays(now), lockedDaysAgo: lockedDaysAgo(now))
    }

    static func fullDays(_ now: Date = Date()) -> [HabitDay] { Array(days(now, HabitRules.history + 1).dropFirst()) }

    static func lockedDaysAgo(_ now: Date = Date()) -> Int? {
        guard let lockedAt else { return nil }
        let calendar = Calendar.current
        return calendar.dateComponents([.day], from: calendar.startOfDay(for: lockedAt), to: calendar.startOfDay(for: now)).day
    }

    static func dayName(_ date: Date) -> String {
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// A night belongs to the day it began on. (An hour's margin after 5:00.)
    private static func evening(_ date: Date) -> Date {
        date.addingTimeInterval(-TimeInterval((HabitRules.lateUntil + 1) * 3600))
    }

    private static func log(_ date: Date) -> HabitLog { HabitLog(text: text(File.log(date))) }

    static var folder: URL? {
        #if DEBUG
        if let sample { return sample }
        #endif
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: SharedConfig.appGroupID)?
            .appendingPathComponent("HabitTest", isDirectory: true)
    }

    #if DEBUG
    /// Made-up numbers somewhere else, for the UI tests (`HabitSample`).
    nonisolated(unsafe) static var sample: URL?
    static var isSample: Bool { sample != nil }
    #else
    static var isSample: Bool { false }
    #endif

    private static func text(_ name: String) -> String {
        guard let folder else { return "" }
        return (try? String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8)) ?? ""
    }

    private static func load<Value: Decodable>(_ name: String) -> Value? {
        guard let folder, let data = try? Data(contentsOf: folder.appendingPathComponent(name)) else { return nil }
        return try? JSONDecoder().decode(Value.self, from: data)
    }

    private static func save<Value: Encodable>(_ value: Value, as name: String) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        replace(name, with: data)
    }

    private static func replace(_ name: String, with text: String) { replace(name, with: Data(text.utf8)) }

    private static func replace(_ name: String, with data: Data) {
        guard let folder else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? data.write(to: folder.appendingPathComponent(name), options: .atomic)
    }

    private static func write(_ what: String, _ now: Date) {
        append("\(Int(now.timeIntervalSince1970)) \(what)", to: File.log(now))
    }

    /// Adds a line in one write, so alerts arriving together don't mix.
    private static func append(_ line: String, to name: String) {
        guard let folder else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = open(folder.appendingPathComponent(name).path, O_WRONLY | O_APPEND | O_CREAT, 0o644)
        guard file >= 0 else { return }
        defer { close(file) }
        let bytes = Array((line + "\n").utf8)
        _ = Foundation.write(file, bytes, bytes.count)
    }
}
