import Foundation

// The habit test (TestFlight only): the rules, without Screen Time in them so
// they can be tested. What Screen Time tells Keyholder is written to a log, a
// file a day (`HabitWatch`); this reads those files back into minutes, returns
// and late nights per app, and from three weeks of them says which apps are
// becoming a habit, and why.

/// One day of what Screen Time said, a line each: "1798185600 habit.a12.20".
struct HabitLog {
    /// "This app (nil: the whole phone) has now been used for `minutes` today."
    struct Mark: Equatable {
        var at: Date
        var app: Int?
        var minutes: Int
    }

    /// "This app has now been used for `HabitRules.lateMinutes` tonight."
    struct Late: Equatable {
        var at: Date
        var app: Int
    }

    /// When counting started. `past`: time from earlier in the day counts too,
    /// so everything already reached arrives at once.
    struct Start: Equatable {
        var at: Date
        var past: Bool
    }

    private(set) var marks: [Mark] = []
    private(set) var starts: [Start] = []
    private(set) var late: [Late] = []
    private(set) var lateStarts: [Start] = []
    /// What was being counted. Days from build 31 don't say: see `HabitDay`.
    private(set) var plan: HabitPlan?
    /// Whether the day was counted at all, whatever was used.
    private(set) var counted = false

    init(text: String) {
        for line in text.split(separator: "\n") {
            let parts = line.split(separator: " ")
            guard parts.count >= 2, let seconds = TimeInterval(parts[0]) else { continue }
            let at = Date(timeIntervalSince1970: seconds)
            switch parts[1] {
            case "start":
                starts.append(Start(at: at, past: parts.last == "past"))
                counted = true
                if plan == nil, parts.count == 5, let apps = Int(parts[2]) {
                    plan = HabitPlan(watched: Set(0..<max(0, apps)), coarse: [5, 20], close: [])
                }
            case "late": lateStarts.append(Start(at: at, past: parts.last == "past"))
            case "plan": plan = HabitPlan(line: parts.dropFirst(2).map(String.init)) ?? plan
            case "began": counted = true
            default:
                let name = String(parts[1])
                if let event = HabitRules.event(name) {
                    marks.append(Mark(at: at, app: event.app, minutes: event.minutes))
                    counted = true
                } else if let app = HabitRules.lateEvent(name) {
                    late.append(Late(at: at, app: app))
                }
            }
        }
    }
}

/// What Screen Time was asked to say. The apps nearest to a habit are counted
/// every minute, so coming back to them can be told from one long sitting.
struct HabitPlan: Equatable {
    /// The apps counted, by their place in `HabitWatch.apps`.
    var watched: Set<Int>
    /// The minutes at which an app is heard of…
    var coarse: [Int]
    /// …and the apps counted closely, at `HabitRules.closeMarks`.
    var close: Set<Int>

    init(watched: Set<Int>, coarse: [Int], close: Set<Int>) {
        self.watched = watched
        self.coarse = coarse
        self.close = close
    }

    func marks(_ app: Int) -> [Int] { close.contains(app) ? HabitRules.closeMarks : coarse }

    // "5,20 3,12 0-103,105": the marks, the apps counted closely, all the apps.
    var line: String {
        "\(coarse.map(String.init).joined(separator: ",")) \(Self.words(close)) \(Self.words(watched))"
    }

    init?(line: [String]) {
        guard line.count == 3 else { return nil }
        coarse = line[0].split(separator: ",").compactMap { Int($0) }
        close = Self.numbers(line[1])
        watched = Self.numbers(line[2])
    }

    private static func words(_ numbers: Set<Int>) -> String {
        var runs: [ClosedRange<Int>] = []
        for number in numbers.sorted() {
            if let last = runs.last, last.upperBound == number - 1 {
                runs[runs.count - 1] = last.lowerBound...number
            } else {
                runs.append(number...number)
            }
        }
        guard !runs.isEmpty else { return "-" }
        return runs.map { $0.count == 1 ? "\($0.lowerBound)" : "\($0.lowerBound)-\($0.upperBound)" }.joined(separator: ",")
    }

    private static func numbers(_ words: String) -> Set<Int> {
        var numbers: Set<Int> = []
        for run in words.split(separator: ",") {
            let ends = run.split(separator: "-").compactMap { Int($0) }
            guard let first = ends.first, let last = ends.last, first <= last, last < 100_000 else { continue }
            numbers.formUnion(first...last)
        }
        return numbers
    }
}

