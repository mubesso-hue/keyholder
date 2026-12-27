import Foundation

/// Time the keyholder gives ends at midnight where the locked person lives,
/// on the day it was given. The server works out that moment (migration
/// 0024); the phone only compares it with its trusted clock.
enum GivenTime {
    /// The day the time was given is over. No end means it never ends
    /// (a server from before the rule).
    static func expired(_ expiresAt: Date?, now: Date) -> Bool {
        guard let expiresAt else { return false }
        return now >= expiresAt
    }

    /// Seconds still to use: what was given less what was used, and none
    /// once midnight has passed.
    static func left(total: Int, used: Int, expiresAt: Date?, now: Date) -> Int {
        expired(expiresAt, now: now) ? 0 : max(0, total - used)
    }

    /// The whole of the bar that shows given time: what's left plus what was
    /// used since it last started from nothing (`baseUsed`, the running used
    /// figure then). Never less than what's left; with no base, just that.
    static func barTotal(left: Int, used: Int, baseUsed: Int?) -> Int {
        guard left > 0 else { return 0 }
        return left + max(0, used - (baseUsed ?? used))
    }

    // MARK: Making sure it ends

    /// When to check on given time by the clock. Screen Time's marks say how
    /// much is used, but iOS can hand them over late, several at once, while
    /// someone stays in one app. Time can't be used faster than the clock
    /// runs, so from now it lasts at least `left`; a minute more lets the last
    /// mark arrive by itself.
    static func checkTime(left: Int, now: Date) -> Date {
        now.addingTimeInterval(TimeInterval(left) + 60)
    }

    /// Whether marks are coming in as they do while a blocked app is open:
    /// one every `markMinutes`, and a minute's grace.
    static func isBeingCounted(lastMark: Date?, markMinutes: Int, now: Date) -> Bool {
        guard let lastMark else { return false }
        let age = now.timeIntervalSince(lastMark)
        return age >= 0 && age < TimeInterval(max(1, markMinutes) * 60 + 60)
    }

    enum AtCheck: Equatable {
        /// Used up, or open with no sign of it being counted: the apps shut.
        /// Any time left stays, and "Use my time" on the page over the app
        /// opens them again.
        case shut
        /// Some was left unused along the way and the marks are coming in.
        case checkAgain
    }

    static func atCheck(left: Int, lastMark: Date?, markMinutes: Int, now: Date) -> AtCheck {
        left > 0 && isBeingCounted(lastMark: lastMark, markMinutes: markMinutes, now: now) ? .checkAgain : .shut
    }
}
