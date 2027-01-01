import Foundation

/// What the server's answer to `status` says about time from the keyholder,
/// written down for the page over a locked app. It only keeps figures and never
/// touches the shields, so the notification helper can use it without Screen
/// Time access.
struct GivenTimeNews: Equatable {
    /// Everything-except: the clock already runs, until then.
    var clockUntil: Date?
    /// Picked apps: seconds left and used. Everything-except: time saved, in `left`.
    var left = 0
    var used = 0
    /// Midnight on the day it was given; nil when nothing is left.
    var expiresAt: Date?
    /// Older servers don't say when it ends: then what's stored stays.
    var saysExpiry = false
    /// Whether a request still waits for an answer.
    var waiting: Bool?

    /// Nil when the answer isn't about the block this phone has on.
    init?(_ answer: [String: Any], blockID: String?, now: Date = Date()) {
        guard answer["active"] as? Bool == true,
              let theirs = answer["block_id"] as? String, let blockID,
              theirs.lowercased() == blockID.lowercased() else { return nil }
        if let epoch = (answer["unlock_until"] as? NSNumber)?.doubleValue {
            let until = Date(timeIntervalSince1970: epoch)
            if until > now { clockUntil = until }
        }
        left = (answer["credit_seconds"] as? NSNumber)?.intValue ?? 0
        used = (answer["credit_used_seconds"] as? NSNumber)?.intValue ?? 0
        saysExpiry = answer.keys.contains("credit_expires_at")
        expiresAt = (answer["credit_expires_at"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) }
        waiting = answer["waiting"] as? Bool
    }

    /// Takes the figures of time counted by Screen Time. False when they aren't
    /// for this phone to count: an everything-except block, or one it hasn't
    /// started counting for.
    func takeFigures(blockID: String) -> Bool {
        // Judged before the new figures: time arriving when none was left starts a new bar.
        let barAfresh = SharedStore.creditBarStartsAfresh
        if saysExpiry { SharedStore.creditExpiresAt = expiresAt }
        SharedStore.creditSeconds = left
        guard SharedStore.blockMode == .selected,
              SharedStore.creditBlockID?.lowercased() == blockID.lowercased() else { return false }
        SharedStore.noteCreditUsed(used)
        SharedStore.creditReportedSeconds = max(SharedStore.creditReportedSeconds, used)
        SharedStore.creditTotalSeconds = used + left
        if barAfresh { SharedStore.startCreditBar() }
        return true
    }

    /// From a notification that Keyholder isn't running to hear: the page over
    /// a locked app then says "You have 15 min" and its button opens the apps.
    static func record(_ answer: [String: Any], now: Date = Date()) {
        guard SharedStore.blockActive, let blockID = SharedStore.blockID,
              let news = GivenTimeNews(answer, blockID: blockID, now: now) else { return }
        SharedStore.givenClockUntil = news.clockUntil
        if news.clockUntil == nil {
            _ = news.takeFigures(blockID: blockID)
        } else {
            // Time saved went into the clock that runs: none of it is left to offer after.
            SharedStore.creditSeconds = news.left
        }
        // Answered, with time or with no: the page stops saying "Waiting".
        if news.waiting == false {
            SharedStore.pendingShieldRequestAt = nil
            SharedStore.shieldNotice = nil
        }
    }
}
