import Foundation

/// What the page over a locked app says and what its main button does. Kept
/// apart from the extensions so both agree, and so the wording can be tested.
enum ShieldPage: Equatable {
    /// Time from the keyholder is waiting. `saved` is time kept with "Lock
    /// again" on an everything-except block: it runs as a clock once started.
    case timeReady(seconds: Int, saved: Bool)
    /// A request was sent from this page and may not be answered yet.
    case asked(at: Date)
    case locked

    static func current(mode: BlockMode, creditLeft: Int, savedCredit: Int, askedAt: Date?, now: Date = Date()) -> ShieldPage {
        if mode == .selected, creditLeft >= 60 { return .timeReady(seconds: creditLeft, saved: false) }
        if mode == .allExcept, savedCredit >= 60 { return .timeReady(seconds: savedCredit, saved: true) }
        if let askedAt, now.timeIntervalSince(askedAt) < 3600 { return .asked(at: askedAt) }
        return .locked
    }

    static var current: ShieldPage {
        current(mode: SharedStore.blockMode, creditLeft: SharedStore.creditLeftSeconds,
                savedCredit: SharedStore.creditSeconds, askedAt: SharedStore.pendingShieldRequestAt)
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
        var lead: String
        let help: String
        let primary: String
        switch self {
        case .timeReady(let seconds, let saved):
            let minutes = Self.minutes(seconds)
            title = "You have \(minutes)"
            lead = "\(holder) gave you time."
            help = saved
                ? "Use my time opens your apps for \(minutes) in a row. Lock again in Keyholder to keep what's left."
                : "Use my time opens your locked apps. Only the minutes you spend in them count."
            primary = "Use my time"
        case .asked(let at):
            title = "Waiting for \(holder)"
            lead = "You asked at \(Self.clock(at))."
            help = "Check for an answer opens this app if \(holder) has given you time."
            primary = "Check for an answer"
        case .locked:
            title = "Phone down. Look up."
            lead = "\(holder) holds the key to this app."
            help = "Ask \(holder) sends a request for time."
            primary = "Ask \(holder)"
        }
        if let notice { lead = notice }
        var subtitle = "\(lead)\n\n\(help) Close takes you back to your home screen."
        if let emergencyEnds { subtitle += "\n\nYour emergency unlock ends \(emergencyEnds)." }
        return Text(title: title, subtitle: subtitle, primary: primary, secondary: "Close")
    }

    /// "12 min", "1 h 5 min".
    static func minutes(_ seconds: Int) -> String {
        let m = max(1, seconds / 60)
        if m < 60 { return "\(m) min" }
        return m % 60 == 0 ? "\(m / 60) h" : "\(m / 60) h \(m % 60) min"
    }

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
              MonitorScheduler.ensureCreditCounting() else { return false }
        ShieldController.liftShieldsKeepingRemovalDenied()
        SharedStore.pendingShieldRequestAt = nil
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
                ShieldController.liftShieldsKeepingRemovalDenied()
                return true
            }
        }
        let credit = (answer["credit_seconds"] as? NSNumber)?.intValue ?? 0
        let used = (answer["credit_used_seconds"] as? NSNumber)?.intValue ?? 0
        SharedStore.creditSeconds = credit
        guard SharedStore.blockMode == .selected, SharedStore.creditBlockID?.lowercased() == blockID.lowercased() else { return false }
        SharedStore.noteCreditUsed(used)
        SharedStore.creditReportedSeconds = max(SharedStore.creditReportedSeconds, used)
        SharedStore.creditTotalSeconds = used + credit
        return useKnownTime()
    }
}
