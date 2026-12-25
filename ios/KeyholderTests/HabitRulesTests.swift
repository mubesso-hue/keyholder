import Foundation
import Testing
@testable import Keyholder

/// The habit test (TestFlight only): turning what Screen Time said into
/// minutes, returns and late nights, leaving out what can't be true, and
/// deciding when an app is becoming a habit.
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

    // MARK: What to ask for

    @Test func namesSurviveTheTrip() {
        #expect(HabitRules.eventName(app: 12, minutes: 20) == "habit.a12.20")
        #expect(HabitRules.event("habit.a12.20")?.app == 12)
        #expect(HabitRules.event("habit.a12.20")?.minutes == 20)
        let phone = HabitRules.event(HabitRules.eventName(app: nil, minutes: 60))
        #expect(phone != nil && phone?.app == nil && phone?.minutes == 60)
        #expect(HabitRules.event("allowance.used.15") == nil)
        #expect(HabitRules.lateEvent(HabitRules.lateEventName(app: 7)) == 7)
        #expect(HabitRules.lateEvent("habit.a7.15") == nil)
        #expect(HabitRules.event("late.a7") == nil)
    }

    @Test func aPlanSurvivesTheTrip() {
        let plan = HabitPlan(watched: [0, 1, 2, 5, 7, 8], coarse: [5, 20], close: [2, 7])
        #expect(plan.line == "5,20 2,7 0-2,5,7-8")
        #expect(HabitPlan(line: plan.line.split(separator: " ").map(String.init)) == plan)
        let none = HabitPlan(watched: [3], coarse: [20], close: [])
        #expect(HabitPlan(line: none.line.split(separator: " ").map(String.init)) == none)
    }

    @Test func signalsStayUnderTheLimitAndAlwaysIncludeTheHabitMark() {
        #expect(HabitRules.closeMarks.contains(HabitRules.habitMinutes))
        for apps in 1...400 {
            let room = HabitRules.room(apps: apps)
            #expect(room.coarse.contains(HabitRules.habitMinutes))
            #expect(room.close <= min(apps, HabitRules.maxClose))
            let total = HabitRules.phoneMarks.count + min(apps, HabitRules.maxNight)
                + room.close * HabitRules.closeMarks.count + (apps - room.close) * room.coarse.count
            #expect(total <= HabitRules.maxEvents, "\(apps) apps")
        }
        #expect(HabitRules.room(apps: 30).close == 10)
        #expect(HabitRules.room(apps: 104) == (coarse: [5, 20], close: 6))
        #expect(HabitRules.room(apps: 223) == (coarse: [20], close: 5))
    }

    @Test func theMostUsedAppsAreCountedClosely() {
        let days = [HabitDay(apps: [1: 5, 2: 60, 9: 120]), HabitDay(apps: [1: 60, 3: 20], late: [4])]
        #expect(HabitRules.nearest(days, among: [1, 2, 3, 4]) == [1, 2, 3, 4])
    }

    // MARK: What to believe

    @Test func ordinaryUseCounts() {
        let day = day([
            line(at(8, 0), "start 100 440 past"),
            line(at(9, 0), "habit.a1.5"), line(at(9, 20), "habit.a1.20"),
            line(at(12, 0), "habit.a2.5"), line(at(12, 1), "habit.phone.45"),
        ])
        #expect(day.apps == [1: 20, 2: 5])
        #expect(day.phone == 45)
        #expect(day.ignored == 0 && day.returns.isEmpty && day.counted)
    }

    @Test func timeFromBeforeTheStartArrivesAtOnceAndCounts() {
        let day = day([
            line(at(20, 0), "start 100 440 past"),
            line(at(20, 0, 4), "habit.a1.5"), line(at(20, 0, 4), "habit.a1.60"), line(at(20, 0, 5), "habit.a1.20"),
        ])
        #expect(day.apps == [1: 60])
        #expect(day.ignored == 0)
        #expect(day.returns.isEmpty)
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
        #expect(day.apps.isEmpty && day.phone == 0)
        #expect(day.ignored == 2)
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
        #expect(day.apps == [1: 20] && day.ignored == 0 && day.returns.isEmpty)
    }

    @Test func beforeIOS174CountingBeginsAtTheStart() {
        let day = day([line(at(18, 0), "start 100 440 fresh"), line(at(18, 5), "habit.a1.60")])
        #expect(day.apps.isEmpty)
        #expect(day.ignored == 1)
    }

    // MARK: Returns

    @Test func oneLongSittingHasNoReturns() {
        // Signals up to a minute and a half late don't look like leaving.
        let late = [0, 40, 10, 90, 0, 75, 20, 5, 60, 30]
        let day = day((1...30).map { line(at(9, $0, late[$0 % 10]), "habit.a1.\($0)") })
        #expect(day.apps == [1: 30])
        #expect(day.returns.isEmpty)
    }

    @Test func comingBackCounts() {
        // A minute, then away for twenty: nine times.
        let day = day((1...10).map { line(at(9, 0).addingTimeInterval(Double($0) * 1200), "habit.a1.\($0)") })
        #expect(day.returns == [1: 9])
        // Two drives of ten minutes: one return.
        let drives = (1...10).map { line(at(8, $0), "habit.a2.\($0)") } + (11...20).map { line(at(18, $0), "habit.a2.\($0)") }
        #expect(self.day(drives).returns == [2: 1])
    }

    @Test func startingAgainDoesNotInventReturns() {
        let day = day((1...3).map { line(at(9, $0), "habit.a1.\($0)") }
            + [line(at(15, 0), "start 100 440 past")]
            + (1...3).map { line(at(15, 0, 5 + $0), "habit.a1.\($0)") }
            + [line(at(15, 1), "plan 5,20 1 0-9")])
        #expect(day.apps == [1: 3])
        #expect(day.returns.isEmpty && day.ignored == 0)
        #expect(day.plan.close == [1])
    }

    // MARK: Late nights

    @Test func fifteenMinutesAfterTenIsLate() {
        let day = day([line(at(22, 40), "late.a1"), line(at(25, 10), "late.a2"), line(at(25, 11), "late.a2")])
        #expect(day.late == [1, 2])
        #expect(day.ignored == 0)
    }

    @Test func lateAlertsThatCannotBeTrueAreIgnored() {
        // Five past ten is too soon; and by 22:20 two apps can't both have had 15 minutes.
        #expect(day([line(at(22, 5), "late.a1")]).late.isEmpty)
        let two = day([line(at(22, 20), "late.a1"), line(at(22, 20, 1), "late.a2")])
        #expect(two.late == [1] && two.ignored == 1)
    }

    // MARK: The habit

    /// Days, yesterday first. App 1 is counted closely, app 2 isn't.
    private func days(_ count: Int, _ minutes: Int, returns: Int = 0, late: Bool = false) -> [HabitDay] {
        Array(repeating: HabitDay(counted: true, apps: minutes > 0 ? [1: minutes, 2: minutes] : [:],
                                  returns: returns > 0 ? [1: returns] : [:], late: late ? [1] : [],
                                  plan: HabitPlan(watched: [1, 2], coarse: [5, 20], close: [1])), count: count)
    }

    @Test func timeAloneIsNeverAHabit() {
        let verdict = HabitRules.judge(1, days(21, 60))
        #expect(verdict.isRegular)
        #expect(verdict.signs.isEmpty && !verdict.isHabit)
    }

    @Test func regularUseAndTwoSignsMakeAHabit() {
        let week = days(4, 20, returns: 9, late: true) + days(3, 0)
        let verdict = HabitRules.judge(1, week)
        #expect(verdict.regularDays == 4 && verdict.returns == 9 && verdict.lateNights == 4)
        #expect(verdict.signs == [.returns, .late] && verdict.isHabit)
        // One sign isn't enough, and neither are two signs without the time.
        #expect(!HabitRules.judge(1, days(7, 20, returns: 9)).isHabit)
        #expect(!HabitRules.judge(1, days(3, 20, returns: 9, late: true) + days(4, 5, returns: 9)).isHabit)
        // An eighth day is too long ago.
        #expect(!HabitRules.judge(1, days(3, 20, returns: 9, late: true) + days(4, 0) + days(7, 20, returns: 9, late: true)).isHabit)
    }

    @Test func returnsNeedFourDaysCountedClosely() {
        #expect(HabitRules.judge(2, days(7, 20, returns: 9)).returns == nil)
        #expect(HabitRules.judge(1, days(3, 20, returns: 9)).returns == nil)
        // The fourth best day is what counts.
        #expect(HabitRules.judge(1, days(3, 20, returns: 20) + days(4, 20, returns: 2)).returns == 2)
    }

    @Test func climbingComparesTwoWeeks() {
        let climbing = HabitRules.judge(1, days(7, 25) + days(7, 7))
        #expect(climbing.change == .init(before: 5, after: 20, steps: HabitRules.steps))
        #expect(climbing.signs == [.climbing])
        #expect(HabitRules.judge(1, days(7, 25) + days(7, 25)).change?.climbs == false)
        #expect(HabitRules.judge(1, days(7, 25) + days(3, 7)).change == nil)
        // One wild day isn't a climb.
        #expect(HabitRules.judge(1, days(1, 120) + days(6, 7) + days(7, 7)).change?.climbs == false)
    }

    @Test func onlyMarksBothWeeksHadAreCompared() {
        // Build 31 only knew 5 and 20: reaching an hour now isn't a climb from 20.
        var before = days(7, 20)
        for index in before.indices { before[index].plan = HabitPlan(watched: [1, 2], coarse: [5, 20], close: []) }
        let change = HabitRules.judge(1, days(7, 60) + before).change
        #expect(change == .init(before: 20, after: 20, steps: [5, 20]))
    }

    @Test func risingAfterALock() {
        // Locked eight days ago: seven days since, a week before.
        let rising = HabitRules.judge(1, days(7, 25) + days(1, 0) + days(7, 7), lockedDaysAgo: 8)
        #expect(rising.lock == .since(.init(before: 5, after: 20, steps: HabitRules.steps)))
        #expect(rising.signs.contains(.afterLock))
        #expect(HabitRules.judge(1, days(21, 25), lockedDaysAgo: 3).lock == .tooEarly)
        #expect(HabitRules.judge(1, days(21, 25), lockedDaysAgo: 15).lock == HabitVerdict.Lock.none)
        #expect(HabitRules.judge(1, days(21, 25)).lock == HabitVerdict.Lock.none)
    }

    // MARK: Build 31

    @Test func daysFromBuild31StillRead() {
        let log = HabitLog(text: [line(at(8, 0), "start 223 486 past"), line(at(9, 0), "habit.a200.20")].joined(separator: "\n"))
        let day = HabitRules.day(log, dayStart: midnight)
        #expect(day.counted && day.apps == [200: 20])
        #expect(day.plan == HabitPlan(watched: Set(0..<223), coarse: [5, 20], close: []))
        // Its other days say nothing about what was counted: the day before does.
        let next = HabitRules.day(HabitLog(text: line(at(0, 0), "began")), dayStart: midnight, carrying: day.plan)
        #expect(next.counted && next.plan == day.plan)
    }

    // MARK: Words

    @Test func words() {
        #expect(HabitRules.range(20, marks: [5, 20, 60]) == "20 min to 1 h")
        #expect(HabitRules.range(5, marks: [5, 20, 60]) == "5 to 20 min")
        #expect(HabitRules.range(60, marks: [5, 20, 60]) == "over 1 h")
        #expect(HabitRules.range(0, marks: [15, 30]) == "under 15 min")
        #expect(HabitRules.range(75, marks: [75, 90]) == "1 h 15 to 1 h 30")
        let verdict = HabitRules.judge(1, days(4, 20, returns: 9, late: true))
        #expect(HabitRules.message(verdict) == "You keep going back to it, and use it late on 4 of 7 nights. Tap to see which one.")
    }
}
