import Foundation

// The habit test (TestFlight only): the rules, without Screen Time in them so
// they can be tested. What Screen Time tells Keyholder is written to a log
// (`HabitWatch`); this reads that log back into minutes per app.

/// One day of what Screen Time said, one line each: "1798185600 habit.a12.20".
struct HabitLog {
    /// "This app (nil: the whole phone) has now been used for `minutes` today."
    struct Mark: Equatable {
        var at: Date
        var app: Int?
        var minutes: Int
    }

    /// When counting started. `past`: time from earlier in the day counts too,
    /// so everything already reached arrives at once.
    struct Start: Equatable {
        var at: Date
        var past: Bool
    }

    private(set) var marks: [Mark] = []
    private(set) var starts: [Start] = []

    init(text: String) {
        for line in text.split(separator: "\n") {
            let parts = line.split(separator: " ")
            guard parts.count >= 2, let seconds = TimeInterval(parts[0]) else { continue }
            let at = Date(timeIntervalSince1970: seconds)
            if parts[1] == "start" {
                starts.append(Start(at: at, past: parts.last == "past"))
            } else if let event = HabitRules.event(String(parts[1])) {
                marks.append(Mark(at: at, app: event.app, minutes: event.minutes))
            }
        }
    }

    /// Counting started moments ago: what arrives now happened earlier today.
    func isCatchingUp(at now: Date) -> Bool {
        starts.contains { $0.past && now >= $0.at && now.timeIntervalSince($0.at) < HabitRules.catchUp }
    }
}

/// What a day adds up to.
struct HabitDay: Equatable {
    /// The last mark the whole phone reached, in minutes.
    var phone = 0
    /// The last mark each app reached. Apps under the first mark aren't here.
    var apps: [Int: Int] = [:]
    /// Alerts that can't be true, left out of the numbers above.
    var ignored = 0
}

enum HabitRules {
    /// An app is becoming a habit at this many minutes a day…
    static let habitMinutes = 20
    /// …on this many…
    static let habitDays = 4
    /// …of the last days.
    static let window = 7

    // MARK: What to ask Screen Time for

    /// No limit is documented. This many alerts at once is what the test tries.
    static let maxEvents = 500

    /// Every quarter of an hour up to 8 hours, then every half hour up to 12.
    static let phoneMarks = Array(stride(from: 15, through: 480, by: 15)) + Array(stride(from: 510, through: 720, by: 30))

    /// The minutes at which each app is heard of: the more apps, the fewer.
    /// 20 is always one of them.
    static func marks(apps: Int) -> [Int] {
        let choices = [[5, 10, 20, 30, 45, 60, 90, 120], [5, 10, 20, 40, 60, 120], [5, 20, 60, 120], [5, 20, 60], [5, 20]]
        return choices.first { $0.count * apps + phoneMarks.count <= maxEvents } ?? [habitMinutes]
    }

    /// "habit.a12.20": app 12 at 20 minutes. "habit.phone.60": the whole phone.
    static func eventName(app: Int?, minutes: Int) -> String {
        "habit.\(app.map { "a\($0)" } ?? "phone").\(minutes)"
    }

    static func event(_ name: String) -> (app: Int?, minutes: Int)? {
        let parts = name.split(separator: ".")
        guard parts.count == 3, parts[0] == "habit", let minutes = Int(parts[2]) else { return nil }
        if parts[1] == "phone" { return (nil, minutes) }
        guard parts[1].hasPrefix("a"), let app = Int(parts[1].dropFirst()) else { return nil }
        return (app, minutes)
    }

    // MARK: What to believe

    /// Alerts for time from earlier in the day arrive within this long of starting.
    static let catchUp: TimeInterval = 180
    /// Screen Time isn't on the second.
    static let slack: TimeInterval = 120
    /// Alerts closer together than this came in one go.
    static let burst: TimeInterval = 90

