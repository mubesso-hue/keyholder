import Foundation

// Runs the statistics page's arithmetic for real on the CI Mac (the app's own
// tests are only compiled there), and anywhere else Swift runs:
//   swiftc -o stats-check Statistics/StatsPeriod.swift Statistics/ScreenTimeSense.swift Shared/AllowanceLog.swift Keyholder/UsageHistory.swift Checks/StatsCheck/*.swift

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
calendar.firstWeekday = 2

func at(_ mo: Int, _ d: Int, _ h: Int = 0, _ mi: Int = 0, year: Int = 2026) -> Date {
    calendar.date(from: DateComponents(year: year, month: mo, day: d, hour: h, minute: mi))!
}
func minutes(_ interval: DateInterval) -> Double { interval.duration / 60 }

// Periods. 25 December 2026 is a Friday.
let friday = at(12, 25, 9, 41)
let week = StatsPeriod(.week, containing: friday, calendar: calendar)
check(week.start == at(12, 21) && week.end == at(12, 28), "a week goes from Monday to Sunday")
check(week.days(calendar: calendar).count == 7, "seven days in it")
check(StatsPeriod(.month, containing: friday, calendar: calendar).days(calendar: calendar).count == 31, "31 days in December")
check(week.previous(calendar: calendar).start == at(12, 14) && week.next(calendar: calendar).start == at(12, 28), "arrows go a week")
check(StatsPeriod(.day, containing: friday, calendar: calendar).previous(calendar: calendar).start == at(12, 24), "arrows go a day")
let autumn = StatsPeriod(.week, containing: at(10, 25, 12), calendar: calendar)
check(autumn.days(calendar: calendar).last == at(10, 25) && autumn.days(calendar: calendar).count == 7, "the week the clocks change has seven days")
check(autumn.next(calendar: calendar).start == at(10, 26), "and the next starts on Monday at midnight")

// Comparisons stop at the same point
let running = week.comparison(now: friday, calendar: calendar)!
check(running.current == DateInterval(start: at(12, 21), end: friday), "a week still going counts up to now")
check(running.reference == DateInterval(start: at(12, 14), end: at(12, 18, 9, 41)), "against last week up to the same time")
check(running.atThisPoint, "and says so")
let over = week.previous(calendar: calendar).comparison(now: friday, calendar: calendar)!
check(over.reference == DateInterval(start: at(12, 7), end: at(12, 14)) && !over.atThisPoint, "a week that's over against a whole week")
let today = StatsPeriod(.day, containing: friday, calendar: calendar).comparison(now: friday, calendar: calendar)!
check(today.reference == DateInterval(start: at(12, 18), end: at(12, 18, 9, 41)), "today against the same weekday, up to the same time")
let march = StatsPeriod(.month, containing: at(3, 30, 12), calendar: calendar)
let long = march.comparison(now: at(3, 30, 12), calendar: calendar)!
check(long.reference == DateInterval(start: at(2, 1), end: at(3, 1)) && !long.atThisPoint, "30 March against all of February")
let december = StatsPeriod(.month, containing: friday, calendar: calendar)
let finished = december.comparison(now: friday, finishedDaysOnly: true, calendar: calendar)!
check(finished.current.end == at(12, 25) && finished.reference.end == at(11, 25), "finished days: up to midnight in both months")
check(december.comparison(now: at(12, 1, 9), finishedDaysOnly: true, calendar: calendar) == nil, "nothing to compare on the first")
check(week.next(calendar: calendar).comparison(now: friday, calendar: calendar) == nil, "nothing to compare in the future")
let switchDay = autumn.next(calendar: calendar).comparison(now: at(11, 1, 9, 41), calendar: calendar)!
check(switchDay.reference.end == at(10, 25, 9, 41), "the same time on the day the clocks changed")

// The allowance, mark by mark
var day = AllowanceDay()
day.note(used: 5, at: 600); day.note(used: 6, at: 600); day.note(used: 4, at: 640)
check(day.marks == [[600, 6]], "one mark a minute, and it never goes back")
day.note(used: 30, at: 760); day.ranOut(at: 760); day.ranOut(at: 900)
check(day.used(by: 599) == 0 && day.used(by: 700) == 6 && day.total == 30 && day.doneAt == 760, "used by a time of day")
day.startAgain(); day.note(used: 0, at: 800); day.note(used: 10, at: 1000)
check(day.total == 40, "a second lock the same day adds up")
day.note(used: 12, at: 990)
check(day.marks.last! == [1000, 42], "the clock set back")
check(AllowanceLog.key(at(1, 5, 23, 59), calendar: calendar) == "2026-01-05", "a day's name")

