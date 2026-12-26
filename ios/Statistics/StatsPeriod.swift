import Foundation

// The statistics page's calendar and arithmetic: which days a page covers and
// what they are compared with. Used by the app and by the extension that draws
// the whole phone's screen time. Nothing but Foundation, so it can be run
// anywhere (Checks/StatsCheck).

enum StatsSpan: String, CaseIterable, Hashable {
    case day, week, month
}

/// One day, one week from Monday, or one month.
struct StatsPeriod: Hashable {
    let span: StatsSpan
    let start: Date
    /// The first moment after it.
    let end: Date

    /// The phone's calendar with weeks from Monday, like the allowance's.
    static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = .current
        calendar.timeZone = .current
        calendar.firstWeekday = 2
        return calendar
    }

    init(_ span: StatsSpan, containing date: Date, calendar: Calendar = StatsPeriod.calendar) {
        let unit: Calendar.Component = switch span {
        case .day: .day
        case .week: .weekOfYear
        case .month: .month
        }
        let interval = calendar.dateInterval(of: unit, for: date) ?? DateInterval(start: date, duration: 86_400)
        self.span = span
        start = interval.start
        end = interval.end
    }

    func contains(_ date: Date) -> Bool { date >= start && date < end }

    /// The one before, for the arrows.
    func previous(calendar: Calendar = StatsPeriod.calendar) -> StatsPeriod {
        StatsPeriod(span, containing: start.addingTimeInterval(-1), calendar: calendar)
    }

    func next(calendar: Calendar = StatsPeriod.calendar) -> StatsPeriod {
        StatsPeriod(span, containing: end, calendar: calendar)
    }

    /// What it's compared with: the week or month before, and for a day the
    /// same weekday a week earlier (Saturdays aren't like Tuesdays).
    func reference(calendar: Calendar = StatsPeriod.calendar) -> StatsPeriod {
        guard span == .day else { return previous(calendar: calendar) }
        return StatsPeriod(.day, containing: calendar.date(byAdding: .day, value: -7, to: start) ?? start, calendar: calendar)
    }

    /// The start of each of its days.
    func days(calendar: Calendar = StatsPeriod.calendar) -> [Date] {
        Self.days(from: start, to: end, calendar: calendar)
    }

    static func days(from start: Date, to end: Date, calendar: Calendar) -> [Date] {
        var days: [Date] = []
        var day = calendar.startOfDay(for: start)
        while day < end {
            days.append(day)
            guard let next = calendar.date(byAdding: .day, value: 1, to: day), next > day else { break }
            day = next
        }
        return days
    }

    /// The two stretches of time a comparison counts.
    struct Comparison: Equatable {
        let current: DateInterval
        let reference: DateInterval
        /// The period isn't over: both stop at the same point.
        let atThisPoint: Bool
    }

    /// A period that is over against all of the one before. One that is still
    /// going against the same part of the one before: on a Friday at 9:41, up
    /// to last Friday at 9:41. With `finishedDaysOnly`, both stop at the last
    /// midnight; nil when no day is over yet.
    func comparison(now: Date, finishedDaysOnly: Bool = false,
                    calendar: Calendar = StatsPeriod.calendar) -> Comparison? {
        let reference = reference(calendar: calendar)
        guard contains(now) else {
            guard now >= end else { return nil }
            return Comparison(current: DateInterval(start: start, end: end),
                              reference: DateInterval(start: reference.start, end: reference.end), atThisPoint: false)
        }
        let cut = finishedDaysOnly ? calendar.startOfDay(for: now) : now
        guard cut > start else { return nil }
        let elapsed = calendar.dateComponents([.day], from: start, to: calendar.startOfDay(for: cut)).day ?? 0
        let day = calendar.date(byAdding: .day, value: elapsed, to: reference.start) ?? reference.end
        let time = calendar.dateComponents([.hour, .minute, .second], from: cut)
        var until = day
        if let hour = time.hour, let minute = time.minute, let second = time.second, hour + minute + second > 0 {
            until = calendar.date(bySettingHour: hour, minute: minute, second: second, of: day) ?? day
        }
        // The 30th of March has no counterpart in February: all of February then.
        let whole = until >= reference.end
        return Comparison(current: DateInterval(start: start, end: cut),
                          reference: DateInterval(start: reference.start, end: whole ? reference.end : until),
                          atThisPoint: !whole)
    }
}

/// Periods side by side in one screen time report, oldest first. Every report
/// takes iOS seconds to bring up, and several at once can mix up their
/// numbers: so one draws them all, and the page slides along it.
struct ScreenTimeStrip: Hashable {
    let pages: [StatsPeriod]

