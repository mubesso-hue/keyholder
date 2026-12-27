import Foundation

/// Keeps Keyholder's Screen Time activities going when something else stops them. Another
/// Screen Time app starting a watch of its own, Screen Time access changing for any app, or
/// iOS itself can end them: Screen Time then tells the extension the interval ended, or says
/// nothing and drops it. The extension answers at its next callback by starting what was
/// stopped, so a block holds without Keyholder being opened. The daily heartbeat makes sure
/// there is always an interval running to hear of a stop.
///
/// Never asks whether Screen Time access is granted: in the background, and for a few
/// seconds after launch, it can read "not determined" while access is fine. Starting an
/// activity simply fails if access is really gone.
///
/// Compiled into every target, so it uses Foundation only.
enum ScreenTimeRepair {
    /// The activities Keyholder gives Screen Time (`DeviceActivityName`).
    enum Activity {
        static let unlockWindow = "unlockWindow"
        static let breakGlass = "breakGlass"
        static let allowance = "allowance"
        static let allowanceToday = "allowanceToday"
        static let heartbeat = "heartbeat"
        static let credit = "credit"
        static let creditCheck = "creditCheck"
    }

    /// What Screen Time just told the extension.
    enum Callback: Equatable {
        case started(String)
        case ended(String)
    }

    /// When an activity's current interval is meant to end.
    enum End: Equatable {
        /// A one-off window: unlock, Break Glass, given time and its check.
        case at(Date)
        /// A daily interval, by minutes after midnight.
        case daily(minutes: Int)
    }

    /// What the App Group says the phone is doing, as far as Screen Time is concerned.
    struct State: Equatable {
        var blockActive = false
        var unlockUntil: Date?
        var breakGlassEndsAt: Date?
        /// When the given-time count ends; nil when it isn't counting.
        var creditEnd: Date?
        /// When the clock next checks on given time; nil when it isn't counting.
        var creditCheckEnd: Date?
        /// The block has an allowance with apps to count.
        var allowanceOn = false
        /// Today's allowance has run out.
        var allowanceUsedUp = false
        /// When Keyholder last started today's cap (`allowanceToday`).
        var allowanceTodayStartedAt: Date?
        /// Minutes after midnight when focus times start or end (`FocusTrigger`).
        var focusBoundaries: Set<Int> = []
    }

    /// Starting an activity makes Screen Time report the old interval ending: an echo of
    /// Keyholder's own call, not a stop. And an app that answers every stop by starting its
    /// own watch again would stop Keyholder's straight back: stopped again this soon after
    /// Keyholder started any activity, it is let be rather than take turns knocking each
    /// other out, and started at the next callback instead.
    static let echoWindow: TimeInterval = 2 * 60
    /// A one-off window ending this close to its time ended as planned.
    static let endTolerance: TimeInterval = 60
    /// A daily interval ending this close to its time — Screen Time can be a little late —
    /// ended as planned.
    static let dailyEndToleranceMinutes = 5
    /// The daily intervals run midnight to 23:59.
    static let dayEndMinutes = 23 * 60 + 59

    /// Whether Keyholder started any activity within the echo window. A clock set back
    /// doesn't count.
    static func startedRecently(_ startedAt: [String: Date], now: Date) -> Bool {
        startedAt.values.contains { started in
            let age = now.timeIntervalSince(started)
            return age >= 0 && age < echoWindow
        }
    }

    /// The activities that should be running now, with when each should end.
    static func wanted(_ state: State, now: Date, calendar: Calendar = .current) -> [String: End] {
        guard state.blockActive else { return [:] }
        var ends: [String: End] = [Activity.heartbeat: .daily(minutes: dayEndMinutes)]
        func window(_ name: String, _ end: Date?) {
            if let end, end.timeIntervalSince(now) > endTolerance { ends[name] = .at(end) }
        }
        window(Activity.unlockWindow, state.unlockUntil)
        window(Activity.breakGlass, state.breakGlassEndsAt)
        window(Activity.credit, state.creditEnd)
        window(Activity.creditCheck, state.creditCheckEnd)
        if state.allowanceOn {
            ends[Activity.allowance] = .daily(minutes: dayEndMinutes)
            // Today's cap runs to midnight of the day it was started, while there's
            // allowance left to count.
            if !state.allowanceUsedUp, let started = state.allowanceTodayStartedAt,
               calendar.isDate(started, inSameDayAs: now) {
                ends[Activity.allowanceToday] = .daily(minutes: dayEndMinutes)
            }
        }
        for minute in state.focusBoundaries {
            ends[FocusTrigger.name(minute)] = .daily(minutes: FocusTrigger.interval(for: minute).end)
        }
        return ends
    }

    /// The activities to start again after `callback`: any wanted that Screen Time no
    /// longer has, and the one that just ended, if it ended before its time.
    static func toRearm(
        after callback: Callback,
        running: Set<String>,
        wanted: [String: End],
        startedAt: [String: Date],
        now: Date,
        calendar: Calendar = .current
    ) -> Set<String> {
        guard !startedRecently(startedAt, now: now) else { return [] }
        var names = Set(wanted.keys).subtracting(running)
        if case .ended(let activity) = callback, let end = wanted[activity], !isNear(end, now, calendar: calendar) {
            names.insert(activity)
        }
        return names
    }

    private static func isNear(_ end: End, _ now: Date, calendar: Calendar) -> Bool {
        switch end {
        case .at(let date):
            return date.timeIntervalSince(now) <= endTolerance
        case .daily(let minutes):
            let parts = calendar.dateComponents([.hour, .minute], from: now)
            let current = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
            let apart = abs(current - minutes) % (24 * 60)
            return min(apart, 24 * 60 - apart) <= dailyEndToleranceMinutes
        }
    }
}
