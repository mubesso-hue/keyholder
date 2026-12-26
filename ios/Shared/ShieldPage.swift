import UIKit

/// What the page over a locked app says and what its main button does. Kept
/// apart from the extensions so both agree, and so the wording can be tested.
enum ShieldPage: Equatable {
    /// Time from the keyholder is waiting. `saved` is time kept with "Lock
    /// again" on an everything-except block: it runs as a clock once started.
    case timeReady(seconds: Int, saved: Bool)
    /// A request was sent from this page and may not be answered yet.
    case asked(at: Date)
    case locked
    /// A focus time: everything stays shut until it ends, whatever time is left.
    case focus(until: Date)

    static func current(mode: BlockMode, creditLeft: Int, savedCredit: Int, askedAt: Date?,
                        focusUntil: Date? = nil, now: Date = Date()) -> ShieldPage {
        if let focusUntil, focusUntil > now { return .focus(until: focusUntil) }
        if mode == .selected, creditLeft >= 60 { return .timeReady(seconds: creditLeft, saved: false) }
        if mode == .allExcept, savedCredit >= 60 { return .timeReady(seconds: savedCredit, saved: true) }
        if let askedAt, now.timeIntervalSince(askedAt) < 3600 { return .asked(at: askedAt) }
        return .locked
    }

    static var current: ShieldPage {
        current(mode: SharedStore.blockMode, creditLeft: SharedStore.creditLeftSeconds,
                savedCredit: SharedStore.savedCreditSeconds, askedAt: SharedStore.pendingShieldRequestAt,
                focusUntil: SharedStore.currentFocus()?.end)
    }

    struct Text: Equatable {
        let title: String
        let subtitle: String
        let primary: String
        let secondary: String
    }

    /// `notice` is what the last button press came to ("No answer yet"); it
    /// takes the place of the first line. `emergencyEnds` adds when the
    /// emergency unlock is over.
    func text(holder: String, notice: String? = nil, emergencyEnds: String? = nil) -> Text {
        let title: String
        var subtitle: String
        let primary: String
        switch self {
        case .timeReady(let seconds, _):
            title = String(localized: "You have \(Self.minutes(seconds))")
            subtitle = String(localized: "\(holder) gave you time until midnight.")
            primary = String(localized: "Use my time")
        case .asked(let at):
            title = String(localized: "Waiting for \(holder)")
            subtitle = String(localized: "You asked at \(Self.clock(at)).")
            primary = String(localized: "Check for an answer")
        case .locked:
            title = String(localized: "Phone down. Look up.")
            subtitle = String(localized: "\(holder) holds the key to this app.")
            // The line above already says who; a name too long for the button is left out.
            primary = Self.fitsButton(holder) ? String(localized: "Ask \(holder)") : String(localized: "Ask for time")
        case .focus(let until):
            title = String(localized: "Focus time")
            subtitle = String(localized: "Until \(Self.clock(until)). Any time you have waits until then.")
            primary = String(localized: "OK")
        }
        if let notice { subtitle = notice }
        if let emergencyEnds { subtitle += String(localized: "\n\nYour emergency unlock ends \(emergencyEnds).") }
        return Text(title: title, subtitle: subtitle, primary: primary, secondary: String(localized: "Close"))
    }

    /// Whether a name fits on one line of the page's main button. iOS draws that
    /// button and nothing about it can be changed: it is narrow, wraps its words
    /// and has room for two lines. A third is cut off, with the top of the first.
    /// "Demander à" takes one line, so the name has to fit on the other.
    static func fitsButton(_ name: String) -> Bool {
        let size = UIFontMetrics(forTextStyle: .body).scaledValue(for: 17)
        let font = UIFont.systemFont(ofSize: size, weight: .semibold)
        return (name as NSString).size(withAttributes: [.font: font]).width <= 96
    }

    /// "12 min", "1 h 5 min".
    static func minutes(_ seconds: Int) -> String { LockStatus.span(minutes: seconds / 60) }

