import Foundation

/// Screen Time never says how long the blocked apps were open; it only calls
/// the monitor extension when a threshold set in advance is reached. These
/// marks are how the app keeps track of the allowance and of given time.
enum UsageMarks {
    /// Minutes between two marks when counting `minutes`: every minute up to
    /// an hour, then just enough so there are never more than 60 marks
    /// (2 for two hours, 4 for four).
    static func step(minutes: Int) -> Int {
        max(1, (minutes + 59) / 60)
    }

    /// The marks between the start and `minutes`, `minutes` itself excluded
    /// (it has its own "done" event). 45 → 1…44; 120 → 2, 4…118.
    static func marks(minutes: Int) -> [Int] {
        let step = step(minutes: minutes)
        return Array(stride(from: step, to: minutes, by: step))
    }

    /// Bumped when the marks change, so a count already running on the phone
    /// is started again with the new ones. 1: every 5 minutes. 2: `step`.
    static let version = 2
}
