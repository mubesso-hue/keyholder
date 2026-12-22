import Foundation

/// One focus time: the days it starts on and its hours, in the phone's time
/// zone. Stored on the server as {"days": [...], "start": m, "end": m}.
struct FocusWindow: Codable, Equatable, Hashable {
    /// 0 for Monday … 6 for Sunday, like `AllowanceSchedule.dayIndex`.
    var days: Set<Int>
    /// Minutes after midnight.
    var start: Int
    /// Minutes after midnight. At or before `start`, it ends the next day.
    var end: Int

    static let everyDay: Set<Int> = Set(0...6)
    static let weekdays: Set<Int> = Set(0...4)
    static let weekend: Set<Int> = [5, 6]

    var crossesMidnight: Bool { end <= start }
    /// How long it lasts, in minutes.
    var length: Int { (end - start + 1440) % 1440 }
    var isValid: Bool {
        !days.isEmpty && days.isSubset(of: Self.everyDay)
            && (0..<1440).contains(start) && (0..<1440).contains(end)
            && length >= FocusSchedule.minimumMinutes
    }

    private enum CodingKeys: String, CodingKey { case days, start, end }

    init(days: Set<Int>, start: Int, end: Int) {
        self.days = days
        self.start = start
        self.end = end
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        days = Set(try c.decode([Int].self, forKey: .days))
        start = try c.decode(Int.self, forKey: .start)
        end = try c.decode(Int.self, forKey: .end)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(days.sorted(), forKey: .days)
        try c.encode(start, forKey: .start)
        try c.encode(end, forKey: .end)
    }
}

/// The person's focus times: while one is going on, every blocked app stays
/// shut, whatever allowance or given time is left. Only matters while locked.
///
/// Compiled into every target, so it uses Foundation only.
struct FocusSchedule: Codable, Equatable {
    var on: Bool
    var windows: [FocusWindow]

    static let off = FocusSchedule(on: false, windows: [])
    static let maxWindows = 6
    static let minimumMinutes = 15

    /// The moments of the day offered as one tap, every day.
    enum Moment: String, CaseIterable, Identifiable {
        case morning, afternoon, evening, night
        var id: String { rawValue }
        var window: FocusWindow {
            switch self {
            case .morning: return FocusWindow(days: FocusWindow.everyDay, start: 8 * 60, end: 12 * 60)
            case .afternoon: return FocusWindow(days: FocusWindow.everyDay, start: 13 * 60, end: 18 * 60)
            case .evening: return FocusWindow(days: FocusWindow.everyDay, start: 19 * 60, end: 22 * 60)
            case .night: return FocusWindow(days: FocusWindow.everyDay, start: 22 * 60, end: 7 * 60)
            }
        }
    }

    /// On, with at least one focus time.
    var isActiveSetting: Bool { on && !windows.isEmpty }

    /// Every focus time overlapping [from, to], whole, sorted, and joined where
    /// they touch or overlap. Empty when off.
    func intervals(from: Date, to: Date, calendar: Calendar = .current) -> [DateInterval] {
        guard isActiveSetting, to >= from else { return [] }
        var found: [DateInterval] = []
        let first = calendar.startOfDay(for: from)
        let last = calendar.startOfDay(for: to)
        var day = calendar.date(byAdding: .day, value: -1, to: first) ?? first
        let stop = calendar.date(byAdding: .day, value: 1, to: last) ?? last
        while day <= stop {
            let index = AllowanceSchedule.dayIndex(of: day, calendar: calendar)
            for window in windows where window.days.contains(index) {
                guard let start = Self.wallClock(window.start, on: day, calendar: calendar),
                      let endDay = window.crossesMidnight ? calendar.date(byAdding: .day, value: 1, to: day) : day,
                      let end = Self.wallClock(window.end, on: endDay, calendar: calendar),
                      end > start else { continue }
                let interval = DateInterval(start: start, end: end)
                if interval.end >= from && interval.start <= to { found.append(interval) }
            }
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        found.sort { $0.start < $1.start }
        var joined: [DateInterval] = []
        for interval in found {
            if let previous = joined.last, interval.start <= previous.end {
                joined[joined.count - 1] = DateInterval(start: previous.start, end: max(previous.end, interval.end))
            } else {
                joined.append(interval)
            }
        }
        return joined
    }

    /// The focus time going on at `date`, joined with any that follow on
    /// without a break (9-12 then 12-14 ends at 14:00), as the server does.
    func current(at date: Date, calendar: Calendar = .current) -> DateInterval? {
        intervals(from: date, to: date.addingTimeInterval(2 * 86_400), calendar: calendar)
            .first { $0.start <= date && date < $0.end }
    }

    func isActive(at date: Date, calendar: Calendar = .current) -> Bool {
        current(at: date, calendar: calendar) != nil
    }

    /// The next focus time to start after `date`, within a week.
    func next(after date: Date, calendar: Calendar = .current) -> DateInterval? {
        let horizon = date.addingTimeInterval(8 * 86_400)
        return intervals(from: date, to: horizon, calendar: calendar).first { $0.start > date }
    }

    /// Seconds of focus between `from` and `to`.
    func overlap(from: Date, to: Date, calendar: Calendar = .current) -> TimeInterval {
        intervals(from: from, to: to, calendar: calendar).reduce(0) { total, interval in
            let start = max(interval.start, from)
            let end = min(interval.end, to)
            return total + max(0, end.timeIntervalSince(start))
        }
    }

    /// Minutes after midnight when a focus time starts or ends: the moments
    /// Screen Time has to wake the monitor extension.
    var boundaries: Set<Int> {
        guard isActiveSetting else { return [] }
        return Set(windows.flatMap { [$0.start, $0.end] })
    }

    /// `minutes` after midnight on `day`, by the wall clock (so 9:00 stays
    /// 9:00 on the days clocks change).
    static func wallClock(_ minutes: Int, on day: Date, calendar: Calendar = .current) -> Date? {
        calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: calendar.startOfDay(for: day))
    }
}

/// Screen Time wakes the monitor extension at each focus boundary with one
/// daily interval per boundary minute. Apple wants intervals of 15 minutes or
/// more within the day, so a boundary late in the evening is the end of its
/// interval instead of the start.
enum FocusTrigger {
    static let prefix = "focus."
    static let length = 15
    static let lastStart = 23 * 60 + 59 - length

    /// "focus.0930" for 9:30.
    static func name(_ minute: Int) -> String {
        String(format: "%@%02d%02d", prefix, minute / 60, minute % 60)
    }

    /// 570 for "focus.0930".
    static func minute(_ name: String) -> Int? {
        guard name.hasPrefix(prefix) else { return nil }
        let digits = name.dropFirst(prefix.count)
        guard digits.count == 4, let value = Int(digits) else { return nil }
        let minute = (value / 100) * 60 + value % 100
        return (0..<1440).contains(minute) ? minute : nil
    }

    /// The interval that wakes the extension at `minute`, in minutes after
    /// midnight, and whether the boundary is its start (else its end).
    static func interval(for minute: Int) -> (start: Int, end: Int, wakesAtStart: Bool) {
        minute <= lastStart
            ? (minute, minute + length, true)
            : (minute - length, minute, false)
    }
}
