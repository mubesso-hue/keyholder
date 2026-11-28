import Foundation

/// Tells the time without trusting the date in Settings.
///
/// The emergency unlock wait ends on the phone, possibly offline, so the
/// monitor extension has to decide by itself whether the wait is over. The
/// wall clock can be set forward by hand. The continuous clock can't: it
/// counts seconds since boot, through sleep. Anchored to the server's time at
/// the last refresh, it gives a time that is right, or too early after a
/// reboot, but never too late. "Too early" only means the phone asks the
/// server instead of deciding alone.
enum TrustedClock {
    struct Anchor: Equatable {
        let serverTime: Date
        let continuous: TimeInterval
    }

    /// Seconds since boot, counting sleep.
    static func continuousSeconds() -> TimeInterval {
        TimeInterval(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1_000_000_000
    }

    /// The earliest the real time can be, or nil without an anchor.
    static func earliestNow(anchor: Anchor?, continuous: TimeInterval = continuousSeconds()) -> Date? {
        guard let anchor else { return nil }
        // After a reboot the counter starts again. Smaller than the anchor:
        // nothing can be said. Larger: at least this much time has passed.
        guard continuous >= anchor.continuous else { return nil }
        return anchor.serverTime.addingTimeInterval(continuous - anchor.continuous)
    }

    /// Whether `deadline` has certainly passed (within `tolerance`).
    static func hasPassed(_ deadline: Date, anchor: Anchor?, tolerance: TimeInterval,
                          continuous: TimeInterval = continuousSeconds()) -> Bool {
        guard let now = earliestNow(anchor: anchor, continuous: continuous) else { return false }
        return deadline.timeIntervalSince(now) <= tolerance
    }
}