/// What a day adds up to.
struct HabitDay: Equatable {
    var counted = false
    /// The last mark the whole phone reached, in minutes.
    var phone = 0
    /// The last mark each app reached. Apps under the first mark aren't here.
    var apps: [Int: Int] = [:]
    /// How many times, at least, each app was left and opened again.
    var returns: [Int: Int] = [:]
    /// The apps used late in the night that began this day.
    var late: Set<Int> = []
    /// Alerts that can't be true, left out of the numbers above.
    var ignored = 0
    var plan = HabitPlan(watched: [], coarse: [5, 20], close: [])
}

/// A reason to think an app is becoming a habit.
enum HabitSign: Int, CaseIterable {
    case returns, late, climbing, afterLock
}

/// What the last weeks say about one app.
struct HabitVerdict: Equatable {
    /// Minutes on a normal day, before and after.
    struct Change: Equatable {
        var before: Int
        var after: Int
        /// The marks both sides were counted with.
        var steps: [Int]
        var climbs: Bool { after > before }
    }

    enum Lock: Equatable {
        /// No lock started in the last two weeks.
        case none
        /// One did, but there aren't enough days before or after it yet.
        case tooEarly
        case since(Change)
    }

    var app: Int
    /// Days of the last week with `habitMinutes` or more.
    var regularDays = 0
    /// The app came back at least this many times on `returnDays` days of the
    /// last week. Nil until it's been counted closely on that many days.
    var returns: Int?
    var lateNights = 0
    /// Nil until there are enough days in both weeks.
    var change: Change?
    var lock = Lock.none

    var isRegular: Bool { regularDays >= HabitRules.habitDays }

    var signs: [HabitSign] {
        HabitSign.allCases.filter { sign in
            switch sign {
            case .returns: return (returns ?? 0) >= HabitRules.returnsADay
            case .late: return lateNights >= HabitRules.lateNights
            case .climbing: return change?.climbs == true
            case .afterLock:
                if case .since(let change) = lock { return change.climbs }
                return false
            }
        }
    }

    /// Time alone never makes a habit: it takes two signs as well.
    var isHabit: Bool { isRegular && signs.count >= HabitRules.signsNeeded }
}

enum HabitRules {
    /// Regular use: this many minutes a day…
    static let habitMinutes = 20
    /// …on this many…
    static let habitDays = 4
    /// …of the last days.
    static let window = 7

    /// Regular use only makes a habit with this many signs.
    static let signsNeeded = 2
    /// Coming back: at least this many times a day…
    static let returnsADay = 8
    /// …on this many days of the last week.
    static let returnDays = 4
    /// Closed for longer than this, then opened again: a return.
    static let away: TimeInterval = 300
    /// Late: this many minutes between 22:00 and 5:00…
    static let lateMinutes = 15
    static let lateFrom = 22
    static let lateUntil = 5
    /// …on this many nights of the last week.
    static let lateNights = 3
    /// A normal day needs this many counted days.
    static let normalDays = 4
    /// A lock counts for this many days after it starts.
    static let lockDays = 14
    /// How far back all of that looks: a lock two weeks ago and the week before it.
    static let history = lockDays + window

    // MARK: What to ask Screen Time for

    /// Day and night together. No limit is documented; build 31 set 486 at
    /// once on a phone without trouble, so this stays around there.
    static let maxEvents = 500

    /// Every half hour up to 12 hours.
    static let phoneMarks = Array(stride(from: 30, through: 720, by: 30))

    /// The apps nearest to a habit: every minute for half an hour, then a few more.
    static let closeMarks = Array(1...30) + [45, 60, 90, 120]
    static let maxClose = 10
    /// How many apps are counted at night too: the most used ones first.
    static let maxNight = 60

    /// The marks for most apps, and how many can be counted closely: the more
    /// apps, the fewer of both. 20 is always a mark.
    static func room(apps: Int) -> (coarse: [Int], close: Int) {
        let free = maxEvents - phoneMarks.count - min(apps, maxNight)
        for (coarse, enough) in [([5, 20, 60, 120], maxClose), ([5, 20], 6), ([habitMinutes], 0)] as [([Int], Int)] {
            let close = (free - coarse.count * apps) / (closeMarks.count - coarse.count)
            if close >= min(enough, apps) || enough == 0 { return (coarse, max(0, min(close, maxClose, apps))) }
        }
        return ([habitMinutes], 0)
    }

