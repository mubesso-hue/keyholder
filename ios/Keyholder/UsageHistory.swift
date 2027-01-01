import Foundation

/// What the statistics page counts: requests, given time and locks from the
/// server (the person's own rows), and the allowance from this phone. Nothing
/// but Foundation, so it can be run anywhere (Checks/StatsCheck).
struct UsageHistory {
    /// A request for time, or time given unasked.
    struct Ask: Equatable {
        enum Answer: Equatable { case yes, no, waiting, withdrawn, unanswered }
        let at: Date
        let answeredAt: Date?
        let holderID: UUID
        /// Nil: "until I'm back" and other requests without a length.
        let asked: Int?
        let given: Int?
        let answer: Answer
        /// Given without being asked for.
        var isGift: Bool { answer == .yes && answeredAt == at }
    }

    struct Lock: Equatable {
        let start: Date
        let end: Date?
    }

    /// Given time in use: over a while (a clock), or as reported at a moment
    /// by a phone that counts minutes in the apps.
    struct Use: Equatable {
        let interval: DateInterval
        let seconds: Double
    }

    /// The server's record of given time, oldest first.
    struct CreditEvent: Equatable {
        enum Kind: String { case used = "credit_used", given = "credit_given", started = "credit_started",
                                 stopped = "credit_stopped", expired = "credit_expired" }
        let kind: Kind
        let blockID: UUID?
        let at: Date
        /// used: seconds used since the last report. stopped: seconds left.
        var seconds: Int? = nil
        var minutes: Int? = nil
        /// given: a clock was already going.
        var running = false
        /// given: "selected", "all_except", or nil in the oldest rows.
        var mode: String? = nil
        var until: Date? = nil
        var focusUntil: Date? = nil
        var expiresAt: Date? = nil
    }

    var asks: [Ask] = []
    var uses: [Use] = []
    var locks: [Lock] = []
    var allowance: [String: AllowanceDay] = [:]
    /// The first day whose allowance was written down.
    var allowanceSince: String?

    // MARK: Given time

    /// When given time was used. Picked apps: what the phone reported.
    /// Everything-except: the clock between opening and "Lock again", the end
    /// of the time, or the end of the lock.
    static func uses(from events: [CreditEvent], lockEnds: [UUID: Date], now: Date) -> [Use] {
        var uses: [Use] = []
        for (block, events) in Dictionary(grouping: events, by: \.blockID) {
            let lockEnd = block.flatMap { lockEnds[$0] } ?? .distantFuture
            var saved = 0.0
            var open: (start: Date, amount: Double, limit: Date)?

            /// The clock stops: early with some left, or by itself.
            func close(at end: Date, left: Double? = nil) {
                guard let clock = open else { return }
                open = nil
                let end = min(end, clock.limit, lockEnd, now)
                guard end > clock.start else { return }
                let seconds = min(clock.amount - (left ?? 0), left == nil ? end.timeIntervalSince(clock.start) : .infinity)
                guard seconds > 0 else { return }
                let stop = left == nil ? clock.start.addingTimeInterval(seconds) : end
                uses.append(Use(interval: DateInterval(start: clock.start, end: max(stop, clock.start)), seconds: seconds))
            }

            for event in events {
                switch event.kind {
                case .used:
                    uses.append(Use(interval: DateInterval(start: event.at, duration: 0), seconds: Double(event.seconds ?? 0)))
                case .given:
                    guard event.mode != "selected" else { continue }
                    let amount = Double(event.minutes ?? 0) * 60
                    if event.running, open != nil {
                        open?.amount += amount
                        open?.limit = event.expiresAt ?? .distantFuture
                    } else if event.mode == nil {
                        // The oldest builds saved it until the person started it.
                        saved += amount
                    } else {
                        close(at: event.at)
                        open = (event.focusUntil ?? event.at, saved + amount, event.expiresAt ?? .distantFuture)
                        saved = 0
                    }
                case .started:
                    close(at: event.at)
                    let amount = saved > 0 ? saved : event.until?.timeIntervalSince(event.at) ?? 0
                    open = (event.at, amount, event.until ?? .distantFuture)
                    saved = 0
                case .stopped:
                    let left = max(0, Double(event.seconds ?? 0))
                    close(at: event.at, left: left)
                    saved = left
                case .expired:
                    saved = 0
                }
            }
            close(at: .distantFuture)
        }
        return uses.sorted { $0.interval.start < $1.interval.start }
    }