// Given time
let block = UUID(), other = UUID(), sam = UUID()
typealias Event = UsageHistory.CreditEvent
func seconds(_ events: [Event], ends: [UUID: Date] = [:], now: Date = at(12, 31)) -> [Double] {
    UsageHistory.uses(from: events, lockEnds: ends, now: now).map(\.seconds)
}
check(seconds([Event(kind: .given, blockID: block, at: at(12, 23, 9), minutes: 20, mode: "selected"),
               Event(kind: .used, blockID: block, at: at(12, 23, 10), seconds: 300)]) == [300], "picked apps: only what was reported")
let gave = Event(kind: .given, blockID: block, at: at(12, 23, 20), minutes: 30, mode: "all_except", expiresAt: at(12, 24))
check(seconds([gave]) == [1800], "a clock runs to its end")
check(seconds([gave], now: at(12, 23, 20, 10)) == [600], "or up to now")
check(seconds([gave], ends: [block: at(12, 23, 20, 5)]) == [300], "or until the lock ends")
check(seconds([gave], ends: [other: at(12, 23, 20, 5)]) == [1800], "not another lock's end")
let stopped = Event(kind: .stopped, blockID: block, at: at(12, 23, 20, 10), seconds: 1200)
check(seconds([gave, stopped]) == [600], "Lock again keeps the rest")
let again = Event(kind: .started, blockID: block, at: at(12, 23, 21), until: at(12, 23, 21, 20))
check(seconds([gave, stopped, again]) == [600, 1200], "and it can be used later")
check(seconds([gave, stopped, Event(kind: .expired, blockID: block, at: at(12, 24), seconds: 1200)]) == [600], "or it's gone at midnight")
let more = Event(kind: .given, blockID: block, at: at(12, 23, 20, 20), minutes: 15, running: true, mode: "all_except", expiresAt: at(12, 24))
check(seconds([gave, more]) == [2700], "time given on top of a running clock")
let late = Event(kind: .given, blockID: block, at: at(12, 23, 23, 45), minutes: 30, mode: "all_except", expiresAt: at(12, 24))
check(seconds([late]) == [900], "nothing after midnight")
let inFocus = Event(kind: .given, blockID: block, at: at(12, 23, 14), minutes: 30, mode: "all_except", focusUntil: at(12, 23, 16), expiresAt: at(12, 24))
check(UsageHistory.uses(from: [inFocus], lockEnds: [:], now: at(12, 31)).first?.interval.start == at(12, 23, 16), "given in a focus time: from its end")

// Days, weeks and requests
var history = UsageHistory()
history.locks = [.init(start: at(12, 1, 12), end: nil)]
history.allowanceSince = "2026-12-10"
for d in 10...25 {
    var one = AllowanceDay()
    one.note(used: 10, at: 540); one.note(used: d == 18 ? 40 : 30, at: 1200)
    history.allowance[AllowanceLog.key(at(12, d), calendar: calendar)] = one
}
history.allowance["2026-12-25"] = { var one = AllowanceDay(); one.note(used: 10, at: 540); return one }()
history.uses = UsageHistory.uses(from: [gave], lockEnds: [:], now: friday)
let days = history.days(of: week, now: friday, calendar: calendar)
check(days.map(\.total) == [30, 30, 60, 30, 10], "each day so far")
let compared = history.compared(week, now: friday, calendar: calendar)!
check(compared.current == 160 && compared.reference == 130, "Friday morning against last Friday morning, not all of it")
check(history.compared(week.previous(calendar: calendar), now: friday, calendar: calendar) == nil, "no comparison with days before the allowance was written down")
check(history.missesAllowance(history.days(of: week.previous(calendar: calendar).previous(calendar: calendar), now: friday, calendar: calendar), calendar: calendar), "and those days say so")
check(!history.missesAllowance(days, calendar: calendar), "not the others")
var unlocked = history
unlocked.locks = [.init(start: at(12, 1), end: at(12, 15)), .init(start: at(12, 17), end: nil)]
check(unlocked.compared(week, now: friday, calendar: calendar) == nil, "no comparison with a week partly without a lock")