    /// The minutes one app (or the phone) reached. Screen Time sometimes sends
    /// alerts for time nobody spent (seen on iOS 26). Two things give them
    /// away: an app can't be used for longer than has gone by, and real marks
    /// arrive one after the other, not all at once.
    static func count(_ marks: [HabitLog.Mark], starts: [HabitLog.Start], dayStart: Date) -> (minutes: Int, ignored: Int) {
        var minutes = 0
        var ignored = 0
        var last = dayStart
        for group in groups(marks) {
            let first = group[0].at
            let caughtUp = starts.contains { $0.past && first >= $0.at && first.timeIntervalSince($0.at) < catchUp }
            let smallest = group.map(\.minutes).min() ?? 0
            let largest = group.map(\.minutes).max() ?? 0
            let took = group[group.count - 1].at.timeIntervalSince(first)
            if !caughtUp, Double(largest - smallest) * 60 > took + slack {
                ignored += group.count
                continue
            }
            for mark in group.sorted(by: { $0.minutes < $1.minutes }) {
                // Without earlier time (before iOS 17.4), counting begins at the start.
                let fresh = starts.last { !$0.past && $0.at <= mark.at }?.at
                let since = max(dayStart, fresh ?? dayStart)
                let fitsDay = Double(mark.minutes) * 60 <= mark.at.timeIntervalSince(since) + slack
                let fitsLast = caughtUp || Double(mark.minutes - minutes) * 60 <= mark.at.timeIntervalSince(last) + slack
                guard fitsDay, fitsLast else {
                    ignored += 1
                    continue
                }
                if mark.minutes > minutes {
                    minutes = mark.minutes
                    last = mark.at
                }
            }
        }
        return (minutes, ignored)
    }

    private static func groups(_ marks: [HabitLog.Mark]) -> [[HabitLog.Mark]] {
        var groups: [[HabitLog.Mark]] = []
        for mark in marks.sorted(by: { $0.at < $1.at }) {
            if let previous = groups.last?.last, mark.at.timeIntervalSince(previous.at) <= burst {
                groups[groups.count - 1].append(mark)
            } else {
                groups.append([mark])
            }
        }
        return groups
    }

    static func day(_ log: HabitLog, dayStart: Date) -> HabitDay {
        var day = HabitDay()
        for (app, marks) in Dictionary(grouping: log.marks, by: \.app) {
            let total = count(marks, starts: log.starts, dayStart: dayStart)
            day.ignored += total.ignored
            guard total.minutes > 0 else { continue }
            if let app { day.apps[app] = total.minutes } else { day.phone = total.minutes }
        }
        return day
    }

    // MARK: The habit

    /// The apps becoming a habit, with how many of these days (the last
    /// `window`) they were used for `habitMinutes` or more.
    static func forming(_ days: [HabitDay]) -> [Int: Int] {
        var counts: [Int: Int] = [:]
        for day in days.prefix(window) {
            for (app, minutes) in day.apps where minutes >= habitMinutes { counts[app, default: 0] += 1 }
        }
        return counts.filter { $0.value >= habitDays }
    }

    // MARK: Words

    /// Screen Time only says which marks were passed: 20 with marks at 20 and
    /// 40 reads "20 to 40 min".
    static func range(_ minutes: Int, marks: [Int]) -> String {
        guard minutes > 0 else { return marks.first.map { "under \(length($0))" } ?? "none" }
        guard let next = marks.first(where: { $0 > minutes }) else { return "over \(length(minutes))" }
        if next < 60 { return "\(minutes) to \(next) min" }
        return "\(length(minutes)) to \(length(next))"
    }

    /// "45 min", "1 h", "1 h 15".
    static func length(_ minutes: Int) -> String {
        if minutes < 60 { return "\(minutes) min" }
        return minutes % 60 == 0 ? "\(minutes / 60) h" : String(format: "%d h %02d", minutes / 60, minutes % 60)
    }
}
