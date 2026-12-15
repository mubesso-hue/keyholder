import Foundation

// Runs the focus-time arithmetic for real on the CI Mac (the app's own tests
// are only compiled there). Built with Shared/FocusSchedule.swift,
// Shared/AllowanceSchedule.swift, Shared/GivenTime.swift and Shared/UsageMarks.swift:
//   swiftc -o focus-check Shared/FocusSchedule.swift Shared/AllowanceSchedule.swift Shared/GivenTime.swift Shared/UsageMarks.swift Checks/FocusCheck/main.swift

var failures = 0
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if ok {
        print("ok   \(what)")
    } else {
        failures += 1
        print("FAIL \(what) (line \(line))")
    }
}

var calendar = Calendar(identifier: .gregorian)
calendar.timeZone = TimeZone(identifier: "Europe/Paris")!
calendar.locale = Locale(identifier: "en_US_POSIX")

func at(_ y: Int, _ mo: Int, _ d: Int, _ h: Int, _ mi: Int = 0) -> Date {
    calendar.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi))!
}

func schedule(_ windows: FocusWindow...) -> FocusSchedule { FocusSchedule(on: true, windows: windows) }

// Windows
check(!FocusWindow(days: [], start: 540, end: 600).isValid, "no days is not valid")
check(!FocusWindow(days: [0], start: 540, end: 550).isValid, "10 minutes is not valid")
check(FocusWindow(days: [0], start: 540, end: 555).isValid, "15 minutes is valid")
check(!FocusWindow(days: [0], start: 540, end: 540).isValid, "same start and end is not valid")
check(FocusWindow(days: [0], start: 22 * 60, end: 7 * 60).crossesMidnight, "22:00 to 7:00 crosses midnight")
check(FocusWindow(days: [0], start: 22 * 60, end: 7 * 60).length == 9 * 60, "22:00 to 7:00 lasts 9 hours")

