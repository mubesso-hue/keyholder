import Foundation
import Testing
@testable import Keyholder

/// What the widgets say, now and hours ahead. They are drawn in advance, so a
/// wrong rule here would show a wrong lock with nobody there to correct it.
@Suite("What the widgets say")
struct LockStatusTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Paris")!
        return calendar
    }

    /// Tuesday 12 January 2027.
    private func at(_ hour: Int, _ minute: Int = 0, second: Int = 0, day: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: 2027, month: 1, day: day, hour: hour, minute: minute, second: second))!
    }

    private func locked(_ change: (inout LockFacts) -> Void = { _ in }) -> LockFacts {
        var facts = LockFacts()
        facts.locked = true
        facts.holder = "Sam"
        facts.readAt = at(12)
        change(&facts)
        return facts
    }

    private func status(_ facts: LockFacts, _ date: Date) -> LockStatus { facts.status(at: date, calendar: calendar) }

    @Test("Without a lock, nothing else counts")
    func notLocked() {
        var facts = locked { $0.allowanceOn = true; $0.allowanceToday = 30 }
        facts.locked = false
        #expect(status(facts, at(12)) == .notLocked)
        #expect(facts.changes(from: at(12), to: at(23), calendar: calendar).isEmpty)
    }

    @Test("The allowance counts down, then the lock closes")
    func allowance() {
        var facts = locked { $0.allowanceOn = true; $0.allowanceToday = 45; $0.allowanceUsed = 15 }
        facts.allowanceWeek = AllowanceSchedule(minutes: 45)
        #expect(status(facts, at(12)) == .allowance(left: 30, of: 45))
        #expect(status(facts, at(12)).isOpen)
        facts.allowanceUsed = 45
        // Counted to the end but not closed yet: never "0 min".
        #expect(status(facts, at(12)) == .allowance(left: 1, of: 45))
        facts.allowanceDone = true
        #expect(status(facts, at(12)) == .locked)
        #expect(!status(facts, at(12)).isOpen)
    }

    @Test("After midnight the allowance is that day's, whole")
    func allowanceNextDay() {
        let facts = locked {
            $0.allowanceOn = true
            $0.allowanceToday = 45
            $0.allowanceDone = true
            // Tuesday 45, Wednesday 20, Thursday none.
            $0.allowanceWeek = AllowanceSchedule(minutes: 45, days: [45, 45, 20, 0, 45, 45, 45])
        }
        #expect(status(facts, at(23, 59)) == .locked)
        #expect(status(facts, at(0, 0, day: 13)) == .allowance(left: 20, of: 20))
        #expect(status(facts, at(9, 0, day: 14)) == .locked)
        #expect(facts.changes(from: at(12), to: at(1, 0, day: 13), calendar: calendar) == [at(0, 0, day: 13)])
    }

    @Test("Given time comes after the allowance, and ends at midnight")
    func given() {
        var facts = locked {
            $0.givenLeft = 20 * 60 + 30
            $0.givenWhole = 30 * 60
            $0.givenEnds = at(0, 0, day: 13)
        }
        #expect(status(facts, at(12)) == .given(left: 20, of: 30))
        #expect(status(facts, at(0, 0, day: 13)) == .locked)
        facts.givenLeft = 40
        #expect(status(facts, at(12)) == .given(left: 1, of: 30))
        facts.allowanceOn = true
        facts.allowanceToday = 10
        #expect(status(facts, at(12)) == .allowance(left: 10, of: 10))
    }

    @Test("A focus time shuts everything until it ends")
    func focus() {
        let facts = locked {
            $0.allowanceOn = true
            $0.allowanceToday = 45
            $0.allowanceWeek = AllowanceSchedule(minutes: 45)
            $0.focus = FocusSchedule(on: true, windows: [FocusWindow(days: FocusWindow.everyDay, start: 13 * 60, end: 17 * 60)])
        }
        #expect(status(facts, at(12, 59)) == .allowance(left: 45, of: 45))
        #expect(status(facts, at(13)) == .focus(until: at(17)))
        #expect(!status(facts, at(13)).isOpen)
        #expect(status(facts, at(17)) == .allowance(left: 45, of: 45))
        #expect(facts.changes(from: at(12), to: at(18), calendar: calendar) == [at(13), at(17)])
    }

    @Test("A clock counts whole minutes and never says 0")
    func clock() {
        let facts = locked { $0.clockEnd = at(12, 18) }
        #expect(status(facts, at(12)) == .clock(until: at(12, 18)))
        #expect(LockStatus.minutesLeft(until: at(12, 18), at: at(12)) == 18)
        #expect(LockStatus.minutesLeft(until: at(12, 18), at: at(12, 0, second: 1)) == 18)
        #expect(LockStatus.minutesLeft(until: at(12, 18), at: at(12, 1)) == 17)
        #expect(LockStatus.minutesLeft(until: at(12, 18), at: at(12, 17, second: 59)) == 1)
        #expect(status(facts, at(12, 18)) == .locked)
        // One picture for each minute, and one for the end.
        let changes = facts.changes(from: at(12), to: at(23), calendar: calendar)
        #expect(changes.count == 18)
        #expect(changes.first == at(12, 1))
        #expect(changes.last == at(12, 18))
    }

    @Test("A long clock isn't drawn minute by minute until its last hour")
    func longClock() {
        let facts = locked { $0.clockEnd = at(16) }
        let changes = facts.changes(from: at(12), to: at(23), calendar: calendar)
        #expect(changes.filter { $0 < at(15) }.count == 35)
        #expect(changes.filter { $0 >= at(15) }.count == 61)
    }

    @Test("With the date set by hand, the lock keeps the real time")
    func movedDate() {
        // The phone says 20:00, it's really 16:00: still in the focus time.
        let facts = locked {
            $0.readAt = at(20)
            $0.shift = -4 * 3_600
            $0.focus = FocusSchedule(on: true, windows: [FocusWindow(days: FocusWindow.everyDay, start: 13 * 60, end: 17 * 60)])
        }
        #expect(status(facts, at(20)) == .focus(until: at(21)))
        #expect(status(facts, at(21)) == .locked)
        #expect(facts.changes(from: at(20), to: at(22), calendar: calendar) == [at(21)])
    }

    @Test("Time is written like everywhere in the app")
    func span() {
        #expect(LockStatus.span(minutes: 0) == "1 min")
        #expect(LockStatus.span(minutes: 59) == "59 min")
        #expect(LockStatus.span(minutes: 60) == "1 h")
        #expect(LockStatus.span(minutes: 65) == "1 h 5 min")
    }
}

