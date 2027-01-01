import Foundation

/// The statistics page's words: lengths of time, dates and comparisons.
enum StatsWords {
    /// "0 min", "45 min", "3 h 35 min".
    static func length(_ minutes: Int) -> String {
        if minutes < 60 { return "\(max(minutes, 0)) min" }
        return minutes % 60 == 0 ? "\(minutes / 60) h" : "\(minutes / 60) h \(minutes % 60) min"
    }

    /// Above a bar: "30m", "1h", "1h15".
    static func short(_ minutes: Int) -> String {
        let h = minutes / 60, m = minutes % 60
        if h == 0 { return "\(m)m" }
        return m == 0 ? "\(h)h" : String(format: "%dh%02d", h, m)
    }

    /// "35 min less than last Wednesday at this time". Never "saved", never a
    /// score: more and less are said the same way.
    static func comparison(_ current: Int, with reference: Int, period: StatsPeriod, atThisPoint: Bool,
                           calendar: Calendar = StatsPeriod.calendar) -> String {
        let other = other(for: period, atThisPoint: atThisPoint, calendar: calendar)
        let difference = current - reference
        if difference == 0 { return String(localized: "The same as \(other)") }
        return difference < 0
            ? String(localized: "\(length(-difference)) less than \(other)")
            : String(localized: "\(length(difference)) more than \(other)")
    }

    private static func other(for period: StatsPeriod, atThisPoint: Bool, calendar: Calendar) -> String {
        let reference = period.reference(calendar: calendar)
        switch period.span {
        case .day:
            let day = reference.start.formatted(.dateTime.weekday(.wide))
            return atThisPoint ? String(localized: "last \(day) at this time") : String(localized: "the \(day) before")
        case .week:
            return atThisPoint ? String(localized: "last week at this point") : String(localized: "the week before")
        case .month:
            let month = reference.start.formatted(.dateTime.month(.wide))
            return atThisPoint ? String(localized: "\(month) at this point") : String(localized: "the month of \(month)")
        }
    }

    /// "Wednesday, December 23", "December 21 – 27", "December". It stands
    /// alone, so it starts with a capital in French too: "Décembre".
    static func title(_ period: StatsPeriod, now: Date, calendar: Calendar = StatsPeriod.calendar) -> String {
        capitalized(date(period, now: now, calendar: calendar))
    }

    private static func date(_ period: StatsPeriod, now: Date, calendar: Calendar) -> String {
        let thisYear = calendar.isDate(period.start, equalTo: now, toGranularity: .year)
        switch period.span {
        case .day:
            return period.start.formatted(.dateTime.weekday(.wide).day().month(.wide))
        case .week:
            let last = calendar.date(byAdding: .day, value: -1, to: period.end) ?? period.end
            return (period.start..<last).formatted(.interval.day().month(.wide))
        case .month:
            return thisYear ? period.start.formatted(.dateTime.month(.wide))
                : period.start.formatted(.dateTime.month(.wide).year())
        }
    }

    /// The screen time card's sentence, as a title: "That's *3 whole days,*\nday and night."
    static func headline(_ sense: ScreenTimeSense) -> String {
        switch sense.headline {
        case .days(let count, let almost):
            let days = count == 1 ? String(localized: "1 whole day") : String(localized: "\(count) whole days")
            let words = almost ? String(localized: "almost \(days)") : days
            return sense.soFar ? String(localized: "That’s *\(words)*\nso far.")
                : String(localized: "That’s *\(words),*\nday and night.")
        case .share(let share):
            let words = words(share)
            return sense.soFar ? String(localized: "That’s *\(words)*\nyou were awake so far.")
                : String(localized: "That’s *\(words)*\nyou were awake.")
        }
    }

    /// "Almost 2 of every 3 hours you were awake."
    static func sentence(_ share: ScreenTimeSense.Share) -> String {
        capitalized(String(localized: "\(words(share)) you were awake."))
    }

    private static func words(_ share: ScreenTimeSense.Share) -> String {
        let hours = share.part == 1 ? String(localized: "1 hour in \(share.of)")
            : String(localized: "\(share.part) of every \(share.of) hours")
        return switch share.closeness {
        case .exactly: hours
        case .almost: String(localized: "almost \(hours)")
        case .moreThan: String(localized: "more than \(hours)")
        case .lessThan: String(localized: "less than \(hours)")
        }
    }

    private static func capitalized(_ words: String) -> String {
        words.prefix(1).localizedUppercase + words.dropFirst()
    }

    // MARK: Hours

    /// Whether this phone says "1 PM" rather than "13".
    static var saysPM: Bool {
        DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: .current)?.contains("a") ?? false
    }

    /// Under a bar: "8", "12", "2", or "14".
    static func hourNumber(_ hour: Int) -> String {
        saysPM ? "\((hour + 11) % 12 + 1)" : "\(hour % 24)"
    }

    /// "9 – 10 PM", "11 PM – 12 AM", "21 h – 22 h". Hours past 24 are the next day's.
    static func hours(_ from: Int, _ to: Int) -> String {
        let end = to % 24
        guard saysPM, (from < 12) == (end < 12), from < end else { return "\(hour(from)) – \(hour(end))" }
        return "\(hourNumber(from)) – \(hour(end))"
    }

    private static func hour(_ hour: Int) -> String {
        // Any day without a change of clocks.
        let day = DateComponents(calendar: StatsPeriod.calendar, year: 2026, month: 1, day: 15, hour: hour).date ?? Date()
        return day.formatted(.dateTime.hour())
    }

    /// M T W T F S S, from Monday.
    static func weekdayLetters(calendar: Calendar = StatsPeriod.calendar) -> [String] {
        let letters = calendar.veryShortStandaloneWeekdaySymbols
        return Array(letters[1...]) + [letters[0]]
    }
}
