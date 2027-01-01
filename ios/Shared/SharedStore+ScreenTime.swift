import Foundation
import FamilyControls
import DeviceActivity

/// The part of the App Group storage made of Screen Time's own types: apps,
/// categories and activity names. Not in the widgets, which have no Screen
/// Time access.
extension SharedStore {
    // MARK: Blocked apps

    /// The apps and categories the user chose. Opaque tokens; only valid on this device.
    static var selection: FamilyActivitySelection? {
        get {
            guard let data = defaults.data(forKey: Key.selection) else { return nil }
            return try? JSONDecoder().decode(FamilyActivitySelection.self, from: data)
        }
        set {
            if let newValue, let data = try? JSONEncoder().encode(newValue) {
                defaults.set(data, forKey: Key.selection)
            } else {
                defaults.removeObject(forKey: Key.selection)
            }
        }
    }

    /// The apps that stay open in everything-except mode. Remembered between
    /// locks, so after the first time the essentials are already set up.
    static var allowedSelection: FamilyActivitySelection? {
        get {
            guard let data = defaults.data(forKey: Key.allowedSelection) else { return nil }
            return try? JSONDecoder().decode(FamilyActivitySelection.self, from: data)
        }
        set {
            if let newValue, let data = try? JSONEncoder().encode(newValue) {
                defaults.set(data, forKey: Key.allowedSelection)
            } else {
                defaults.removeObject(forKey: Key.allowedSelection)
            }
        }
    }

    /// The selection that shields the current or next block, for a mode.
    static func selection(for mode: BlockMode) -> FamilyActivitySelection {
        switch mode {
        case .selected: return selection ?? FamilyActivitySelection()
        case .allExcept: return allowedSelection ?? FamilyActivitySelection(includeEntireCategory: true)
        }
    }

    /// An app change sent to the keyholder and not yet answered.
    static var pendingAppChange: PendingAppChange? {
        get {
            guard let data = defaults.data(forKey: Key.pendingAppChange) else { return nil }
            return try? JSONDecoder().decode(PendingAppChange.self, from: data)
        }
        set {
            if let newValue, let data = try? JSONEncoder().encode(newValue) {
                defaults.set(data, forKey: Key.pendingAppChange)
            } else {
                defaults.removeObject(forKey: Key.pendingAppChange)
            }
        }
    }

    // MARK: Daily allowance

    /// The apps Screen Time counts for the allowance. On a block of picked
    /// apps it mirrors the blocked apps (`MonitorScheduler.alignAllowanceApps`);
    /// on everything-except it's the apps chosen for it, remembered between locks.
    static var allowanceSelection: FamilyActivitySelection? {
        get {
            guard let data = defaults.data(forKey: Key.allowanceSelection) else { return nil }
            return try? JSONDecoder().decode(FamilyActivitySelection.self, from: data)
        }
        set {
            if let newValue, let data = try? JSONEncoder().encode(newValue) {
                defaults.set(data, forKey: Key.allowanceSelection)
            } else {
                defaults.removeObject(forKey: Key.allowanceSelection)
            }
            // The widgets can't read the apps, only that there are some.
            defaults.set(newValue.map { !AppChangePlan.isEmpty($0) } ?? false, forKey: Key.allowanceHasApps)
        }
    }

    /// True while today's allowance apps may be open. Not while the phone's
    /// date looks set by hand: Screen Time would start counting a new day.
    static var allowanceAvailableToday: Bool {
        guard allowanceMinutes > 0, allowanceExhaustedDay != today, !clockLooksMoved,
              let selection = allowanceSelection, !AppChangePlan.isEmpty(selection) else { return false }
        return true
    }

    // MARK: Given time counted by Screen Time

    /// The apps the running count covers.
    static var creditCountedSelection: FamilyActivitySelection? {
        get {
            guard let data = defaults.data(forKey: "creditCountedSelection") else { return nil }
            return try? JSONDecoder().decode(FamilyActivitySelection.self, from: data)
        }
        set {
            if let newValue, let data = try? JSONEncoder().encode(newValue) {
                defaults.set(data, forKey: "creditCountedSelection")
            } else {
                defaults.removeObject(forKey: "creditCountedSelection")
            }
        }
    }

    // MARK: Screen Time's activities

    /// When a one-off DeviceActivity window (unlock, Break Glass) is meant to end.
    static func scheduledEnd(for name: DeviceActivityName) -> Date? {
        defaults.object(forKey: "scheduledEnd.\(name.rawValue)") as? Date
    }

    static func setScheduledEnd(_ date: Date?, for name: DeviceActivityName) {
        defaults.set(date, forKey: "scheduledEnd.\(name.rawValue)")
    }

    /// Noted before stopping or starting: Screen Time's echoes can arrive first.
    static func noteStarted(_ names: [DeviceActivityName], at date: Date = Date()) {
        var stored = defaults.dictionary(forKey: "activityStartedAt") as? [String: Double] ?? [:]
        for name in names { stored[name.rawValue] = date.timeIntervalSince1970 }
        defaults.set(stored, forKey: "activityStartedAt")
    }

    static func forgetStarted(_ names: [DeviceActivityName]) {
        var stored = defaults.dictionary(forKey: "activityStartedAt") as? [String: Double] ?? [:]
        for name in names { stored[name.rawValue] = nil }
        defaults.set(stored, forKey: "activityStartedAt")
    }

    /// The state the repair rules read, from what's stored now.
    static func repairState() -> ScreenTimeRepair.State {
        ScreenTimeRepair.State(
            blockActive: blockActive,
            unlockUntil: unlockUntil,
            breakGlassEndsAt: breakGlassEndsAt,
            creditEnd: isOpenForGivenTime ? scheduledEnd(for: .credit) : nil,
            creditCheckEnd: isOpenForGivenTime ? scheduledEnd(for: .creditCheck) : nil,
            allowanceOn: allowanceMinutes > 0 && allowanceSelection.map { !AppChangePlan.isEmpty($0) } == true,
            allowanceUsedUp: allowanceExhaustedDay == today,
            allowanceTodayStartedAt: startedAt[DeviceActivityName.allowanceToday.rawValue],
            focusBoundaries: blockActive ? focusSchedule.boundaries : []
        )
    }

    // MARK: When a block ends

    static func clearBlockState() {
        blockID = nil
        blockActive = false
        blockOwnerID = nil
        unlockUntil = nil
        breakGlassEndsAt = nil
        pendingShieldRequestAt = nil
        shieldNotice = nil
        shieldPageOfferedTime = false
        pendingAppChange = nil
        allowanceMinutes = 0
        allowanceDays = nil
        allowanceExhaustedDay = nil
        allowanceSetAt = nil
        creditSeconds = 0
        givenClockUntil = nil
        creditBlockID = nil
        creditTotalSeconds = 0
        creditUsedSeconds = 0
        creditReportedSeconds = 0
        creditBarBaseUsed = nil
        creditCountingTotal = nil
        creditCountedSelection = nil
        creditMarkAt = nil
        creditExpiresAt = nil
        denyAppRemoval = false
    }
}
