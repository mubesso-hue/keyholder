import Foundation
import Testing
@testable import Keyholder

/// The allowance can differ by day. The phone picks today's amount by its own calendar.
@Suite("Allowance by day")
struct AllowanceScheduleTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Paris")!
        return calendar
    }()

    /// December 2026: the 4th is a Friday, the 5th a Saturday, the 7th a Monday.
    private func day(_ d: Int, hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: d, hour: hour))!
    }

    @Test func mondayIsFirst() {
        #expect(AllowanceSchedule.dayIndex(of: day(7), calendar: calendar) == 0)
        #expect(AllowanceSchedule.dayIndex(of: day(4), calendar: calendar) == 4)
        #expect(AllowanceSchedule.dayIndex(of: day(5), calendar: calendar) == 5)
        #expect(AllowanceSchedule.dayIndex(of: day(6), calendar: calendar) == 6)
    }

    @Test func weekendGetsItsOwnAmount() {
        let week = AllowanceSchedule(weekdays: 30, weekend: 120)
        #expect(week.minutes(on: day(4), calendar: calendar) == 30)
        #expect(week.minutes(on: day(5), calendar: calendar) == 120)
        #expect(week.minutes(on: day(6, hour: 23), calendar: calendar) == 120)
        #expect(week.minutes(on: day(7, hour: 0), calendar: calendar) == 30)
        #expect(week.isWeekdaysAndWeekend && !week.isUniform)
        #expect(week.storedDays == [30, 30, 30, 30, 30, 120, 120])
        #expect(week.summary == "30 min · 2 h weekends")
        #expect(AllowanceSchedule(weekdays: 0, weekend: 60).summary == "1 h weekends only")
        #expect(AllowanceSchedule(weekdays: 45, weekend: 0).summary == "45 min weekdays only")
    }

    @Test func sameEveryDayIsStoredAsOneAmount() {
        let week = AllowanceSchedule(minutes: 45)
        #expect(week.isUniform && week.storedDays == nil)
        #expect(week == AllowanceSchedule(minutes: 0, days: Array(repeating: 45, count: 7)))
        #expect(AllowanceSchedule(minutes: 45, days: [1, 2]).days == Array(repeating: 45, count: 7))
        #expect(AllowanceSchedule(minutes: 0).isOff)
    }

    @Test func onlyLoweringIsTheLockedPersonsCall() {
        let now = AllowanceSchedule(weekdays: 30, weekend: 120)
        #expect(AllowanceSchedule(weekdays: 30, weekend: 60).isAtMost(now))
        #expect(AllowanceSchedule(minutes: 0).isAtMost(now))
        #expect(!AllowanceSchedule(weekdays: 45, weekend: 60).isAtMost(now))
    }
}