/// iOS lets a widget be drawn again a few dozen times a day.
@Suite("When a widget is drawn again")
struct WidgetRedrawTests {
    private func allowance(_ left: Int, of whole: Int = 60) -> WidgetTold {
        WidgetTold(counting: "allowance", left: left, whole: whole, rest: "same")
    }

    @Test("In the app, for any difference and only then")
    func inTheApp() {
        #expect(allowance(30).needsRedraw(since: nil, sparingly: false))
        #expect(allowance(30).needsRedraw(since: allowance(31), sparingly: false))
        #expect(!allowance(30).needsRedraw(since: allowance(30), sparingly: false))
    }

    @Test("In the background, in steps, then by the minute at the end")
    func inTheBackground() {
        #expect(!allowance(57).needsRedraw(since: allowance(60), sparingly: true))
        #expect(allowance(56).needsRedraw(since: allowance(60), sparingly: true))
        #expect(allowance(3).needsRedraw(since: allowance(4), sparingly: true))
        // More time than before, or a lock that closed: at once.
        #expect(allowance(60).needsRedraw(since: allowance(10), sparingly: true))
        #expect(WidgetTold(rest: "locked").needsRedraw(since: allowance(1), sparingly: true))
    }

    @Test("A day's allowance leaves room in the day's drawings", arguments: [5, 15, 30, 45, 60, 120, 240, 480])
    func budget(whole: Int) {
        var shown = allowance(whole, of: whole)
        var drawn = 0
        for left in stride(from: whole - 1, through: 1, by: -1) {
            let next = allowance(left, of: whole)
            if next.needsRedraw(since: shown, sparingly: true) {
                shown = next
                drawn += 1
            }
        }
        #expect(drawn <= 20)
        // Never far off: what it shows is within a step of the truth.
        #expect(shown.left == 1)
    }

