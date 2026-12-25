import Foundation

/// The two widgets, by the names iOS knows them by. Never change these: a
/// widget already on someone's Home Screen is found by its kind.
enum WidgetKind: String, CaseIterable {
    /// Whether the apps are locked, and how much time is left.
    case time = "KeyholderTime"
    case streak = "KeyholderStreak"
}

/// Where a widget's button leads: `keyholder://ask`, the page to ask for time.
enum WidgetLink {
    static let ask = URL(string: "keyholder://ask")!

    static func isAsk(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "keyholder" && url.host?.lowercased() == "ask"
    }
}

/// What the widgets read, and what they were last told. No Screen Time types
/// here: a widget has no access to them.
extension SharedStore {
    /// Whether the allowance has apps. Kept beside them by `allowanceSelection`;
    /// on a phone that chose them before this was kept, having a choice counts.
    static var allowanceHasApps: Bool {
        defaults.object(forKey: Key.allowanceHasApps) as? Bool ?? (defaults.data(forKey: Key.allowanceSelection) != nil)
    }

    /// The signed-in account's streak, as last heard from the server.
    static var streak: StreakState? {
        get { defaults.data(forKey: "streak").flatMap { try? JSONDecoder().decode(StreakState.self, from: $0) } }
        set {
            if let newValue, let data = try? JSONEncoder().encode(newValue) {
                defaults.set(data, forKey: "streak")
            } else {
                defaults.removeObject(forKey: "streak")
            }
        }
    }

    /// Everything the lock's status is worked out from, now.
    static func lockFacts(now: Date = Date()) -> LockFacts {
        var facts = LockFacts()
        facts.locked = blockActive
        facts.holder = holderName
        facts.focus = focusSchedule
        facts.clockEnd = unlockUntil
        // Not while the date looks set by hand: the allowance is shut then.
        facts.allowanceOn = allowanceHasApps && !clockLooksMoved
        facts.allowanceToday = allowanceMinutes
        facts.allowanceUsed = allowanceUsedToday
        facts.allowanceDone = allowanceExhaustedDay == today
        facts.allowanceWeek = allowanceSchedule
        if creditCountingTotal != nil {
            facts.givenLeft = creditLeftSeconds
            facts.givenWhole = creditBarTotalSeconds
            facts.givenEnds = creditExpiresAt
        }
        facts.readAt = now
        facts.shift = trustedNow.timeIntervalSince(now)
        // Read a moment apart, they are never exactly equal.
        if abs(facts.shift) < 1 { facts.shift = 0 }
        return facts
    }

    /// What a widget was last asked to show.
    static func widgetTold(_ kind: WidgetKind) -> WidgetTold? {
        defaults.data(forKey: "widgetTold.\(kind.rawValue)").flatMap { try? JSONDecoder().decode(WidgetTold.self, from: $0) }
    }

    static func setWidgetTold(_ told: WidgetTold, _ kind: WidgetKind) {
        guard let data = try? JSONEncoder().encode(told) else { return }
        defaults.set(data, forKey: "widgetTold.\(kind.rawValue)")
    }

    /// The least memory the monitor had left after its work, in bytes.
    static var monitorMemoryLow: Int? { defaults.object(forKey: "monitorMemoryLow") as? Int }

    static func noteMonitorMemory(_ free: Int) {
        guard free > 0, free < monitorMemoryLow ?? .max else { return }
        defaults.set(free, forKey: "monitorMemoryLow")
    }

    /// When iOS last asked a widget what to show: it is on the phone.
    static func noteWidgetSeen(_ kind: WidgetKind, at date: Date = Date()) {
        defaults.set(date, forKey: "widgetSeenAt.\(kind.rawValue)")
    }

    /// Whether a widget is on the phone. iOS asks each at least twice a day,
    /// so one not heard of for three days has been taken off.
    static func widgetInUse(_ kind: WidgetKind, now: Date = Date()) -> Bool {
        guard let seen = defaults.object(forKey: "widgetSeenAt.\(kind.rawValue)") as? Date else { return false }
        return abs(now.timeIntervalSince(seen)) < 3 * 86_400
    }
}

/// What a widget shows, to tell whether it has to be drawn again.
struct WidgetTold: Codable, Equatable {
    /// "allowance", "given"… for time counted by use.
    var counting: String?
    /// Minutes left of it, and out of how many.
    var left = 0
    var whole = 0
    /// Everything else, as text.
    var rest: String

    static func time(_ facts: LockFacts, sky: String, now: Date = Date()) -> WidgetTold {
        var told = WidgetTold(rest: "")
        var words = ""
        switch facts.status(at: now) {
        case .notLocked: words = "not locked"
        case .locked: words = "locked"
        case .focus(let until): words = "focus \(Int(until.timeIntervalSince1970))"
        case .clock(let until): words = "clock \(Int(until.timeIntervalSince1970))"
        case .allowance(let left, let whole):
            told.counting = "allowance"
            told.left = left
            told.whole = whole
        case .given(let left, let whole):
            told.counting = "given"
            told.left = left
            told.whole = whole
        }
        // What the hours ahead were worked out from.
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let focus = (try? encoder.encode(facts.focus)).map { String(decoding: $0, as: UTF8.self) } ?? ""
        told.rest = [words, facts.holder ?? "", focus, "\(facts.allowanceOn) \(facts.allowanceWeek.days)",
                     "\(facts.clockEnd.map { Int($0.timeIntervalSince1970) } ?? 0)", sky].joined(separator: "|")
        return told
    }

    static func streak(_ streak: StreakState?, sky: String) -> WidgetTold {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let state = streak.flatMap { try? encoder.encode($0) }.map { String(decoding: $0, as: UTF8.self) } ?? "none"
        return WidgetTold(rest: state + "|" + sky)
    }

    /// Whether the widget should be drawn again now that this is true.
    ///
    /// iOS lets a widget be drawn again some 40 to 70 times a day. Minutes
    /// counted one by one would use that up on a long allowance, and the
    /// widget would then miss the moment that matters: time's up. So the
    /// background count redraws in about fifteen steps, and by the minute
    /// for the last three. The app, in front, redraws for any difference.
    func needsRedraw(since old: WidgetTold?, sparingly: Bool) -> Bool {
        guard let old, old != self else { return old == nil }
        guard sparingly, counting != nil, counting == old.counting, whole == old.whole, rest == old.rest,
              left <= old.left else { return true }
        return left <= 3 || old.left - left >= max(1, (whole + 14) / 15)
    }
}