    // MARK: Days

    struct Day: Equatable {
        let start: Date
        /// Minutes.
        let allowance: Int
        let given: Int
        /// A lock was on for some of it.
        let locked: Bool
        var total: Int { allowance + given }
    }

    /// Each day of an interval, the last one up to where it ends.
    func days(in interval: DateInterval, calendar: Calendar) -> [Day] {
        StatsPeriod.days(from: interval.start, to: interval.end, calendar: calendar).map { start in
            let next = calendar.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86_400)
            let part = DateInterval(start: start, end: min(next, interval.end))
            let log = allowance[AllowanceLog.key(start, calendar: calendar)]
            let used = part.end == next ? log?.total : log?.used(by: AllowanceLog.minute(of: part.end, calendar: calendar))
            let seconds = uses.reduce(0) { $0 + $1.interval.share(of: $1.seconds, in: part) }
            return Day(start: start, allowance: used ?? 0, given: Int((seconds / 60).rounded()),
                       locked: locks.contains { $0.start < part.end && ($0.end ?? .distantFuture) > part.start })
        }
    }

    /// The days of a period, up to now.
    func days(of period: StatsPeriod, now: Date, calendar: Calendar) -> [Day] {
        guard now > period.start else { return [] }
        return days(in: DateInterval(start: period.start, end: min(now, period.end)), calendar: calendar)
    }

    /// Minutes in a period and in what it's compared with. Nil when the two
    /// aren't alike: a day without a lock, or from before the allowance was
    /// written down.
    func compared(_ period: StatsPeriod, now: Date, calendar: Calendar) -> (current: Int, reference: Int, atThisPoint: Bool)? {
        guard let since = allowanceSince, let comparison = period.comparison(now: now, calendar: calendar),
              AllowanceLog.key(comparison.reference.start, calendar: calendar) >= since else { return nil }
        let current = days(in: comparison.current, calendar: calendar)
        let reference = days(in: comparison.reference, calendar: calendar)
        guard (current + reference).allSatisfy(\.locked) else { return nil }
        return (current.reduce(0) { $0 + $1.total }, reference.reduce(0) { $0 + $1.total }, comparison.atThisPoint)
    }

    /// Some of these days were locked before the allowance was written down.
    func missesAllowance(_ days: [Day], calendar: Calendar) -> Bool {
        guard let since = allowanceSince else { return days.contains(where: \.locked) }
        return days.contains { $0.locked && AllowanceLog.key($0.start, calendar: calendar) < since }
    }

    // MARK: When in the day

    /// Minutes in one stretch of a day.
    struct Slot: Equatable {
        var allowance = 0
        var given = 0
        var total: Int { allowance + given }
    }

    /// The four parts of a day, in hours. The hours after midnight are still
    /// the night of the evening before.
    enum DayPart: Int, CaseIterable {
        case morning, afternoon, evening, night
        var hours: Range<Int> {
            switch self {
            case .morning: 5..<12
            case .afternoon: 12..<18
            case .evening: 18..<22
            case .night: 22..<29
            }
        }
    }

    /// Each of a day's 24 hours. They add up to the day's own minutes.
    func hours(of day: StatsPeriod, now: Date, calendar: Calendar) -> [Slot] {
        guard let whole = days(of: day, now: now, calendar: calendar).first else { return [] }
        let hours = (0..<24).map { seconds(on: day.start, from: $0, to: $0 + 1, calendar: calendar) }
        let allowance = Self.minutes(hours.map(\.allowance), sum: whole.allowance)
        let given = Self.minutes(hours.map(\.given), sum: whole.given)
        return zip(allowance, given).map { Slot(allowance: $0, given: $1) }
    }

    /// Minutes in each part of a day.
    func parts(of start: Date, calendar: Calendar) -> [Int] {
        DayPart.allCases.map { part in
            var sum = seconds(on: start, from: part.hours.lowerBound, to: min(part.hours.upperBound, 24), calendar: calendar)
            if part.hours.upperBound > 24, let next = calendar.date(byAdding: .day, value: 1, to: start) {
                let later = seconds(on: next, from: 0, to: part.hours.upperBound - 24, calendar: calendar)
                sum = (sum.allowance + later.allowance, sum.given + later.given)
            }
            return Int(((sum.allowance + sum.given) / 60).rounded())
        }
    }

    /// Seconds used between two hours of a day, by the clock on the wall.
    private func seconds(on start: Date, from: Int, to: Int, calendar: Calendar) -> (allowance: Double, given: Double) {
        func moment(_ hour: Int) -> Date {
            hour < 24 ? calendar.date(bySettingHour: hour, minute: 0, second: 0, of: start) ?? start
                : calendar.date(byAdding: .day, value: 1, to: start) ?? start
        }
        let log = allowance[AllowanceLog.key(start, calendar: calendar)]
        let stretch = DateInterval(start: moment(from), end: max(moment(from), moment(to)))
        let given = uses.reduce(0) { $0 + Self.spread($1, calendar: calendar).share(of: $1.seconds, in: stretch) }
        return ((log?.used(from: from * 60, to: to * 60) ?? 0) * 60, given)
    }

    /// A phone reports given time after it was used: it was in use up to then,
    /// and on the day it's counted on.
    private static func spread(_ use: Use, calendar: Calendar) -> DateInterval {
        guard use.interval.duration == 0 else { return use.interval }
        let start = max(use.interval.start.addingTimeInterval(-use.seconds), calendar.startOfDay(for: use.interval.start))
        return DateInterval(start: start, end: use.interval.start)
    }

    /// Whole minutes that still add up: what rounding down leaves goes to the
    /// stretches it took the most from.
    private static func minutes(_ seconds: [Double], sum: Int) -> [Int] {
        var minutes = seconds.map { Int($0 / 60) }
        let order = seconds.indices.filter { seconds[$0] > 0 }.sorted {
            seconds[$0] / 60 - Double(minutes[$0]) > seconds[$1] / 60 - Double(minutes[$1])
        }
        for index in order.prefix(max(0, sum - minutes.reduce(0, +))) { minutes[index] += 1 }
        return minutes
    }

    // MARK: Requests

    struct Asked: Equatable {
        var asked = 0
        var yes = 0
        /// Minutes given, asked for or not.
        var given = 0
    }

    func asked(in period: StatsPeriod) -> Asked {
        var count = Asked()
        for ask in asks {
            if !ask.isGift, period.contains(ask.at) {
                count.asked += 1
                if ask.answer == .yes { count.yes += 1 }
            }
            if ask.answer == .yes, period.contains(ask.answeredAt ?? ask.at) { count.given += ask.given ?? 0 }
        }
        return count
    }

    /// Everyone who gave time in a period. One name can go on the green then.
    func givers(in period: StatsPeriod) -> Set<UUID> {
        // Time used today can have been given yesterday evening.
        Set(asks.filter { $0.answer == .yes && $0.at < period.end && $0.at >= period.start.addingTimeInterval(-86_400) }.map(\.holderID))
    }

    /// One line of a day's list.
    enum Moment: Equatable {
        case ask(Ask)
        case allowanceUsedUp(at: Date, minutes: Int)

        var at: Date {
            switch self {
            case .ask(let ask): return ask.at
            case .allowanceUsedUp(let at, _): return at
            }
        }
    }

    /// What happened on a day, newest first.
    func moments(on day: StatsPeriod, calendar: Calendar) -> [Moment] {
        var moments = asks.filter { day.contains($0.at) }.map(Moment.ask)
        if let log = allowance[AllowanceLog.key(day.start, calendar: calendar)], let minute = log.doneAt,
           let at = calendar.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: day.start) {
            moments.append(.allowanceUsedUp(at: at, minutes: log.used(by: minute)))
        }
        return moments.sorted { $0.at > $1.at }
    }
}
