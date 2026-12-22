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
}