// Codable: days written sorted, read in any order.
let encoded = String(data: try! JSONEncoder().encode(FocusWindow(days: [4, 0, 2], start: 540, end: 600)), encoding: .utf8)!
check(encoded.contains("\"days\":[0,2,4]"), "days are written sorted: \(encoded)")
let decoded = try! JSONDecoder().decode(FocusWindow.self, from: Data(#"{"days":[6,5],"start":1320,"end":420}"#.utf8))
check(decoded == FocusWindow(days: FocusWindow.weekend, start: 1320, end: 420), "a window reads back")

// Off, or on without windows: nothing.
let off = FocusSchedule(on: false, windows: [FocusSchedule.Moment.morning.window])
check(off.intervals(from: at(2026, 12, 14, 0), to: at(2026, 12, 15, 0), calendar: calendar).isEmpty, "off has no focus")
check(!FocusSchedule(on: true, windows: []).isActiveSetting, "on without windows is not active")
check(off.boundaries.isEmpty, "off has no boundaries")

// Overnight, Monday only (14 Dec 2026 is a Monday).
let night = schedule(FocusWindow(days: [0], start: 22 * 60, end: 7 * 60))
check(!night.isActive(at: at(2026, 12, 14, 21, 59), calendar: calendar), "Monday 21:59 is free")
check(night.current(at: at(2026, 12, 14, 23), calendar: calendar)
      == DateInterval(start: at(2026, 12, 14, 22), end: at(2026, 12, 15, 7)), "Monday 23:00 is in Monday night's focus")
check(night.isActive(at: at(2026, 12, 15, 6, 59), calendar: calendar), "Tuesday 6:59 is still Monday night's focus")
check(!night.isActive(at: at(2026, 12, 15, 7), calendar: calendar), "Tuesday 7:00 is free")
check(!night.isActive(at: at(2026, 12, 15, 23), calendar: calendar), "Tuesday night has no focus")
check(night.isActive(at: at(2026, 12, 21, 22, 30), calendar: calendar), "the next Monday night has focus")

// Touching windows join into one.
let joined = schedule(FocusWindow(days: FocusWindow.everyDay, start: 9 * 60, end: 12 * 60),
                      FocusWindow(days: FocusWindow.everyDay, start: 12 * 60, end: 14 * 60))
check(joined.current(at: at(2026, 12, 16, 11), calendar: calendar)
      == DateInterval(start: at(2026, 12, 16, 9), end: at(2026, 12, 16, 14)), "9-12 and 12-14 join to 9-14")
check(joined.boundaries == [540, 720, 840], "boundaries of touching windows")
let evening = schedule(FocusSchedule.Moment.evening.window, FocusSchedule.Moment.night.window)
check(evening.current(at: at(2026, 12, 16, 20), calendar: calendar)?.end == at(2026, 12, 17, 7),
      "evening then night: at 20:00, focus lasts until 7:00")

// Overlap and next.
let nine = schedule(FocusWindow(days: FocusWindow.weekdays, start: 9 * 60, end: 10 * 60))
check(nine.overlap(from: at(2026, 12, 16, 8, 30), to: at(2026, 12, 16, 9, 30), calendar: calendar) == 1800,
      "half an hour of focus between 8:30 and 9:30")
check(nine.overlap(from: at(2026, 12, 16, 8), to: at(2026, 12, 17, 12), calendar: calendar) == 7200,
      "two hours of focus over two weekdays")
check(nine.next(after: at(2026, 12, 19, 12), calendar: calendar)?.start == at(2026, 12, 21, 9),
      "after Saturday noon, the next focus is Monday 9:00")
check(nine.next(after: at(2026, 12, 16, 9, 30), calendar: calendar)?.start == at(2026, 12, 17, 9),
      "during focus, the next one is tomorrow's")

// Clocks going forward (Paris, 29 Mar 2026): 1:00 to 4:00 lasts two hours.
let early = schedule(FocusWindow(days: FocusWindow.everyDay, start: 60, end: 240))
let spring = early.current(at: at(2026, 3, 29, 1, 30), calendar: calendar)
check(spring.map { $0.duration } == 7200, "1:00 to 4:00 lasts two hours the night clocks go forward")
check(spring?.end == at(2026, 3, 29, 4), "and still ends at 4:00 by the wall clock")

// Wake-up intervals for Screen Time.
check(FocusTrigger.name(570) == "focus.0930", "name for 9:30")
check(FocusTrigger.minute("focus.0930") == 570, "minute of focus.0930")
check(FocusTrigger.minute("focus.2460") == nil, "focus.2460 is not a time")
check(FocusTrigger.minute("allowance.today") == nil, "other names are not focus")
let first = FocusTrigger.interval(for: 0)
check(first.start == 0 && first.end == 15 && first.wakesAtStart, "midnight wakes at the start of 0:00-0:15")
let late = FocusTrigger.interval(for: FocusTrigger.lastStart)
check(late.start == 1424 && late.end == 1439 && late.wakesAtStart, "23:44 wakes at the start of 23:44-23:59")
let latest = FocusTrigger.interval(for: 1430)
check(latest.start == 1415 && latest.end == 1430 && !latest.wakesAtStart, "23:50 wakes at the end of 23:35-23:50")
for minute in 0..<1440 {
    let i = FocusTrigger.interval(for: minute)
    if i.end - i.start != FocusTrigger.length || i.start < 0 || i.end > 1439
        || (i.wakesAtStart ? i.start : i.end) != minute {
        check(false, "interval for minute \(minute)")
        break
    }
}

// Given time ends at midnight (migration 0024).
let midnight = at(2026, 12, 16, 0)
check(GivenTime.left(total: 3600, used: 600, expiresAt: midnight, now: at(2026, 12, 15, 23, 59)) == 3000,
      "before midnight what's left is given less used")
check(GivenTime.left(total: 3600, used: 600, expiresAt: midnight, now: midnight) == 0, "at midnight nothing is left")
check(GivenTime.left(total: 3600, used: 600, expiresAt: midnight, now: at(2026, 12, 18, 9)) == 0, "days later nothing is left")
check(GivenTime.left(total: 3600, used: 600, expiresAt: nil, now: at(2026, 12, 18, 9)) == 3000,
      "with no end (an older server) it stays")
check(GivenTime.left(total: 600, used: 900, expiresAt: midnight, now: at(2026, 12, 15, 12)) == 0, "never below zero")
check(!GivenTime.expired(nil, now: midnight) && GivenTime.expired(midnight, now: midnight), "expired from midnight on")

// The given-time bar's whole: today's time, however it compares with the allowance.
check(GivenTime.barTotal(left: 1020, used: 180, baseUsed: 0) == 1200, "20 min given, 3 used: 17 of 20")
check(GivenTime.barTotal(left: 1020, used: 1380, baseUsed: 1200) == 1200, "yesterday's 20 min used don't count today")
check(GivenTime.barTotal(left: 2220, used: 1380, baseUsed: 1200) == 2400, "20 more on top: 37 of 40")
check(GivenTime.barTotal(left: 7200, used: 0, baseUsed: 0) == 7200, "2 h given, more than any allowance: a full bar")
check(GivenTime.barTotal(left: 600, used: 900, baseUsed: nil) == 600, "no base yet: the bar starts full from what's left")
check(GivenTime.barTotal(left: 600, used: 100, baseUsed: 900) == 600, "a base above used never shrinks the bar below what's left")
check(GivenTime.barTotal(left: 0, used: 900, baseUsed: 0) == 0, "nothing left: no bar")

// Screen Time progress marks: every minute up to an hour, never more than 60.
check(UsageMarks.marks(minutes: 45) == Array(1...44), "45 min: a mark every minute")
check(UsageMarks.step(minutes: 60) == 1 && UsageMarks.step(minutes: 61) == 2, "every minute up to an hour, then 2")
check(UsageMarks.step(minutes: 240) == 4 && UsageMarks.step(minutes: 241) == 5, "4 hours: every 4 minutes")
check(UsageMarks.marks(minutes: 1).isEmpty && UsageMarks.marks(minutes: 2) == [1], "short counts")
check((1...1440).allSatisfy { UsageMarks.marks(minutes: $0).count < 60 }, "never 60 marks or more, up to a day")
check((1...1440).allSatisfy { m in UsageMarks.marks(minutes: m).allSatisfy { $0 > 0 && $0 < m } }, "marks fall inside the count")

print(failures == 0 ? "all focus checks passed" : "\(failures) focus checks FAILED")
exit(failures == 0 ? 0 : 1)