    @Test("The widget's button is not an invite")
    func link() {
        #expect(WidgetLink.isAsk(WidgetLink.ask))
        #expect(InviteLink.code(from: WidgetLink.ask) == nil)
        #expect(!WidgetLink.isAsk(URL(string: "keyholder://invite/ASK")!))
    }
}

@Suite("What the streak widget says")
struct StreakStatusTests {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private func after(hours: Double) -> Date { start.addingTimeInterval(hours * 3_600) }
    private func running(_ hours: Double, record: Double) -> StreakStatus {
        .running(seconds: hours * 3_600, record: record * 3_600)
    }
    private func paused(_ hours: Double) -> StreakStatus { .paused(seconds: hours * 3_600) }
    private func over(_ record: Double) -> StreakStatus { .over(record: record * 3_600) }

    @Test("It runs, and carries its record with it")
    func runs() {
        var streak = StreakState.empty
        streak.startedAt = start
        streak.bestSeconds = 10 * 3_600
        #expect(StreakStatus.at(after(hours: 4), streak: streak) == running(4, record: 10))
        #expect(StreakStatus.at(after(hours: 12), streak: streak) == running(12, record: 12))
    }

    @Test("It changes on the hour, and just past it so the new hour shows")
    func hours() {
        var streak = StreakState.empty
        streak.startedAt = start
        let changes = StreakStatus.changes(from: after(hours: 1.5), to: after(hours: 5.5), streak: streak)
        #expect(changes.count == 4)
        for (index, date) in changes.enumerated() {
            guard case .running(let seconds, _) = StreakStatus.at(date, streak: streak) else {
                Issue.record("not running")
                continue
            }
            #expect(Int(seconds / 3_600) == index + 2)
        }
    }

    @Test("Paused while time is given, then it goes on")
    func pauses() {
        var streak = StreakState.empty
        streak.startedAt = start
        streak.pauseStartedAt = after(hours: 2)
        streak.pauseUntil = after(hours: 3)
        #expect(StreakStatus.at(after(hours: 2.5), streak: streak) == paused(2))
        #expect(StreakStatus.at(after(hours: 4), streak: streak) == running(3, record: 3))
        #expect(StreakStatus.changes(from: after(hours: 2.5), to: after(hours: 3.5), streak: streak) == [after(hours: 3)])
    }

    @Test("Not locked: kept for a while, then only the record stays")
    func grace() {
        var streak = StreakState.empty
        streak.startedAt = start
        streak.pauseStartedAt = after(hours: 5)
        streak.graceUntil = after(hours: 29)
        streak.bestSeconds = 7 * 3_600
        #expect(StreakStatus.at(after(hours: 6), streak: streak) == paused(5))
        #expect(StreakStatus.at(after(hours: 29), streak: streak) == over(7))
        #expect(StreakStatus.changes(from: after(hours: 6), to: after(hours: 40), streak: streak) == [after(hours: 29)])
        #expect(StreakStatus.at(start, streak: nil) == over(0))
    }

    @Test("Counted in hours")
    func words() {
        #expect(StreakStatus.format(12 * 86_400 + 13 * 3_600 + 59 * 60) == "12d 13h")
        #expect(StreakStatus.format(14 * 3_600) == "14h")
        #expect(StreakStatus.format(40 * 60) == "< 1h")
    }
}