// When in the day
var marks = AllowanceDay()
marks.note(used: 5, at: 490); marks.note(used: 20, at: 545); marks.note(used: 45, at: 760)
check(marks.used(from: 480, to: 540) == 15 && marks.used(from: 540, to: 600) == 5, "a mark's minutes are the ones before it, across the hour")
check(marks.used(from: 720, to: 780) == 25 && marks.used(from: 0, to: 1440) == 45, "and none are lost")
var lateMarks = AllowanceDay()
lateMarks.note(used: 1, at: 530); lateMarks.note(used: 31, at: 550)
check(lateMarks.used(from: 480, to: 540) == 16 && lateMarks.used(from: 540, to: 600) == 15, "marks that come late fill the time since the last")
var clock = AllowanceDay()
clock.note(used: 4, at: 0)
check(clock.used(from: 0, to: 60) == 4, "a mark at midnight")
var when = UsageHistory()
when.allowance["2026-12-23"] = marks
when.allowance["2026-12-24"] = { var one = AllowanceDay(); one.note(used: 10, at: 70); return one }()
when.uses = [.init(interval: DateInterval(start: at(12, 23, 13, 10), duration: 0), seconds: 1200),
             .init(interval: DateInterval(start: at(12, 23, 21, 50), duration: 1230), seconds: 1230),
             .init(interval: DateInterval(start: at(12, 24, 0, 2), duration: 0), seconds: 300)]
let wednesday = StatsPeriod(.day, containing: at(12, 23), calendar: calendar)
let hours = when.hours(of: wednesday, now: friday, calendar: calendar)
check(hours.count == 24 && hours[8].allowance == 15 && hours[9].allowance == 5 && hours[12].allowance == 25, "the allowance in its hours")
check(hours[12].given == 10 && hours[13].given == 10, "given time was in use up to when it was reported")
check(hours.reduce(0) { $0 + $1.total } == when.days(of: wednesday, now: friday, calendar: calendar)[0].total, "the hours add up to the day")
check(when.hours(of: StatsPeriod(.day, containing: at(12, 24), calendar: calendar), now: friday, calendar: calendar)[0].given == 5, "a report just after midnight stays on its day")
check(when.hours(of: wednesday.next(calendar: calendar).next(calendar: calendar).next(calendar: calendar), now: friday, calendar: calendar).isEmpty, "no hours for a day to come")
let thursday = wednesday.next(calendar: calendar)
check(when.parts(of: wednesday, now: friday, calendar: calendar) == [0, 20, 45, 21], "night, morning, afternoon, evening")
check(when.parts(of: thursday, now: friday, calendar: calendar) == [15, 0, 0, 0], "what was used after midnight is on the new day, as in the week's bars")
for day in [wednesday, thursday] {
    check(when.parts(of: day, now: friday, calendar: calendar).reduce(0, +) == when.days(of: day, now: friday, calendar: calendar)[0].total, "a day's parts add up to its bar")
}
for day in [at(3, 29), at(10, 25)] {
    var change = UsageHistory()
    change.uses = [.init(interval: DateInterval(start: day, end: calendar.date(byAdding: .day, value: 1, to: day)!), seconds: 3_600)]
    let period = StatsPeriod(.day, containing: day, calendar: calendar)
    check(change.hours(of: period, now: friday, calendar: calendar).reduce(0) { $0 + $1.total } == 60, "the day the clocks change adds up too")
}

typealias Ask = UsageHistory.Ask
history.asks = [
    Ask(at: at(12, 23, 9), answeredAt: at(12, 23, 9, 2), holderID: sam, asked: 15, given: 10, answer: .yes),
    Ask(at: at(12, 23, 12), answeredAt: at(12, 23, 12, 2), holderID: sam, asked: 60, given: nil, answer: .no),
    Ask(at: at(12, 24, 12), answeredAt: at(12, 24, 12), holderID: sam, asked: nil, given: 20, answer: .yes),
    Ask(at: at(12, 20, 23, 59), answeredAt: at(12, 21, 0, 1), holderID: sam, asked: 5, given: 5, answer: .yes),
]
check(history.asked(in: week) == .init(asked: 2, yes: 1, given: 35), "a gift isn't a request, and its minutes count")
history.allowance["2026-12-23"]?.ranOut(at: 1200)
let moments = history.moments(on: StatsPeriod(.day, containing: at(12, 23), calendar: calendar), calendar: calendar)
check(moments.map(\.at) == [at(12, 23, 20), at(12, 23, 12), at(12, 23, 9)], "a day's list, newest first")
check(moments.first == .allowanceUsedUp(at: at(12, 23, 20), minutes: 30), "with the allowance running out")