    /// The apps used these days, the most used first: those nearest to a habit.
    static func nearest(_ days: [HabitDay], among watched: Set<Int>) -> [Int] {
        var minutes: [Int: Int] = [:]
        for day in days.prefix(window + 1) {
            for (app, used) in day.apps where watched.contains(app) { minutes[app, default: 0] += used }
            for app in day.late where watched.contains(app) { minutes[app, default: 0] += lateMinutes }
        }
        return minutes.sorted { ($1.value, $0.key) < ($0.value, $1.key) }.map(\.key)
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

    /// "late.a12": app 12, late tonight.
    static func lateEventName(app: Int) -> String { "late.a\(app)" }

    static func lateEvent(_ name: String) -> Int? {
        guard name.hasPrefix("late.a") else { return nil }
        return Int(name.dropFirst(6))
    }

    // MARK: What to believe

    /// Alerts for time from earlier in the day arrive within this long of
    /// starting. (Build 31 allowed 3 minutes; on a phone it took longer.)
    static let catchUp: TimeInterval = 600
    /// Screen Time isn't on the second.
    static let slack: TimeInterval = 120
    /// Alerts closer together than this came in one go.
    static let burst: TimeInterval = 30

    struct Count: Equatable {
        var minutes = 0
        var ignored = 0
        var returns = 0
    }

    /// The minutes one app (or the phone) reached, and how often it was left
    /// and opened again: the next minute of use took longer than a minute to
    /// come. Screen Time sometimes sends alerts for time nobody spent (seen on
    /// iOS 26). Two things give them away: an app can't be used for longer than
    /// has gone by, and real marks arrive one after the other, not all at once.
    static func count(_ marks: [HabitLog.Mark], starts: [HabitLog.Start], dayStart: Date) -> Count {
        var count = Count()
        var last = dayStart
        // When the app was last known to be open. Nil at first, and after marks
        // that say nothing about when: those for time before the start.
        var open: Date?
        for group in groups(marks) {
            let first = group[0].at
            let caughtUp = isCatchingUp(starts, at: first)
            let smallest = group.map(\.minutes).min() ?? 0
            let largest = group.map(\.minutes).max() ?? 0
            let took = group[group.count - 1].at.timeIntervalSince(first)
            if !caughtUp, Double(largest - smallest) * 60 > took + slack {
                count.ignored += group.count
                continue
            }
            for mark in group.sorted(by: { $0.minutes < $1.minutes }) {
                // Without earlier time (before iOS 17.4), counting begins at the start.
                let fresh = starts.last { !$0.past && $0.at <= mark.at }?.at
                let since = max(dayStart, fresh ?? dayStart)
                let fitsDay = Double(mark.minutes) * 60 <= mark.at.timeIntervalSince(since) + slack
                let fitsLast = caughtUp || Double(mark.minutes - count.minutes) * 60 <= mark.at.timeIntervalSince(last) + slack
                guard fitsDay, fitsLast else {
                    count.ignored += 1
                    continue
                }
                guard mark.minutes > count.minutes else { continue }
                if !caughtUp, let open,
                   mark.at.timeIntervalSince(open) - Double(mark.minutes - count.minutes) * 60 > away {
                    count.returns += 1
                }
                count.minutes = mark.minutes
                last = mark.at
                open = caughtUp ? nil : mark.at
            }
        }
        return count
    }

    private static func isCatchingUp(_ starts: [HabitLog.Start], at date: Date) -> Bool {
        starts.contains { $0.past && date >= $0.at && date.timeIntervalSince($0.at) < catchUp }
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

    /// The apps used late in the night that began on this day. Each needs its
    /// own `lateMinutes`: two apps can't both have had theirs by 22:15.
    static func late(_ log: HabitLog, dayStart: Date) -> (apps: Set<Int>, ignored: Int) {
        let from = dayStart.addingTimeInterval(TimeInterval(lateFrom) * 3600)
        let until = dayStart.addingTimeInterval(TimeInterval(24 + lateUntil) * 3600)
        var apps: Set<Int> = []
        var ignored = 0
        for alert in log.late.sorted(by: { $0.at < $1.at }) where !apps.contains(alert.app) {
            let fresh = log.lateStarts.last { !$0.past && $0.at <= alert.at }?.at ?? from
            let gone = alert.at.timeIntervalSince(max(from, fresh))
            if Double(apps.count + 1) * Double(lateMinutes) * 60 <= gone + slack, alert.at <= until.addingTimeInterval(slack) {
                apps.insert(alert.app)
            } else {
                ignored += 1
            }
        }
        return (apps, ignored)
    }

    /// `plan`: the day before's. A plan is written when it changes, and holds until then.
    static func day(_ log: HabitLog, dayStart: Date, carrying plan: HabitPlan? = nil) -> HabitDay {
        var day = HabitDay()
        day.counted = log.counted
        if let plan = log.plan ?? plan { day.plan = plan }
        for (app, marks) in Dictionary(grouping: log.marks, by: \.app) {
            let total = count(marks, starts: log.starts, dayStart: dayStart)
            day.ignored += total.ignored
            guard total.minutes > 0 else { continue }
            if let app {
                day.apps[app] = total.minutes
                if total.returns > 0 { day.returns[app] = total.returns }
            } else {
                day.phone = total.minutes
            }
        }
        let nights = late(log, dayStart: dayStart)
        day.late = nights.apps
        day.ignored += nights.ignored
        return day
    }

    // MARK: The habit

    /// What these full days, yesterday first, say about every app used in them.
    /// `lockedDaysAgo`: when the last lock started, 1 for yesterday.
    static func judge(_ days: [HabitDay], lockedDaysAgo: Int? = nil) -> [HabitVerdict] {
        let apps = days.prefix(window).reduce(into: Set<Int>()) { $0.formUnion($1.apps.keys); $0.formUnion($1.late) }
        return apps.sorted().map { judge($0, days, lockedDaysAgo: lockedDaysAgo) }
    }

    static func judge(_ app: Int, _ days: [HabitDay], lockedDaysAgo: Int? = nil) -> HabitVerdict {
        let week = days.prefix(window)
        var verdict = HabitVerdict(app: app)
        verdict.regularDays = week.filter { ($0.apps[app] ?? 0) >= habitMinutes }.count
        verdict.lateNights = week.filter { $0.late.contains(app) }.count
        let close = week.filter { $0.counted && $0.plan.close.contains(app) }
        if close.count >= returnDays {
            verdict.returns = close.map { $0.returns[app] ?? 0 }.sorted(by: >)[returnDays - 1]
        }
        verdict.change = change(app, before: days.dropFirst(window).prefix(window), after: week)
        if let ago = lockedDaysAgo, (0...lockDays).contains(ago) {
            // The day it started belongs to neither side. Yesterday is days[0].
            let after = days.prefix(max(0, ago - 1)).prefix(window)
            let before = days.dropFirst(ago).prefix(window)
            verdict.lock = change(app, before: before, after: after).map { .since($0) } ?? .tooEarly
        }
        return verdict
    }

    /// The steps a normal day is measured in.
    static let steps = [5, 20, 60, 120]

    /// A normal day before and after, in the steps both sides were counted
    /// with; nil without enough days on either side. The middle day, taken low
    /// after and high before, so one unusual day never makes a climb.
    static func change(_ app: Int, before: ArraySlice<HabitDay>, after: ArraySlice<HabitDay>) -> HabitVerdict.Change? {
        let before = before.filter { $0.counted && $0.plan.watched.contains(app) }
        let after = after.filter { $0.counted && $0.plan.watched.contains(app) }
        guard before.count >= normalDays, after.count >= normalDays else { return nil }
        let common = steps.filter { step in (before + after).allSatisfy { $0.plan.marks(app).contains(step) } }
        func reached(_ days: [HabitDay]) -> [Int] {
            days.map { day in common.last { $0 <= (day.apps[app] ?? 0) } ?? 0 }.sorted()
        }
        let (old, new) = (reached(before), reached(after))
        return HabitVerdict.Change(before: old[old.count / 2], after: new[(new.count - 1) / 2], steps: common)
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

    /// "You keep going back to it, and use it late on 4 of 7 nights. Tap to
    /// see which one." Two reasons at most, the strongest first.
    static func message(_ verdict: HabitVerdict) -> String {
        let reasons = verdict.signs.prefix(signsNeeded).map { sign in
            switch sign {
            case .returns: return "keep going back to it"
            case .late: return "use it late on \(verdict.lateNights) of \(window) nights"
            case .climbing: return "use it more than the week before"
            case .afterLock: return "use it more since your last lock"
            }
        }
        guard !reasons.isEmpty else { return "Tap to see which one." }
        return "You \(reasons.joined(separator: ", and ")). Tap to see which one."
    }
}