    static func clock(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }
}

/// Opening the apps from the locked-app page, without the app.
enum ShieldUnlock {
    /// Starts time this phone already knows about (picked apps): Screen Time
    /// counts it, the shields lift.
    static func useKnownTime() -> Bool {
        guard SharedStore.blockActive, SharedStore.blockMode == .selected, SharedStore.creditLeftSeconds > 0,
              !SharedStore.inFocus(), MonitorScheduler.ensureCreditCounting() else { return false }
        ShieldController.liftShieldsKeepingRemovalDenied()
        SharedStore.pendingShieldRequestAt = nil
        return true
    }

    /// Whether the server's answer to `status` says the account has no lock on.
    /// Only a clear answer counts: no connection, an error or a field missing is no.
    static func saysEnded(_ answer: [String: Any]?) -> Bool {
        answer?["ok"] as? Bool == true && answer?["active"] as? Bool == false
    }

    /// The lock ended on the server and this phone never heard: notifications
    /// off, Keyholder not opened since. Lets the apps go, as opening Keyholder
    /// would. Without this, a lock lived on here after Keyholder Plus ended.
    static func letGoIfEnded(_ answer: [String: Any]?) -> Bool {
        guard SharedStore.blockActive, saysEnded(answer) else { return false }
        SharedStore.note("lock ended on the server")
        ShieldController.clearEverything()
        SharedStore.clearBlockState()
        MonitorScheduler.ensureFocus()
        return true
    }

    /// Takes the server's answer to `status` or `use_time` and opens the apps
    /// if it says there is time. Nil when the answer says nothing about time
    /// (a server from before the page could ask).
    static func apply(_ answer: [String: Any], now: Date = Date()) -> Bool? {
        guard answer["credit_seconds"] != nil || answer["unlock_until"] != nil || answer["block_id"] != nil else { return nil }
        guard SharedStore.blockActive, answer["active"] as? Bool == true,
              let blockID = answer["block_id"] as? String,
              blockID.lowercased() == SharedStore.blockID?.lowercased() else { return false }

        if let epoch = (answer["unlock_until"] as? NSNumber)?.doubleValue {
            let until = Date(timeIntervalSince1970: epoch)
            if until > now {
                do {
                    try MonitorScheduler.schedule(.unlockWindow, until: until)
                } catch {
                    // Nothing would lock the apps again when the time is up.
                    SharedStore.note("page: unlock window failed: \(error)")
                    return false
                }
                SharedStore.unlockUntil = until
                SharedStore.pendingShieldRequestAt = nil
                // During a focus time the clock waits; the focus end opens the apps.
                if SharedStore.inFocus() { return false }
                ShieldController.liftShieldsKeepingRemovalDenied()
                return true
            }
        }
        let credit = (answer["credit_seconds"] as? NSNumber)?.intValue ?? 0
        let used = (answer["credit_used_seconds"] as? NSNumber)?.intValue ?? 0
        // Judged before the new figures: time arriving when none was left starts a new bar.
        let barAfresh = SharedStore.creditBarStartsAfresh
        // When it ends: midnight on the day it was given. Absent from older
        // servers (nothing ends), null when nothing is left.
        if answer.keys.contains("credit_expires_at") {
            SharedStore.creditExpiresAt = (answer["credit_expires_at"] as? NSNumber)
                .map { Date(timeIntervalSince1970: $0.doubleValue) }
        }
        SharedStore.creditSeconds = credit
        guard SharedStore.blockMode == .selected, SharedStore.creditBlockID?.lowercased() == blockID.lowercased() else { return false }
        SharedStore.noteCreditUsed(used)
        SharedStore.creditReportedSeconds = max(SharedStore.creditReportedSeconds, used)
        SharedStore.creditTotalSeconds = used + credit
        if barAfresh { SharedStore.startCreditBar() }
        return useKnownTime()
    }
}