// The whole phone
func hours(_ from: Date, _ count: Int, _ minutesEach: Double) -> [ScreenTimeFigures.Piece] {
    (0..<count).map { .init(interval: DateInterval(start: from.addingTimeInterval(Double($0) * 3600), duration: 3600), seconds: minutesEach * 60) }
}
let phone = hours(at(12, 14), 7 * 24, 6) + hours(at(12, 21), 4 * 24 + 9, 5)
let figures = ScreenTimeFigures.make(phone, period: week, now: friday, calendar: calendar)
check(figures.total == 525 && figures.days == [120, 120, 120, 120, 45, nil, nil], "screen time by day")
check(figures.compared?.current == 525 && figures.compared?.reference == 634, "and against last week at the same time")
check(ScreenTimeFigures.make(hours(at(12, 21), 20, 5), period: week, now: friday, calendar: calendar).compared == nil, "not without last week")
check(ScreenTimeFigures.make([], period: week, now: friday, calendar: calendar).total == nil, "nothing counted")
let dailies = (0..<55).map { i -> ScreenTimeFigures.Piece in
    let start = calendar.date(byAdding: .day, value: i, to: at(11, 1))!
    return .init(interval: DateInterval(start: start, end: calendar.date(byAdding: .day, value: 1, to: start)!), seconds: i < 30 ? 7200 : 3600)
}
let month = ScreenTimeFigures.make(dailies, period: december, now: friday, calendar: calendar)
check(month.total == 25 * 60 && month.compared?.current == 24 * 60 && month.compared?.reference == 48 * 60, "a month: finished days only")

// What it amounts to
typealias Sense = ScreenTimeSense
func sense(_ minutesByDay: [Int?], _ period: StatsPeriod, now: Date = friday) -> Sense? {
    let total = minutesByDay.compactMap { $0 }.reduce(0, +)
    return .make(ScreenTimeFigures(total: total > 0 ? total : nil, compared: nil, days: minutesByDay), period: period, now: now, calendar: calendar)
}
let lastWeek = week.previous(calendar: calendar)
check(sense([570, 615, 660, 540, 645, 720, 570], lastWeek)
    == Sense(headline: .days(3, almost: false), support: .share(.init(part: 2, of: 3, closeness: .almost)), soFar: false), "72 h are 3 whole days, almost 2 of every 3 hours awake")
check(sense([185, 170, 200, 180, 190, 215, 204], lastWeek)
    == Sense(headline: .share(.init(part: 1, of: 5, closeness: .exactly)), support: .almostOneDay, soFar: false), "22 h 24 are 1 hour in 5, almost a day")
check(sense([600, 600, 600, 600, 600, 600, 660], lastWeek)?.headline == .days(3, almost: true), "71 h are almost 3 days")
check(sense([600, 600, 600, 600, 600, 600, 600], lastWeek)?.headline == .days(3, almost: true)
    && sense([590, 590, 590, 590, 590, 590, 590], lastWeek)?.headline == .days(2, almost: false), "69 h aren't")
check(sense([1440, 0, 0, 0, 0, 0, 0], lastWeek)?.headline == .days(1, almost: false), "24 h are one")
check(sense([240, 240, 240, 240, 5, nil, nil], week)
    == Sense(headline: .share(.init(part: 1, of: 4, closeness: .exactly)), support: nil, soFar: true), "today isn't over, so it isn't in the share")
check(sense([90, nil, nil, nil, nil, nil, nil], week, now: at(12, 21, 9)) == nil, "nothing to say on a Monday morning")
check(sense([300], StatsPeriod(.day, containing: friday, calendar: calendar)) == nil, "nor about a day")
check(sense([0, 0, 0, 240, 240, 240, 240], lastWeek)?.headline == .share(.init(part: 1, of: 4, closeness: .exactly)), "days iOS has forgotten aren't days without a phone")
let monthDays: [Int?] = Array(repeating: 188, count: 24) + [30] + Array(repeating: nil, count: 6)
check(sense(monthDays, december) == Sense(headline: .days(3, almost: false), support: .pace(48), soFar: true), "a month: whole days, and a year at this pace")
check(sense([300, 300, 300, 300, 300, 300, 10] + Array(repeating: nil, count: 24), december, now: at(12, 7, 9))
    == Sense(headline: .days(1, almost: false), support: .share(.init(part: 1, of: 3, closeness: .almost)), soFar: true), "no yearly pace before a week of finished days")
