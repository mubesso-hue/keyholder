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

    /// How far the phone's clock may be from the trusted time before it
    /// counts as set by hand. With automatic time it's within a second or two.
    static let movedTolerance: TimeInterval = 5 * 60

    /// Whether the phone's date or time looks set by hand. Long after a
    /// reboot the anchor gives an early time, which looks the same; the phone
    /// then asks the server (any answer re-anchors), so it doesn't last.
    static func looksMoved(wall: Date, anchor: Anchor?, continuous: TimeInterval = continuousSeconds()) -> Bool {
        guard let trusted = earliestNow(anchor: anchor, continuous: continuous) else { return false }
        return abs(wall.timeIntervalSince(trusted)) > movedTolerance
    }

    /// The time to tell the day by: the phone's clock, unless it looks set by
    /// hand, then the trusted time. Time zones stay the phone's, so travel works.
    static func now(wall: Date, anchor: Anchor?, continuous: TimeInterval = continuousSeconds()) -> Date {
        guard looksMoved(wall: wall, anchor: anchor, continuous: continuous),
              let trusted = earliestNow(anchor: anchor, continuous: continuous) else { return wall }
        return trusted
    }

    /// The server's time from an HTTP `Date` header, "Tue, 08 Dec 2026 06:40:00 GMT".
    /// It is when the answer was made, so a little early: never late.
    static func date(httpHeader value: String?) -> Date? {
        guard let value else { return nil }
        return httpDate.date(from: value)
    }

    private static let httpDate: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "GMT")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return formatter
    }()

    /// Whether `deadline` has certainly passed (within `tolerance`).
    static func hasPassed(_ deadline: Date, anchor: Anchor?, tolerance: TimeInterval,
                          continuous: TimeInterval = continuousSeconds()) -> Bool {
        guard let now = earliestNow(anchor: anchor, continuous: continuous) else { return false }
        return deadline.timeIntervalSince(now) <= tolerance
    }
}
