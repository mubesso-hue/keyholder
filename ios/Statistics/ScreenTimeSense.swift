import Foundation

/// What a week's or a month's screen time amounts to: "3 whole days", "1 hour
/// in 5 you were awake", "48 whole days a year". Nothing but Foundation, like
/// StatsPeriod.swift, so the arithmetic is checked in Checks/StatsCheck.
struct ScreenTimeSense: Equatable {
    /// Nobody told the app when they sleep: eight hours a night for everyone,
    /// and the page says so.
    static let sleep = 8 * 60
    static let awake = 24 * 60 - sleep
    /// One heavy day would make a wild year: a week of finished days first.
    static let daysForPace = 7

    /// Part of the hours awake, as a fraction people say: 2 of every 3.
    struct Share: Equatable {
        enum Closeness { case exactly, almost, moreThan, lessThan }
        let part: Int
        let of: Int
        let closeness: Closeness

        private static let said = (2...10).map { (1, $0) } + [(2, 5), (3, 5), (2, 3), (3, 4)]

        init(part: Int, of: Int, closeness: Closeness) {
            self.part = part
            self.of = of
            self.closeness = closeness
        }

        init?(_ fraction: Double) {
            guard fraction > 0 else { return nil }
            func distance(_ said: (Int, Int)) -> Double { abs(log(fraction * Double(said.1) / Double(said.0))) }
            guard let (part, of) = Self.said.min(by: { distance($0) < distance($1) }) else { return nil }
            self.part = part
            self.of = of
            switch fraction * Double(of) / Double(part) {
            case ..<0.85: closeness = .lessThan
            case ..<0.97: closeness = .almost
            case ...1.03: closeness = .exactly
            default: closeness = .moreThan
            }
        }
    }

    enum Headline: Equatable {
        /// Whole days, day and night, never rounded up: "almost 3" when close.
        case days(Int, almost: Bool)
        case share(Share)
    }

    enum Support: Equatable {
        case share(Share)
        case almostOneDay
        /// Whole days in a year at this rate.
        case pace(Int)
    }

    let headline: Headline
    let support: Support?
    /// The week or month isn't over.
    let soFar: Bool

    /// Nil for a day, and while there's nothing fair to say: before the first
    /// day of the period is over.
    static func make(_ figures: ScreenTimeFigures, period: StatsPeriod, now: Date,
                     calendar: Calendar = StatsPeriod.calendar) -> ScreenTimeSense? {
        guard period.span != .day, let total = figures.total else { return nil }
        let share = finished(figures, period: period, now: now, calendar: calendar).flatMap {
            Share(Double($0.minutes) / Double($0.days * awake))
        }
        var pace: Support?
        if period.span == .month, let done = finished(figures, period: period, now: now, calendar: calendar), done.days >= daysForPace {
            let days = Int((Double(done.minutes) / Double(done.days) * 365 / 1440).rounded())
            if days > 1 { pace = .pace(days) }
        }
        let soFar = period.contains(now)
        // A tenth of a day short of the next one.
        let almost = total % 1440 >= 1296
        if total >= 1440 {
            return ScreenTimeSense(headline: .days(total / 1440 + (almost ? 1 : 0), almost: almost),
                                   support: pace ?? share.map(Support.share), soFar: soFar)
        }
        guard let share else { return nil }
        return ScreenTimeSense(headline: .share(share), support: pace ?? (almost ? .almostOneDay : nil), soFar: soFar)
    }

    /// Days that are over, from the first one iOS still has numbers for: it
    /// forgets old days, and those would pass for days without a phone.
    private static func finished(_ figures: ScreenTimeFigures, period: StatsPeriod, now: Date,
                                 calendar: Calendar) -> (minutes: Int, days: Int)? {
        let today = calendar.startOfDay(for: now)
        let over = zip(period.days(calendar: calendar), figures.days).filter { $0.0 < today }.map { $0.1 ?? 0 }
        let counted = over.drop { $0 == 0 }
        return counted.isEmpty ? nil : (counted.reduce(0, +), counted.count)
    }
}
