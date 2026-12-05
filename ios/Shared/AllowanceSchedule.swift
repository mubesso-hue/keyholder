import Foundation

/// The daily allowance for each day of the week, in minutes. Most blocks have
/// the same every day; a keyholder can also give, say, more at weekends.
struct AllowanceSchedule: Equatable {
    /// Seven amounts, Monday first.
    var days: [Int]

    /// `days` from the server when it's a real week, otherwise `minutes` every day.
    init(minutes: Int, days: [Int]? = nil) {
        if let days, days.count == 7 {
            self.days = days.map { max(0, $0) }
        } else {
            self.days = Array(repeating: max(0, minutes), count: 7)
        }
    }

    init(weekdays: Int, weekend: Int) {
        days = Array(repeating: max(0, weekdays), count: 5) + Array(repeating: max(0, weekend), count: 2)
    }

    /// 0 for Monday … 6 for Sunday, by the phone's calendar.
    static func dayIndex(of date: Date = Date(), calendar: Calendar = .current) -> Int {
        (calendar.component(.weekday, from: date) + 5) % 7
    }

    func minutes(on date: Date = Date(), calendar: Calendar = .current) -> Int {
        days[Self.dayIndex(of: date, calendar: calendar)]
    }

    var biggest: Int { days.max() ?? 0 }
    var smallest: Int { days.min() ?? 0 }
    var isOff: Bool { biggest == 0 }
    var isUniform: Bool { biggest == smallest }

    /// Monday to Friday alike, and Saturday and Sunday alike.
    var isWeekdaysAndWeekend: Bool {
        days[0..<5].allSatisfy { $0 == days[0] } && days[5] == days[6]
    }

    /// What's stored and sent: nothing when every day is the same.
    var storedDays: [Int]? { isUniform ? nil : days }

    /// No day has more than in `other`. That much the locked person may set alone.
    func isAtMost(_ other: AllowanceSchedule) -> Bool {
        zip(days, other.days).allSatisfy { $0 <= $1 }
    }
}