check(Sense.Share(0.04) == .init(part: 1, of: 10, closeness: .lessThan) && Sense.Share(0.95) == .init(part: 3, of: 4, closeness: .moreThan), "very little and very much")
check(Sense.Share(0) == nil, "and nothing at all")
check(stride(from: 0.1, to: 0.8, by: 0.001).allSatisfy { fraction in
    guard let share = Sense.Share(fraction) else { return false }
    return abs(fraction * Double(share.of) / Double(share.part) - 1) < 0.16
}, "never far from the truth")

// Several periods in one report
for span in StatsSpan.allCases {
    let latest = StatsPeriod(span, containing: friday, calendar: calendar)
    var period = latest
    var seen: [ScreenTimeStrip] = []
    for _ in 0..<40 {
        let strip = ScreenTimeStrip(showing: period, now: friday, calendar: calendar)
        check(strip.pages.contains(period) && strip.pages.count == ScreenTimeStrip.count(span), "\(span): a period is on its strip")
        check(ScreenTimeStrip(span, covering: strip.interval(calendar: calendar), calendar: calendar) == strip, "\(span): the extension finds the same pages")
        for other in StatsSpan.allCases where other != span {
            check(ScreenTimeStrip(other, covering: strip.interval(calendar: calendar), calendar: calendar) == nil, "\(span): never taken for a \(other)")
        }
        if seen.last != strip { seen.append(strip) }
        period = period.previous(calendar: calendar)
    }
    check(seen[0].pages.last == latest, "\(span): the first strip ends now")
    check(Set(seen).count == seen.count && zip(seen, seen.dropFirst()).allSatisfy { $0.pages[0].start == $1.pages.last?.end }, "\(span): strips follow on, none twice")
    check(zip(seen[0].pages, seen[0].pages.dropFirst()).allSatisfy { $0.end == $1.start }, "\(span): and so do their pages")
}

// The files on the phone
SharedStore.defaults.removeObject(forKey: "allowanceLogOwner")
AllowanceLog.note(used: 3)
check(AllowanceLog.all().isEmpty, "nothing is written before someone is signed in")
AllowanceLog.forget(owner: "ONE"); AllowanceLog.forget(owner: "two")
SharedStore.now = at(12, 26, 10)
SharedStore.used = 7
AllowanceLog.start(owner: "ONE")
check(AllowanceLog.since == AllowanceLog.key(SharedStore.now) && AllowanceLog.all().values.first?.total == 7, "the first day, with what was known of it")
SharedStore.now = at(1, 2, 10, year: 2027)
AllowanceLog.note(used: 20); AllowanceLog.ranOut(); AllowanceLog.startAgain(); AllowanceLog.note(used: 5)
check(AllowanceLog.all().count == 2 && AllowanceLog.all()[AllowanceLog.key(SharedStore.now)]?.total == 25, "days in two files read together")
AllowanceLog.start(owner: "two")
check(!AllowanceLog.all().values.contains { $0.total == 25 }, "another account has its own numbers")
AllowanceLog.start(owner: "one")
check(AllowanceLog.all().count == 2, "and the first finds its own again")
for month in 1...12 { SharedStore.now = at(month, 28, 10, year: 2028); AllowanceLog.note(used: 5) }
for month in 1...3 { SharedStore.now = at(month, 28, 10, year: 2029); AllowanceLog.note(used: 5) }
check(AllowanceLog.all().count == AllowanceLog.monthsKept, "old months go")
AllowanceLog.forget(owner: "one"); AllowanceLog.forget(owner: "two")
check(AllowanceLog.all().isEmpty, "a deleted account leaves nothing")
SharedStore.defaults.removeObject(forKey: "allowanceLogOwner")

print(failures == 0 ? "All statistics checks passed" : "\(failures) statistics checks FAILED")
exit(failures == 0 ? 0 : 1)
