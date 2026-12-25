import DeviceActivity
import FamilyControls
import Foundation
import ManagedSettings
import UserNotifications

/// The habit test (TestFlight only, off until it's turned on in Settings):
/// counts how long every app is used and says when one is becoming a habit.
///
/// Kept apart from locks on purpose. It has one Screen Time activity of its
/// own and its own folder in the App Group; it never shields anything, never
/// talks to the server, and reads and writes nothing in `SharedStore`. Taking
/// it out: revert its commit.
enum HabitWatch {
    static let activity = DeviceActivityName("habitTest")
    static let notificationCategory = "HABIT_TEST"

    struct Settings: Codable, Equatable {
        var on = false
        /// Also point out an app at its next mark today, to see how it works.
        var quick = true
        /// The apps being counted, by their place in `apps`.
        var watched: [Int] = []
        /// The minutes at which each is heard of.
        var marks: [Int] = []
        var events = 0
        var startedAt: Date?
    }

    // MARK: On and off

    /// Counts these apps every day from midnight, today included.
    static func start(_ selection: FamilyActivitySelection, now: Date = Date()) throws {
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

        let marks = HabitRules.marks(apps: watched.count)
        var events: [DeviceActivityEvent.Name: DeviceActivityEvent] = [:]
        // No apps in an event means all of them (Apple's documentation): the whole phone.
        for minutes in HabitRules.phoneMarks {
            events[.init(HabitRules.eventName(app: nil, minutes: minutes))] = event([], minutes)
        }
        for place in watched {
            for minutes in marks {
                events[.init(HabitRules.eventName(app: place, minutes: minutes))] = event([apps[place]], minutes)
            }
        }

        var settings = self.settings
        settings.on = true
        settings.watched = watched
        settings.marks = marks
        settings.events = events.count
        settings.startedAt = now
        save(settings, as: File.settings)

        let center = DeviceActivityCenter()
        if center.activities.contains(activity) { center.stopMonitoring([activity]) }
        // Written first: what was reached earlier today arrives straight away.
        append("\(Int(now.timeIntervalSince1970)) start \(watched.count) \(events.count) \(countsPast ? "past" : "fresh")",
               to: File.log(now))
        do {
            try center.startMonitoring(activity, during: DeviceActivitySchedule(
                intervalStart: DateComponents(hour: 0, minute: 0),
                intervalEnd: DateComponents(hour: 23, minute: 59),
                repeats: true
            ), events: events)
        } catch {
            settings.on = false
            save(settings, as: File.settings)
            append("\(Int(now.timeIntervalSince1970)) failed \(error)", to: File.log(now))
            throw error
        }
    }

    static func stop() {
        var settings = self.settings
        settings.on = false
        save(settings, as: File.settings)
        DeviceActivityCenter().stopMonitoring([activity])
    }

    /// Starts again a count that iOS dropped. Does nothing when the test is off.
    static func keepGoing() {
        guard settings.on, !DeviceActivityCenter().activities.contains(activity), let selection else { return }
        try? start(selection)
    }

    /// Stops, and forgets the apps and every number.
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

    /// Screen Time says an app reached a mark: written down, and if that makes
    /// it a habit, said in a notification. No name in it: iOS only shows that
    /// inside Keyholder.
    static func reached(_ name: String, now: Date = Date()) {
        let settings = self.settings
        guard settings.on, let event = HabitRules.event(name) else { return }
        append("\(Int(now.timeIntervalSince1970)) \(name)", to: File.log(now))

        guard let app = event.app else { return }
        let today = self.log(now)
        guard !today.isCatchingUp(at: now) else { return }
        let used = HabitRules.count(today.marks.filter { $0.app == app }, starts: today.starts,
                                    dayStart: Calendar.current.startOfDay(for: now))
        guard used.minutes >= event.minutes else { return }

        let told = self.told
        let day = dayName(now)
        if event.minutes >= HabitRules.habitMinutes,
           !told.contains(where: { $0.app == app && $0.habit }),
           let often = HabitRules.forming(days(now))[app] {
            tell(app, habit: true, day: day, title: "An app is becoming a habit",
                 body: "\(HabitRules.habitMinutes) minutes or more on \(often) of the last \(HabitRules.window) days. Tap to see which one.")
        } else if settings.quick,
                  !told.contains(where: { $0.app == app && $0.day == day }),
                  told.filter({ $0.day == day }).count < 5 {
            tell(app, habit: false, day: day, title: "Quick try: \(event.minutes) minutes in one app today",
                 body: "This is how a habit would be pointed out. Tap to see which app.")
        }
    }

