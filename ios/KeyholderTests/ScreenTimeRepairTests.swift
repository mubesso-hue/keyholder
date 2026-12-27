import Foundation
import Testing
@testable import Keyholder

/// Another Screen Time app starting its own watch, Screen Time access changing for any app,
/// or iOS itself can stop Keyholder's activities: the extension is told an interval ended,
/// or nothing is said at all. These are the rules it uses to start them again on the spot.
@Suite("Screen Time activities restarting themselves")
struct ScreenTimeRepairTests {
    private typealias Activity = ScreenTimeRepair.Activity

    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Paris")!
        return calendar
    }()

    private func at(_ hour: Int, _ minute: Int, day: Int = 24) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour, minute: minute))!
    }

    private func wanted(_ state: ScreenTimeRepair.State, now: Date) -> [String: ScreenTimeRepair.End] {
        ScreenTimeRepair.wanted(state, now: now, calendar: calendar)
    }

    private func toRearm(
        after callback: ScreenTimeRepair.Callback,
        running: Set<String>,
        wanted: [String: ScreenTimeRepair.End],
        startedAt: [String: Date] = [:],
        now: Date
    ) -> Set<String> {
        ScreenTimeRepair.toRearm(
            after: callback, running: running, wanted: wanted, startedAt: startedAt, now: now, calendar: calendar
        )
    }

    /// A block with everything on: an unlock until 15:00, Break Glass until 18:00, given
    /// time counted to midnight, and an allowance whose today-only cap started this morning.
    private func busyBlock() -> ScreenTimeRepair.State {
        ScreenTimeRepair.State(
            blockActive: true,
            unlockUntil: at(15, 0),
            breakGlassEndsAt: at(18, 0),
            creditEnd: at(23, 59),
            creditCheckEnd: at(14, 31),
            allowanceOn: true,
            allowanceUsedUp: false,
            allowanceTodayStartedAt: at(9, 0)
        )
    }

    // MARK: What should be running

    @Test("No block: nothing to keep running")
    func noBlock() {
        var state = busyBlock()
        state.blockActive = false
        #expect(wanted(state, now: at(14, 0)).isEmpty)
    }

    @Test("A block with everything on wants all seven, each with its end")
    func everythingOn() {
        let ends = wanted(busyBlock(), now: at(14, 0))
        #expect(ends == [
            Activity.heartbeat: .daily(minutes: ScreenTimeRepair.dayEndMinutes),
            Activity.allowance: .daily(minutes: ScreenTimeRepair.dayEndMinutes),
            Activity.allowanceToday: .daily(minutes: ScreenTimeRepair.dayEndMinutes),
            Activity.unlockWindow: .at(at(15, 0)),
            Activity.breakGlass: .at(at(18, 0)),
            Activity.credit: .at(at(23, 59)),
            Activity.creditCheck: .at(at(14, 31)),
        ])
    }

    @Test("A plain block wants only the heartbeat")
    func plainBlock() {
        let state = ScreenTimeRepair.State(blockActive: true)
        #expect(wanted(state, now: at(14, 0)) == [Activity.heartbeat: .daily(minutes: ScreenTimeRepair.dayEndMinutes)])
    }

    @Test("Windows over, or within a minute of their end, aren't wanted")
    func windowsOver() {
        let ends = wanted(busyBlock(), now: at(14, 59) + 30)
        #expect(ends[Activity.unlockWindow] == nil)
        #expect(ends[Activity.breakGlass] != nil)
        #expect(wanted(busyBlock(), now: at(19, 0))[Activity.breakGlass] == nil)
    }

    @Test("Today's cap: only on the day it started, and not once the allowance is used up")
    func todaysCap() {
        #expect(wanted(busyBlock(), now: at(9, 0, day: 25))[Activity.allowanceToday] == nil)
        #expect(wanted(busyBlock(), now: at(9, 0, day: 25))[Activity.allowance] != nil)

        var usedUp = busyBlock()
        usedUp.allowanceUsedUp = true
        #expect(wanted(usedUp, now: at(14, 0))[Activity.allowanceToday] == nil)
        #expect(wanted(usedUp, now: at(14, 0))[Activity.allowance] != nil)

        var never = busyBlock()
        never.allowanceTodayStartedAt = nil
        #expect(wanted(never, now: at(14, 0))[Activity.allowanceToday] == nil)
    }

    @Test("No allowance: neither count is wanted")
    func noAllowance() {
        var state = busyBlock()
        state.allowanceOn = false
        let ends = wanted(state, now: at(14, 0))
        #expect(ends[Activity.allowance] == nil)
        #expect(ends[Activity.allowanceToday] == nil)
    }

    // MARK: What to start again

    @Test("Everything still running and nothing ended early: nothing to do")
    func allRunning() {
        let ends = wanted(busyBlock(), now: at(14, 0))
        #expect(toRearm(after: .started(Activity.heartbeat), running: Set(ends.keys), wanted: ends, now: at(14, 0)).isEmpty)
    }

    @Test("Dropped without a word: started again at the next callback")
    func droppedSilently() {
        let ends = wanted(busyBlock(), now: at(14, 0))
        let running: Set = [Activity.heartbeat, Activity.breakGlass]
        #expect(toRearm(after: .started(Activity.heartbeat), running: running, wanted: ends, now: at(14, 0))
            == [Activity.allowance, Activity.allowanceToday, Activity.unlockWindow, Activity.credit, Activity.creditCheck])
    }

    @Test("Unlock, given time and Break Glass cut short, even if still listed: started again")
    func cutShort() {
        let ends = wanted(busyBlock(), now: at(14, 0))
        let all = Set(ends.keys)
        for name in [Activity.unlockWindow, Activity.credit, Activity.creditCheck, Activity.breakGlass] {
            #expect(toRearm(after: .ended(name), running: all, wanted: ends, now: at(14, 0)) == [name])
        }
    }

    @Test("A one-off window ending on time, or just before, is its normal end")
    func oneOffNormalEnd() {
        let now = at(15, 0) - 30
        let ends = wanted(busyBlock(), now: now)
        let running = Set(ends.keys).subtracting([Activity.unlockWindow])
        #expect(toRearm(after: .ended(Activity.unlockWindow), running: running, wanted: ends, now: now).isEmpty)
    }

    @Test("The daily ones ending at 23:59, or told a few minutes late: nothing to do")
    func dailyNormalEnd() {
        var state = busyBlock()
        state.unlockUntil = nil
        state.breakGlassEndsAt = nil
        state.creditEnd = nil
        for now in [at(23, 59), at(0, 3, day: 25)] {
            let ends = wanted(state, now: now)
            for name in [Activity.heartbeat, Activity.allowance] {
                #expect(toRearm(after: .ended(name), running: Set(ends.keys), wanted: ends, now: now).isEmpty)
            }
        }
    }

    @Test("The allowance cut short in the afternoon: started again")
    func allowanceCutShort() {
        let ends = wanted(busyBlock(), now: at(16, 0))
        #expect(toRearm(after: .ended(Activity.allowance), running: Set(ends.keys), wanted: ends, now: at(16, 0)) == [Activity.allowance])
        #expect(toRearm(after: .ended(Activity.heartbeat), running: Set(ends.keys), wanted: ends, now: at(16, 0)) == [Activity.heartbeat])
    }

    @Test("Everything dropped: all of it starts again")
    func everythingDropped() {
        let ends = wanted(busyBlock(), now: at(14, 0))
        #expect(toRearm(after: .ended(Activity.heartbeat), running: [], wanted: ends, now: at(14, 0)) == Set(ends.keys))
    }

    @Test("Activities that aren't Keyholder's to keep are left alone")
    func notWanted() {
        let ends = wanted(ScreenTimeRepair.State(blockActive: true), now: at(14, 0))
        #expect(toRearm(after: .ended(Activity.unlockWindow), running: [Activity.heartbeat], wanted: ends, now: at(14, 0)).isEmpty)
        #expect(toRearm(after: .ended("someoneElse"), running: [Activity.heartbeat], wanted: ends, now: at(14, 0)).isEmpty)
    }

    // MARK: Telling Keyholder's own restarts from stops

    @Test("Keyholder's own restart echoes as an end: not taken for a stop")
    func ownEcho() {
        let ends = wanted(busyBlock(), now: at(14, 0))
        let startedAt = [Activity.unlockWindow: at(14, 0) - 20]
        #expect(toRearm(after: .ended(Activity.unlockWindow), running: Set(ends.keys), wanted: ends, startedAt: startedAt, now: at(14, 0)).isEmpty)
    }

    @Test("Within 2 minutes of any restart, nothing is started again, even what's missing")
    func waitsAfterAnyRestart() {
        let ends = wanted(busyBlock(), now: at(14, 0))
        let startedAt = [Activity.heartbeat: at(14, 0) - 119]
        #expect(toRearm(after: .ended(Activity.credit), running: [], wanted: ends, startedAt: startedAt, now: at(14, 0)).isEmpty)
        #expect(ScreenTimeRepair.startedRecently(startedAt, now: at(14, 0)))
    }

    @Test("Two minutes on, a stop is a stop again")
    func afterTheWait() {
        let ends = wanted(busyBlock(), now: at(14, 0))
        let startedAt = [Activity.credit: at(14, 0) - 120]
        #expect(!ScreenTimeRepair.startedRecently(startedAt, now: at(14, 0)))
        #expect(toRearm(after: .ended(Activity.credit), running: Set(ends.keys), wanted: ends, startedAt: startedAt, now: at(14, 0)) == [Activity.credit])
    }

    @Test("A start noted in the future, from a clock set back, doesn't hold repairs off")
    func clockSetBack() {
        let startedAt = [Activity.credit: at(14, 1)]
        #expect(!ScreenTimeRepair.startedRecently(startedAt, now: at(14, 0)))
    }

    @Test("The names match the activities Screen Time is given")
    func names() {
        #expect(Activity.unlockWindow == "unlockWindow")
        #expect(Activity.breakGlass == "breakGlass")
        #expect(Activity.allowance == "allowance")
        #expect(Activity.allowanceToday == "allowanceToday")
        #expect(Activity.heartbeat == "heartbeat")
        #expect(Activity.credit == "credit")
        #expect(Activity.creditCheck == "creditCheck")
    }
}