    /// More pages, fewer waits further back; but more for iOS to read first.
    static func count(_ span: StatsSpan) -> Int { span == .day ? 7 : 2 }

    init(ending last: StatsPeriod, calendar: Calendar = StatsPeriod.calendar) {
        var pages = [last]
        while pages.count < Self.count(last.span) { pages.insert(pages[0].previous(calendar: calendar), at: 0) }
        self.pages = pages
    }

    /// The strip a period is on. The first one ends today, this week or this
    /// month; the others follow on from it, further back.
    init(showing period: StatsPeriod, now: Date, calendar: Calendar = StatsPeriod.calendar) {
        var strip = Self(ending: StatsPeriod(period.span, containing: max(now, period.start), calendar: calendar), calendar: calendar)
        while period.start < strip.pages[0].start {
            strip = Self(ending: strip.pages[0].previous(calendar: calendar), calendar: calendar)
        }
        self = strip
    }

    /// The other way round, in the extension. Nil when the dates aren't those
    /// of a strip of this kind: better no numbers than another report's.
    init?(_ span: StatsSpan, covering interval: DateInterval, calendar: Calendar = StatsPeriod.calendar) {
        self.init(ending: StatsPeriod(span, containing: interval.end.addingTimeInterval(-1), calendar: calendar), calendar: calendar)
        let own = self.interval(calendar: calendar)
        guard abs(own.start.timeIntervalSince(interval.start)) < 43_200, abs(own.end.timeIntervalSince(interval.end)) < 43_200 else { return nil }
    }

    var span: StatsSpan { pages[0].span }

    /// Its pages and what the first of them is compared with.
    func interval(calendar: Calendar = StatsPeriod.calendar) -> DateInterval {
        DateInterval(start: pages[0].reference(calendar: calendar).start, end: pages[pages.count - 1].end)
    }
}

extension DateInterval {
    /// How much of `seconds`, spread evenly over this interval, falls inside
    /// another. Something that happened at one moment is in it or not.
    func share(of seconds: Double, in other: DateInterval) -> Double {
        guard duration > 0 else { return start >= other.start && start < other.end ? seconds : 0 }
        guard let overlap = intersection(with: other) else { return 0 }
        return seconds * overlap.duration / duration
    }
}

/// The whole phone's screen time, from the pieces iOS hands the extension.
struct ScreenTimeFigures: Equatable {
    struct Piece {
        let interval: DateInterval
        let seconds: Double
    }

    /// Minutes over the period so far. Nil when iOS has counted nothing.
    var total: Int?
    /// Minutes in the two stretches compared. Nil without earlier numbers.
    var compared: (current: Int, reference: Int, atThisPoint: Bool)?
    /// Minutes for each day of the period; nil for days to come.
    var days: [Int?]

    static let none = ScreenTimeFigures(total: nil, compared: nil, days: [])

    static func == (a: Self, b: Self) -> Bool {
        a.total == b.total && a.days == b.days && a.compared?.current == b.compared?.current
            && a.compared?.reference == b.compared?.reference && a.compared?.atThisPoint == b.compared?.atThisPoint
    }

    /// Hours for a day or a week, whole days for a month: a month still going
    /// is compared up to last midnight.
    static func make(_ pieces: [Piece], period: StatsPeriod, now: Date,
                     calendar: Calendar = StatsPeriod.calendar) -> ScreenTimeFigures {
        func minutes(_ interval: DateInterval) -> Int {
            Int((pieces.reduce(0) { $0 + $1.interval.share(of: $1.seconds, in: interval) } / 60).rounded())
        }
        let days = period.days(calendar: calendar).map { day -> Int? in
            guard day <= now, let next = calendar.date(byAdding: .day, value: 1, to: day) else { return nil }
            return minutes(DateInterval(start: day, end: next))
        }
        let total = minutes(DateInterval(start: period.start, end: period.end))
        guard total > 0 else { return ScreenTimeFigures(total: nil, compared: nil, days: days) }

        var figures = ScreenTimeFigures(total: total, compared: nil, days: days)
        if let comparison = period.comparison(now: now, finishedDaysOnly: period.span == .month, calendar: calendar),
           let secondDay = calendar.date(byAdding: .day, value: 1, to: comparison.reference.start),
           // iOS keeps its numbers for a while only. Without the first of the
           // earlier days, "more than last month" would mean nothing.
           minutes(DateInterval(start: comparison.reference.start, end: secondDay)) > 0 {
            figures.compared = (minutes(comparison.current), minutes(comparison.reference), comparison.atThisPoint)
        }
        return figures
    }
}