    /// The day's count began or ended: only written down.
    static func note(_ what: String, now: Date = Date()) {
        guard settings.on else { return }
        append("\(Int(now.timeIntervalSince1970)) \(what)", to: File.log(now))
    }

    private static func tell(_ app: Int, habit: Bool, day: String, title: String, body: String) {
        append("\(day) \(app) \(habit ? "habit" : "quick")", to: File.told)
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.userInfo = ["category": notificationCategory]
        let sent = DispatchSemaphore(value: 0)
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: "habit.\(app).\(day)", content: content, trigger: nil)
        ) { _ in sent.signal() }
        // The extension can be put to sleep as soon as it returns.
        _ = sent.wait(timeout: .now() + 3)
    }

    // MARK: What's kept

    struct Told: Equatable {
        var day: String
        var app: Int
        /// The real rule; false for the quick try.
        var habit: Bool
    }

    private enum File {
        static let settings = "settings.json"
        static let apps = "apps.json"
        static let selection = "selection.json"
        static let told = "told.txt"
        static func log(_ date: Date) -> String { "log-\(dayName(date)).txt" }
    }

    static var settings: Settings { load(File.settings) ?? Settings() }
    /// Every app ever counted here. Opaque: only iOS can turn one into a name.
    static var apps: [ApplicationToken] { load(File.apps) ?? [] }
    static var selection: FamilyActivitySelection? { load(File.selection) }

    static func setQuick(_ quick: Bool) {
        var settings = self.settings
        settings.quick = quick
        save(settings, as: File.settings)
    }

    /// What was pointed out, oldest first.
    static var told: [Told] {
        text(File.told).split(separator: "\n").compactMap { line in
            let parts = line.split(separator: " ")
            guard parts.count == 3, let app = Int(parts[1]) else { return nil }
            return Told(day: String(parts[0]), app: app, habit: parts[2] == "habit")
        }
    }

    /// The last `HabitRules.window` days, today first.
    static func days(_ now: Date = Date()) -> [HabitDay] {
        (0..<HabitRules.window).compactMap { back in
            guard let date = Calendar.current.date(byAdding: .day, value: -back, to: now) else { return nil }
            return HabitRules.day(log(date), dayStart: Calendar.current.startOfDay(for: date))
        }
    }

    static func dayName(_ date: Date) -> String {
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    private static func log(_ date: Date) -> HabitLog { HabitLog(text: text(File.log(date))) }

    private static var folder: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: SharedConfig.appGroupID)?
            .appendingPathComponent("HabitTest", isDirectory: true)
    }

    private static func text(_ name: String) -> String {
        guard let folder else { return "" }
        return (try? String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8)) ?? ""
    }

    private static func load<Value: Decodable>(_ name: String) -> Value? {
        guard let folder, let data = try? Data(contentsOf: folder.appendingPathComponent(name)) else { return nil }
        return try? JSONDecoder().decode(Value.self, from: data)
    }

    private static func save<Value: Encodable>(_ value: Value, as name: String) {
        guard let folder, let data = try? JSONEncoder().encode(value) else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? data.write(to: folder.appendingPathComponent(name), options: .atomic)
    }

    /// Adds a line in one write, so alerts arriving together don't mix.
    private static func append(_ line: String, to name: String) {
        guard let folder else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = open(folder.appendingPathComponent(name).path, O_WRONLY | O_APPEND | O_CREAT, 0o644)
        guard file >= 0 else { return }
        defer { close(file) }
        let bytes = Array((line + "\n").utf8)
        _ = write(file, bytes, bytes.count)
    }
}
