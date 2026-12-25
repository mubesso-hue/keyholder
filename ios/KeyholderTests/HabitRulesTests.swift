import Foundation
import Testing
@testable import Keyholder

/// The habit test (TestFlight only): turning what Screen Time said into
/// minutes, leaving out alerts that can't be true, and the habit rule.
@Suite("Habit test rules")
struct HabitRulesTests {
    private let midnight = Date(timeIntervalSince1970: 1_798_153_200)

    private func at(_ hour: Int, _ minute: Int, _ second: Int = 0) -> Date {
        midnight.addingTimeInterval(TimeInterval(hour * 3600 + minute * 60 + second))
    }

    private func line(_ date: Date, _ what: String) -> String { "\(Int(date.timeIntervalSince1970)) \(what)" }

    private func day(_ lines: [String]) -> HabitDay {
        HabitRules.day(HabitLog(text: lines.joined(separator: "\n")), dayStart: midnight)
    }

    @Test func namesSurviveTheTrip() {
        #expect(HabitRules.eventName(app: 12, minutes: 20) == "habit.a12.20")
        #expect(HabitRules.event("habit.a12.20")?.app == 12)
        #expect(HabitRules.event("habit.a12.20")?.minutes == 20)
        let phone = HabitRules.event(HabitRules.eventName(app: nil, minutes: 60))
        #expect(phone != nil && phone?.app == nil && phone?.minutes == 60)
        #expect(HabitRules.event("allowance.used.15") == nil)
    }

    @Test func alertsStayUnderTheLimitAndAlwaysIncludeTheHabitMark() {
        for apps in 1...400 {
            let marks = HabitRules.marks(apps: apps)
            #expect(marks.contains(HabitRules.habitMinutes))
            #expect(marks == marks.sorted())
            if apps <= 230 { #expect(marks.count * apps + HabitRules.phoneMarks.count <= HabitRules.maxEvents) }
        }
        #expect(HabitRules.marks(apps: 40).count == 8)
        #expect(HabitRules.marks(apps: 150) == [5, 20, 60])
    }

    @Test func ordinaryUseCounts() {
        let day = day([
            line(at(8, 0), "start 100 440 past"),
            line(at(9, 0), "habit.a1.5"), line(at(9, 20), "habit.a1.20"),
            line(at(12, 0), "habit.a2.5"), line(at(12, 1), "habit.phone.45"),
        ])
        #expect(day == HabitDay(phone: 45, apps: [1: 20, 2: 5], ignored: 0))
    }

    @Test func timeFromBeforeTheStartArrivesAtOnceAndCounts() {
        let day = day([
            line(at(20, 0), "start 100 440 past"),
            line(at(20, 0, 4), "habit.a1.5"), line(at(20, 0, 4), "habit.a1.60"), line(at(20, 0, 5), "habit.a1.20"),
        ])
        #expect(day.apps == [1: 60])
        #expect(day.ignored == 0)
    }

    @Test func aBurstOutOfNowhereIsIgnored() {
        let day = day([
            line(at(8, 0), "start 100 440 past"),
            line(at(15, 0, 1), "habit.a1.5"), line(at(15, 0, 1), "habit.a1.20"), line(at(15, 0, 2), "habit.a1.60"),
        ])
        #expect(day.apps.isEmpty)
        #expect(day.ignored == 3)
    }

    @Test func moreThanTheDaySoFarIsIgnored() {
        let day = day([line(at(0, 0, 30), "habit.a1.60"), line(at(0, 0, 30), "habit.phone.45")])
        #expect(day == HabitDay(phone: 0, apps: [:], ignored: 2))
    }

    @Test func aJumpFasterThanTheClockIsIgnoredAndLaterMarksStillCount() {
        let day = day([
            line(at(10, 0), "habit.a1.5"),
            line(at(10, 10), "habit.a1.60"),
            line(at(12, 0), "habit.a1.60"),
        ])
        #expect(day.apps == [1: 60])
        #expect(day.ignored == 1)
    }

    @Test func aSecondDeliveryChangesNothing() {
        let day = day([line(at(10, 0), "habit.a1.20"), line(at(10, 0, 1), "habit.a1.20")])
        #expect(day == HabitDay(phone: 0, apps: [1: 20], ignored: 0))
    }

    @Test func beforeIOS174CountingBeginsAtTheStart() {
        let day = day([line(at(18, 0), "start 100 440 fresh"), line(at(18, 5), "habit.a1.60")])
        #expect(day.apps.isEmpty)
        #expect(day.ignored == 1)
    }

    @Test func fourDaysOutOfSevenMakeAHabit() {
        let often = HabitDay(phone: 0, apps: [1: 20, 2: 60], ignored: 0)
        let once = HabitDay(phone: 0, apps: [1: 45, 2: 5], ignored: 0)
        #expect(HabitRules.forming([often, once, once, often]) == [1: 4])
        #expect(HabitRules.forming([often, once, once]).isEmpty)
        // An eighth day is too long ago.
        #expect(HabitRules.forming([often, often, often] + Array(repeating: HabitDay(), count: 4) + [often]).isEmpty)
    }

    @Test func words() {
        #expect(HabitRules.range(20, marks: [5, 20, 60]) == "20 min to 1 h")
        #expect(HabitRules.range(5, marks: [5, 20, 60]) == "5 to 20 min")
        #expect(HabitRules.range(60, marks: [5, 20, 60]) == "over 1 h")
        #expect(HabitRules.range(0, marks: [15, 30]) == "under 15 min")
        #expect(HabitRules.range(75, marks: [75, 90]) == "1 h 15 to 1 h 30")
    }
}
