import Foundation

/// What the lock comes down to at one moment, for the widgets: whether the
/// blocked apps can be used, and for how long. One thing at a time, in the
/// home page's order.
enum LockStatus: Equatable {
    case notLocked
    /// No time left: only the keyholder can open the apps.
    case locked
    /// A focus time: everything stays shut until it ends, whatever time is left.
    case focus(until: Date)
    /// Today's allowance, in minutes.
    case allowance(left: Int, of: Int)
    /// Time the keyholder gave, counted while the blocked apps are used, in minutes.
    case given(left: Int, of: Int)
    /// Time the keyholder gave that runs by the clock (everything-except).
    case clock(until: Date)

    /// The small lock beside the words: open when the blocked apps can be used now.
    var isOpen: Bool {
        switch self {
        case .notLocked, .allowance, .given, .clock: return true
        case .locked, .focus: return false
        }
    }

    /// "12 min", "2 h", "1 h 5 min". Never less than a minute.
    static func span(minutes: Int) -> String {
        let m = max(1, minutes)
        if m < 60 { return "\(m) min" }
        return m % 60 == 0 ? "\(m / 60) h" : "\(m / 60) h \(m % 60) min"
    }

    /// Whole minutes left on a clock, counting the one that's running: 18
    /// from 18:00 down to 17:01, so it never says 0.
    static func minutesLeft(until end: Date, at date: Date) -> Int {
        // The half second keeps an entry made for "18 minutes before the end" at 18.
        max(1, Int(((end.timeIntervalSince(date) - 0.5) / 60).rounded(.up)))
    }
}

/// Everything the status is worked out from, read once. The status at any
/// later moment follows from it, so a widget can be given its next hours in
/// advance and be right when they come, without anyone waking it.
struct LockFacts: Equatable {
    var locked = false
    var holder: String?
    var focus = FocusSchedule.off
    /// Everything-except: when the running time ends.
    var clockEnd: Date?

    /// Whether the allowance has apps and can be used at all.
    var allowanceOn = false
    var allowanceToday = 0
    var allowanceUsed = 0
    /// Used up for today.
    var allowanceDone = false
    var allowanceWeek = AllowanceSchedule(minutes: 0)

    /// Given time that Screen Time counts, in seconds.
    var givenLeft = 0
    var givenWhole = 0
    var givenEnds: Date?

    /// When this was read, by the phone's clock.
    var readAt = Date()
    /// Trusted time less the phone's: 0 unless the date was set by hand.
    var shift: TimeInterval = 0

    /// The status at a moment, now or later.
    func status(at date: Date, calendar: Calendar = .current) -> LockStatus {
        guard locked else { return .notLocked }
        let trusted = date.addingTimeInterval(shift)
        if let now = focus.current(at: trusted, calendar: calendar) {
            return .focus(until: now.end.addingTimeInterval(-shift))
        }
        if let clockEnd, clockEnd > date { return .clock(until: clockEnd) }
        if allowanceOn {
            if calendar.isDate(trusted, inSameDayAs: readAt.addingTimeInterval(shift)) {
                if allowanceToday > 0, !allowanceDone {
                    return .allowance(left: min(allowanceToday, max(1, allowanceToday - allowanceUsed)), of: allowanceToday)
                }
            } else {
                // Another day: it's whole again.
                let minutes = allowanceWeek.minutes(on: trusted, calendar: calendar)
                if minutes > 0 { return .allowance(left: minutes, of: minutes) }
            }
        }
        if givenLeft > 0, !GivenTime.expired(givenEnds, now: trusted) {
            let left = max(1, givenLeft / 60)
            return .given(left: left, of: max(left, givenWhole / 60))
        }
        return .locked
    }

    /// The moments after `start`, up to `end`, when the words change by
    /// themselves: focus times, midnight, the end of a clock and each of its
    /// minutes. Sorted. Minutes are single for the last hour of a clock and
    /// five at a time before it.
    func changes(from start: Date, to end: Date, calendar: Calendar = .current) -> [Date] {
        guard locked, end > start else { return [] }
        var dates: [Date] = []
        for interval in focus.intervals(from: start.addingTimeInterval(shift), to: end.addingTimeInterval(shift),
                                        calendar: calendar) {
            dates += [interval.start, interval.end].map { $0.addingTimeInterval(-shift) }
        }
        if let clockEnd, clockEnd > start {
            dates.append(clockEnd)
            let minutes = Int(clockEnd.timeIntervalSince(start) / 60)
            for minute in stride(from: 1, through: max(1, minutes), by: 1) where minute <= 60 || minute % 5 == 0 {
                dates.append(clockEnd.addingTimeInterval(-Double(minute) * 60))
            }
        }
        var day = calendar.startOfDay(for: start.addingTimeInterval(shift))
        while let next = calendar.date(byAdding: .day, value: 1, to: day),
              next.addingTimeInterval(-shift) <= end {
            dates.append(next.addingTimeInterval(-shift))
            day = next
        }
        if let givenEnds { dates.append(givenEnds.addingTimeInterval(-shift)) }
        return Array(Set(dates)).filter { $0 > start && $0 <= end }.sorted()
    }
}

/// What the streak widget says at one moment.
enum StreakStatus: Equatable {
    case running(seconds: Double, record: Double)
    /// Paused: given time, or not locked and still able to keep it.
    case paused(seconds: Double)
    /// No streak going: the record, or nothing yet (0).
    case over(record: Double)

    static func at(_ date: Date, streak: StreakState?) -> StreakStatus {
        guard let streak, streak.isRunning else { return .over(record: streak?.bestSeconds ?? 0) }
        if let grace = streak.graceUntil, grace <= date { return .over(record: streak.bestSeconds) }
        let seconds = streak.currentSeconds(at: date)
        if streak.graceUntil != nil || streak.isPaused(at: date) { return .paused(seconds: seconds) }
        return .running(seconds: seconds, record: max(streak.bestSeconds, seconds))
    }

    /// The moments the words change: each whole hour, and pauses ending.
    static func changes(from start: Date, to end: Date, streak: StreakState?) -> [Date] {
        guard let streak, streak.isRunning, end > start else { return [] }
        var dates: [Date] = []
        var at = start
        while at < end, dates.count < 200 {
            let next: Date
            switch StreakStatus.at(at, streak: streak) {
            case .over:
                return dates
            case .paused:
                guard let resumes = streak.graceUntil ?? streak.pauseUntil, resumes > at else { return dates }
                next = resumes
            case .running(let seconds, _):
                let toNextHour = 3_600 - seconds.truncatingRemainder(dividingBy: 3_600)
                // Just past the hour, so it reads the new one; or a pause that starts first.
                let hour = at.addingTimeInterval(toNextHour + 0.5)
                next = streak.pauseStartedAt.map { $0 > at && $0 < hour ? $0 : hour } ?? hour
            }
            guard next <= end else { break }
            dates.append(next)
            at = next
        }
        return dates
    }

    /// "12d 13h", "14h", "< 1h": the widgets count in hours.
    static func format(_ seconds: Double) -> String {
        let hours = Int(max(0, seconds) / 3_600)
        if hours >= 24 { return String(localized: "\(hours / 24)d \(hours % 24)h") }
        if hours >= 1 { return String(localized: "\(hours)h") }
        return String(localized: "< 1h")
    }
}
