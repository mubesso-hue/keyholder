import Foundation
import Testing
@testable import Keyholder

/// Given time has to end by itself, with nobody opening Keyholder: by Screen
/// Time's count, and by the clock when that count comes late.
@Suite("Given time ends by itself")
struct GivenTimeTests {
    private let start = Date(timeIntervalSince1970: 1_798_393_892)

    private func minutes(_ m: Double) -> Date { start.addingTimeInterval(m * 60) }

    @Test("The check comes when the time could first all be used, and a minute")
    func whenToCheck() {
        #expect(GivenTime.checkTime(left: 1800, now: start) == minutes(31))
        #expect(GivenTime.checkTime(left: 60, now: start) == minutes(2))
    }

    @Test("Being counted: a mark as recent as the marks are apart, and a minute")
    func beingCounted() {
        #expect(GivenTime.isBeingCounted(lastMark: minutes(30), markMinutes: 1, now: minutes(31)))
        #expect(!GivenTime.isBeingCounted(lastMark: minutes(29), markMinutes: 1, now: minutes(31)))
        // Two hours are counted every 2 minutes.
        #expect(GivenTime.isBeingCounted(lastMark: minutes(28.5), markMinutes: UsageMarks.step(minutes: 120), now: minutes(31)))
        #expect(!GivenTime.isBeingCounted(lastMark: nil, markMinutes: 1, now: minutes(31)))
        // The phone's clock was set back.
        #expect(!GivenTime.isBeingCounted(lastMark: minutes(40), markMinutes: 1, now: minutes(31)))
    }

    @Test("At the check: nothing left shuts, even with a mark just in")
    func usedUp() {
        #expect(GivenTime.atCheck(left: 0, lastMark: minutes(31), markMinutes: 1, now: minutes(31)) == .shut)
    }

    @Test("At the check: time left and marks coming in, the apps stay open")
    func stillCounting() {
        #expect(GivenTime.atCheck(left: 600, lastMark: minutes(30.5), markMinutes: 1, now: minutes(31)) == .checkAgain)
    }

    @Test("At the check: open with no marks coming in, the apps shut")
    func countIsLate() {
        #expect(GivenTime.atCheck(left: 600, lastMark: minutes(20), markMinutes: 1, now: minutes(31)) == .shut)
        #expect(GivenTime.atCheck(left: 1800, lastMark: nil, markMinutes: 1, now: minutes(31)) == .shut)
    }

    /// Someone who never leaves the app, on a phone that hands the marks over
    /// in batches of `batch` minutes, or never. Returns when the apps shut, in
    /// minutes after the start.
    private func shutsAt(given: Int, batch: Int?) -> Int {
        var used = 0
        var lastMark: Date?
        var check = GivenTime.checkTime(left: given * 60, now: start)
        for minute in 1...(given * 4) {
            let now = minutes(Double(minute))
            if let batch, minute % batch == 0 {
                used = min(given, minute)
                lastMark = now
                if used == given { return minute }
            }
            guard now >= check else { continue }
            let left = (given - used) * 60
            if GivenTime.atCheck(left: left, lastMark: lastMark, markMinutes: UsageMarks.step(minutes: given), now: now) == .shut {
                return minute
            }
            check = GivenTime.checkTime(left: left, now: now)
        }
        return .max
    }

    @Test("Marks on time: 30 minutes last 30 minutes")
    func onTime() {
        #expect(shutsAt(given: 30, batch: 1) == 30)
        #expect(shutsAt(given: 5, batch: 1) == 5)
    }

    @Test("No marks at all: shut a minute after the time is over")
    func neverCounted() {
        #expect(shutsAt(given: 30, batch: nil) == 31)
    }

    @Test("Marks late and several at once: shut within a few minutes", arguments: 2...25)
    func batches(of batch: Int) {
        let shut = shutsAt(given: 30, batch: batch)
        #expect(shut >= 30)
        #expect(shut <= 34)
    }
}
