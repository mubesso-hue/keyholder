import Foundation
import FamilyControls
import ManagedSettings
import DeviceActivity

extension ManagedSettingsStore.Name {
    static let keyholder = Self("keyholder")
}

extension DeviceActivityName {
    /// Ends when an approved temporary unlock expires: shields come back.
    static let unlockWindow = Self(ScreenTimeRepair.Activity.unlockWindow)
    /// Ends when the Break Glass cooling-off completes: everything is lifted.
    static let breakGlass = Self(ScreenTimeRepair.Activity.breakGlass)
    /// Daily, midnight to midnight: counts the minutes used on allowance apps.
    static let allowance = Self(ScreenTimeRepair.Activity.allowance)
    /// Today only, after the allowance changed mid-day: caps today at what's left.
    static let allowanceToday = Self(ScreenTimeRepair.Activity.allowanceToday)
    /// Daily schedule whose callbacks give the extension a chance to send a
    /// heartbeat, and to hear of the others being stopped.
    static let heartbeat = Self(ScreenTimeRepair.Activity.heartbeat)
    /// While given time lasts on a block of picked apps: counts the minutes
    /// spent in them. Runs to the end of the day, then starts again.
    static let credit = Self(ScreenTimeRepair.Activity.credit)
    /// Ends when that time could first all be used: a check by the clock that
    /// the apps shut even if Screen Time's count comes late (`GivenTime.atCheck`).
    static let creditCheck = Self(ScreenTimeRepair.Activity.creditCheck)
}

extension DeviceActivityEvent.Name {
    /// Today's allowance is used up.
    static let allowanceDone = Self("allowance.done")
    /// Progress marks (see UsageMarks), so the app can show what's left.
    static func allowanceUsed(_ minutes: Int) -> Self { Self("allowance.used.\(minutes)") }

    /// 15 for "allowance.used.15".
    var allowanceUsedMinutes: Int? {
        let prefix = "allowance.used."
        guard rawValue.hasPrefix(prefix) else { return nil }
        return Int(rawValue.dropFirst(prefix.count))
    }

    /// Given time used so far for the block, in seconds, as a running total.
    static func creditUsed(_ seconds: Int) -> Self { Self("credit.used.\(seconds)") }

    /// 1800 for "credit.used.1800".
    var creditUsedSeconds: Int? {
        let prefix = "credit.used."
        guard rawValue.hasPrefix(prefix) else { return nil }
        return Int(rawValue.dropFirst(prefix.count))
    }
}

/// Thin wrapper over the ManagedSettings store. Used by the app and the monitor extension.
enum ShieldController {
    static let store = ManagedSettingsStore(named: .keyholder)

    static func applyShields(_ selection: FamilyActivitySelection) {
        store.shield.applications = selection.applicationTokens.isEmpty ? nil : selection.applicationTokens
        store.shield.applicationCategories = selection.categoryTokens.isEmpty
            ? nil
            : .specific(selection.categoryTokens)
        applyRemovalChoice()
        applyWebsites()
    }

    /// Re-applies whatever the user chose at Lock time, from the App Group.
    /// Used by the app and by the monitor extension when an unlock window ends
    /// or the daily allowance runs out or starts again.
    ///
    /// While today's allowance lasts, its apps stay open; the monitor extension
    /// shields them once Screen Time counts the minutes. On a block of picked
    /// apps the allowance covers all of them, so nothing is shielded meanwhile.
    ///
    /// During a focus time the allowance apps are shut too. `focusAt` is the
    /// moment to judge that by (a callback can come a little early).
    @discardableResult
    static func applyStoredShields(focusAt: Date? = nil) -> Bool {
        let allowance = SharedStore.allowanceAvailableToday && !SharedStore.inFocus(at: focusAt)
            ? SharedStore.allowanceSelection : nil
        switch SharedStore.blockMode {
        case .allExcept:
            var open = (SharedStore.allowedSelection ?? FamilyActivitySelection()).applicationTokens
            if let allowance { open.formUnion(allowance.applicationTokens) }
            store.shield.applications = nil
            store.shield.applicationCategories = .all(except: open)
            applyRemovalChoice()
            applyWebsites()
            return true
        case .selected:
            guard let selection = SharedStore.selection else { return false }
            guard let allowance else {
                applyShields(selection)
                return true
            }
            let apps = selection.applicationTokens.subtracting(allowance.applicationTokens)
            let categories = selection.categoryTokens.subtracting(allowance.categoryTokens)
            store.shield.applications = apps.isEmpty ? nil : apps
            store.shield.applicationCategories = categories.isEmpty
                ? nil
                : .specific(categories, except: allowance.applicationTokens)
            applyRemovalChoice()
            applyWebsites()
            return true
        }
    }

    /// Re-applies the block's shields unless the apps are open for time the
    /// keyholder gave: a running clock, or given time Screen Time is counting.
    /// During a focus time nothing is open.
    @discardableResult
    static func applyStoredShieldsUnlessOpen(now: Date = Date(), focusAt: Date? = nil) -> Bool {
        if SharedStore.inFocus(at: focusAt) { return applyStoredShields(focusAt: focusAt) }
        if let until = SharedStore.unlockUntil, until > now { return false }
        if SharedStore.isOpenForGivenTime { return false }
        return applyStoredShields(focusAt: focusAt)
    }

    /// The shields as they should be right now, opening as well as closing:
    /// everything shut during a focus time, open during time the keyholder
    /// gave, otherwise the block with today's allowance. Returns whether
    /// anything is shielded.
    @discardableResult
    static func applyCurrentState(now: Date = Date(), focusAt: Date? = nil) -> Bool {
        if SharedStore.inFocus(at: focusAt) { return applyStoredShields(focusAt: focusAt) }
        let at = max(now, focusAt ?? now)
        if let until = SharedStore.unlockUntil, until > at {
            liftShieldsKeepingRemovalDenied()
            return false
        }
        if SharedStore.isOpenForGivenTime {
            liftShieldsKeepingRemovalDenied()
            return false
        }
        return applyStoredShields(focusAt: focusAt)
    }

    /// Temporary unlock: apps open; deleting apps stays as chosen at Lock,
    /// and the websites stay blocked.
    static func liftShieldsKeepingRemovalDenied() {
        store.shield.applications = nil
        store.shield.applicationCategories = nil
        applyRemovalChoice()
        applyWebsites()
    }

    /// The lock's websites, through Apple's website filter: the list Screen
    /// Time calls Never Allow, which every browser on the phone obeys.
    ///
    /// They stay blocked for the whole lock, through given time and the daily
    /// allowance too: Screen Time can't count minutes on a typed address, so
    /// opening them would be time nobody counts. The apps are the way in.
    static func applyWebsites() {
        let domains = Set(SharedStore.blockedWebsites.flatMap(\.domains))
        store.webContent.blockedByFilter = domains.isEmpty
            ? nil
            : .specific(Set(domains.map { WebDomain(domain: $0) }))
    }

    /// Apple's "deny app removal" covers every app on the phone, not just
    /// Keyholder, so it is on only if the person asked for it at Lock.
    /// Without it, deleting Keyholder ends the lock: the server hears from
    /// Apple that the app is gone and tells the keyholder (migration 0017).
    static func applyRemovalChoice() {
        store.application.denyAppRemoval = SharedStore.denyAppRemoval ? true : nil
    }

    static func clearEverything() {
        store.clearAllSettings()
    }

    static var isShielding: Bool {
        if let apps = store.shield.applications, !apps.isEmpty { return true }
        return store.shield.applicationCategories != nil
    }
}

/// Schedules DeviceActivity intervals so the monitor extension fires even when
/// the app is not running. Apple requires intervals of at least 15 minutes.
enum MonitorScheduler {
    static let minimumInterval: TimeInterval = 15 * 60 + 30

    /// The habit test's activities, in TestFlight builds 31 to 36 only. iOS
    /// keeps them running after an update; they were never the lock's.
    static let retired: Set<DeviceActivityName> = [DeviceActivityName("habitTest"), DeviceActivityName("habitNight")]

    static func stopRetired() {
        let center = DeviceActivityCenter()
        let running = center.activities.filter { retired.contains($0) }
        if !running.isEmpty { center.stopMonitoring(running) }
    }

    /// Starts a one-off window that ends at `end`. Does nothing if that same
    /// window is already running: iOS reports a restarted window as ended,
    /// which made the extension put the shields back during time the
    /// keyholder had given.
    static func schedule(_ name: DeviceActivityName, until end: Date) throws {
        let center = DeviceActivityCenter()
        if center.activities.contains(name),
           let current = SharedStore.scheduledEnd(for: name),
           abs(current.timeIntervalSince(end)) < 1 {
            return
        }
        // The window is being replaced, not ending: tell the extension first.
        SharedStore.noteStarted([name])
        SharedStore.setScheduledEnd(end, for: name)
        if center.activities.contains(name) { center.stopMonitoring([name]) }

        let now = Date()
        let calendar = Calendar.current
        let components: Set<Calendar.Component> = [.year, .month, .day, .hour, .minute, .second]
        func window(_ start: Date, _ end: Date) -> DeviceActivitySchedule {
            DeviceActivitySchedule(intervalStart: calendar.dateComponents(components, from: start),
                                   intervalEnd: calendar.dateComponents(components, from: end),
                                   repeats: false)
        }
        // iOS wants windows of at least 15 minutes, but a time balance can be
        // shorter (10 minutes left over from earlier). Start the window in the
        // past so it is long enough and still ends on time. If iOS refuses
        // that, pad the end instead.
        if end.timeIntervalSince(now) < minimumInterval {
            do {
                try center.startMonitoring(name, during: window(end.addingTimeInterval(-minimumInterval), end))
                return
            } catch {
                SharedStore.note("short window refused, padding: \(error)")
            }
        }
        try center.startMonitoring(name, during: window(now, max(end, now.addingTimeInterval(minimumInterval))))
    }

    /// Stops the named activities that are running; others are left alone, so
    /// calling this on every refresh doesn't trigger extension callbacks.
    static func cancel(_ names: DeviceActivityName...) {
        let center = DeviceActivityCenter()
        let running = names.filter { center.activities.contains($0) }
        for name in names { SharedStore.setScheduledEnd(nil, for: name) }
        // Today's cap is kept going on the day it was started; once cancelled it isn't wanted.
        if names.contains(.allowanceToday) { SharedStore.forgetStarted([.allowanceToday]) }
        guard !running.isEmpty else { return }
        center.stopMonitoring(running)
    }

    /// Counts minutes on the allowance apps, every day from midnight. Restarting
    /// resets today's count, so callers only start it when it isn't running.
    static func startAllowance(minutes: Int, selection: FamilyActivitySelection) throws {
        let center = DeviceActivityCenter()
        let starting = minutes > 0 && !AppChangePlan.isEmpty(selection)
        if starting { SharedStore.noteStarted([.allowance]) }
        center.stopMonitoring([.allowance])
        guard starting else { return }

        func event(after m: Int) -> DeviceActivityEvent {
            DeviceActivityEvent(applications: selection.applicationTokens,
                                categories: selection.categoryTokens,
                                webDomains: selection.webDomainTokens,
                                threshold: DateComponents(minute: m))
        }
        var events: [DeviceActivityEvent.Name: DeviceActivityEvent] = [.allowanceDone: event(after: minutes)]
        for m in UsageMarks.marks(minutes: minutes) {
            events[.allowanceUsed(m)] = event(after: m)
        }
        let schedule = DeviceActivitySchedule(
            intervalStart: DateComponents(hour: 0, minute: 0),
            intervalEnd: DateComponents(hour: 23, minute: 59),
            repeats: true
        )
        try center.startMonitoring(.allowance, during: schedule, events: events)
        SharedStore.allowanceMarksVersion = UsageMarks.version
    }

    /// Changes the allowance's size or apps mid-day without forgetting what's
    /// already used today. Restarting the daily count would start from zero, so
    /// a separate today-only count caps today at what's left. Returns false
    /// if Screen Time refused to count an allowance there is.
    @discardableResult
    static func restartAllowance(minutes: Int, selection: FamilyActivitySelection) -> Bool {
        let usedToday = SharedStore.allowanceUsedToday
        SharedStore.allowanceMinutes = minutes
        SharedStore.allowanceSelection = selection
        guard minutes > 0, !AppChangePlan.isEmpty(selection) else {
            cancel(.allowance, .allowanceToday)
            return true
        }
        // A restart, not a stop: tell the extension before the stop's echo.
        SharedStore.noteStarted([.allowance])
        cancel(.allowance, .allowanceToday)

        do {
            try startAllowance(minutes: minutes, selection: selection)
        } catch {
            SharedStore.note("allowance counting failed: \(error)")
            return false
        }
        let remaining = minutes - usedToday
        if remaining <= 0 {
            SharedStore.allowanceExhaustedDay = SharedStore.today
            return true
        }
        if SharedStore.allowanceExhaustedDay == SharedStore.today {
            SharedStore.allowanceExhaustedDay = nil
        }
        guard usedToday > 0 else { return true }

        // Today's cap: what's left, counted from now until midnight.
        let calendar = Calendar.current
        let now = Date()
        guard let endOfDay = calendar.date(bySettingHour: 23, minute: 59, second: 0, of: now),
              endOfDay.timeIntervalSince(now) >= minimumInterval else { return true }
        func event(after m: Int) -> DeviceActivityEvent {
            DeviceActivityEvent(applications: selection.applicationTokens,
                                categories: selection.categoryTokens,
                                webDomains: selection.webDomainTokens,
                                threshold: DateComponents(minute: m))
        }
        var events: [DeviceActivityEvent.Name: DeviceActivityEvent] = [.allowanceDone: event(after: remaining)]
        for m in UsageMarks.marks(minutes: remaining) {
            events[.allowanceUsed(usedToday + m)] = event(after: m)
        }
        let components: Set<Calendar.Component> = [.year, .month, .day, .hour, .minute, .second]
        let schedule = DeviceActivitySchedule(
            intervalStart: calendar.dateComponents(components, from: now),
            intervalEnd: calendar.dateComponents(components, from: endOfDay),
            repeats: false
        )
        // Noted only when started: the extension keeps it going on the day it was.
        SharedStore.noteStarted([.allowanceToday])
        try? DeviceActivityCenter().startMonitoring(.allowanceToday, during: schedule, events: events)
        return true
    }

    /// Puts a week of allowances in force: remembers it, and if today's amount
    /// isn't what Screen Time is counting, counts today's instead (keeping what's
    /// used today). Returns false if Screen Time refused to count.
    @discardableResult
    static func applyAllowance(_ schedule: AllowanceSchedule, now: Date = SharedStore.trustedNow) -> Bool {
        SharedStore.allowanceDays = schedule.storedDays
        let today = schedule.minutes(on: now)
        guard today != SharedStore.allowanceMinutes else { return true }
        return restartAllowance(minutes: today, selection: allowanceApps())
    }

    /// The apps the allowance is spent on. On a block of picked apps that's
    /// every blocked app: there is nothing to choose. An everything-except
    /// block can't give Screen Time "everything" to count, so there it's the
    /// apps picked for it.
    static func allowanceApps() -> FamilyActivitySelection {
        if SharedStore.blockMode == .selected, let blocked = SharedStore.selection { return blocked }
        return SharedStore.allowanceSelection ?? FamilyActivitySelection(includeEntireCategory: true)
    }

    /// On a block of picked apps, keeps what Screen Time counts in step with
    /// the blocked apps, so an app blocked later shares the allowance from the
    /// start. Keeps the minutes used today. Returns whether anything changed.
    @discardableResult
    static func alignAllowanceApps() -> Bool {
        guard SharedStore.blockActive, SharedStore.blockMode == .selected,
              let blocked = SharedStore.selection else { return false }
        if let counted = SharedStore.allowanceSelection, sameApps(counted, blocked) { return false }
        if !restartAllowance(minutes: SharedStore.allowanceMinutes, selection: blocked) {
            // Uncounted, the apps would stay open all day: block them for today.
            SharedStore.allowanceExhaustedDay = SharedStore.today
        }
        return true
    }

    /// A new day can have a different allowance. Called whenever the app or
    /// the extension wakes; does nothing unless today's amount has changed.
    /// Returns whether it changed anything.
    @discardableResult
    static func rollAllowanceDay(now: Date = SharedStore.trustedNow) -> Bool {
        guard SharedStore.blockActive, let days = SharedStore.allowanceDays else { return false }
        let schedule = AllowanceSchedule(minutes: 0, days: days)
        guard schedule.minutes(on: now) != SharedStore.allowanceMinutes else { return false }
        SharedStore.note("allowance: today is \(schedule.minutes(on: now)) min")
        if !applyAllowance(schedule, now: now) {
            // Uncounted allowance apps would stay open all day: block them for today.
            SharedStore.allowanceExhaustedDay = SharedStore.today
        }
        return true
    }

    /// Starts allowance counting if the block has one and it isn't running yet.
    static func ensureAllowance() {
        alignAllowanceApps()
        rollAllowanceDay()
        guard SharedStore.allowanceMinutes > 0, let selection = SharedStore.allowanceSelection,
              !AppChangePlan.isEmpty(selection) else {
            cancel(.allowance, .allowanceToday)
            return
        }
        guard DeviceActivityCenter().activities.contains(.allowance) else {
            try? startAllowance(minutes: SharedStore.allowanceMinutes, selection: selection)
            return
        }
        // Started by an older version with fewer marks: again, keeping what's used today.
        guard SharedStore.allowanceMarksVersion != UsageMarks.version else { return }
        SharedStore.note("allowance: new progress marks")
        if !restartAllowance(minutes: SharedStore.allowanceMinutes, selection: selection) {
            // Uncounted allowance apps would stay open all day: block them for today.
            SharedStore.allowanceExhaustedDay = SharedStore.today
        }
    }

    // MARK: Given time on blocks of picked apps

    /// What Screen Time counts against given time: the blocked apps, less the
    /// allowance apps while today's allowance lasts (those are open anyway).
    /// The allowance covers every blocked app, so it is spent first and given
    /// time waits, uncounted, until today's allowance is used up.
    static func creditSelection() -> FamilyActivitySelection? {
        guard SharedStore.blockMode == .selected, var selection = SharedStore.selection else { return nil }
        if SharedStore.allowanceAvailableToday, let allowance = SharedStore.allowanceSelection {
            selection.applicationTokens.subtract(allowance.applicationTokens)
            selection.categoryTokens.subtract(allowance.categoryTokens)
            selection.webDomainTokens.subtract(allowance.webDomainTokens)
        }
        return AppChangePlan.isEmpty(selection) ? nil : selection
    }

    /// Keeps Screen Time counting while given time is left, and stops when
    /// none is. Restarting loses the minutes since the last mark, so it only
    /// restarts when the time given or the counted apps change. Returns
    /// whether it's counting.
    @discardableResult
    static func ensureCreditCounting() -> Bool {
        guard SharedStore.creditLeftSeconds > 0, let selection = creditSelection() else {
            stopCreditCounting()
            return false
        }
        if DeviceActivityCenter().activities.contains(.credit),
           let end = SharedStore.scheduledEnd(for: .credit), end > Date(),
           SharedStore.creditCountingTotal == SharedStore.creditTotalSeconds,
           let counted = SharedStore.creditCountedSelection, sameApps(counted, selection) {
            ensureCreditCheck()
            return true
        }
        do {
            try startCreditCounting(selection: selection)
            return true
        } catch {
            SharedStore.note("credit counting failed: \(error)")
            stopCreditCounting()
            return false
        }
    }

    /// Counts minutes in `selection` from now to the end of the day, with a
    /// mark every few minutes and one when the given time is used up.
    static func startCreditCounting(selection: FamilyActivitySelection) throws {
        let center = DeviceActivityCenter()
        let base = SharedStore.creditUsedSeconds
        let total = SharedStore.creditTotalSeconds
        guard total > base else { return }

        let now = Date()
        let calendar = Calendar.current
        let endOfDay = calendar.date(bySettingHour: 23, minute: 59, second: 59, of: now) ?? now.addingTimeInterval(86_400)
        let end = max(endOfDay, now.addingTimeInterval(minimumInterval))

        // A restart is reported as an end: tell the extension first.
        SharedStore.noteStarted([.credit])
        SharedStore.setScheduledEnd(end, for: .credit)
        SharedStore.creditCountingTotal = total
        SharedStore.creditCountedSelection = selection
        // The check follows what's left now, not what was left before.
        SharedStore.setScheduledEnd(nil, for: .creditCheck)
        if center.activities.contains(.credit) { center.stopMonitoring([.credit]) }

        let minutes = max(1, Int((Double(total - base) / 60).rounded()))
        SharedStore.creditMarkMinutes = UsageMarks.step(minutes: minutes)
        func event(after m: Int) -> DeviceActivityEvent {
            DeviceActivityEvent(applications: selection.applicationTokens,
                                categories: selection.categoryTokens,
                                webDomains: selection.webDomainTokens,
                                threshold: DateComponents(minute: m))
        }
        var events: [DeviceActivityEvent.Name: DeviceActivityEvent] = [.creditUsed(total): event(after: minutes)]
        for m in UsageMarks.marks(minutes: minutes) {
            events[.creditUsed(base + m * 60)] = event(after: m)
        }
        let components: Set<Calendar.Component> = [.year, .month, .day, .hour, .minute, .second]
        let schedule = DeviceActivitySchedule(
            intervalStart: calendar.dateComponents(components, from: now),
            intervalEnd: calendar.dateComponents(components, from: end),
            repeats: false
        )
        try center.startMonitoring(.credit, during: schedule, events: events)
        ensureCreditCheck()
    }

    /// `keepingCheck` leaves the check by the clock to come once more: it
    /// shuts the apps again, should that not have worked.
    static func stopCreditCounting(keepingCheck: Bool = false) {
        SharedStore.creditCountingTotal = nil
        SharedStore.creditCountedSelection = nil
        if keepingCheck { cancel(.credit) } else { cancel(.credit, .creditCheck) }
    }

    /// While given time is being counted, one check by the clock is always
    /// ahead. Does nothing if there is one.
    static func ensureCreditCheck(now: Date = Date()) {
        guard SharedStore.isOpenForGivenTime else { return }
        if let end = SharedStore.scheduledEnd(for: .creditCheck), end > now,
           DeviceActivityCenter().activities.contains(.creditCheck) { return }
        do {
            try schedule(.creditCheck, until: GivenTime.checkTime(left: SharedStore.creditLeftSeconds, now: now))
        } catch {
            // The marks still end it; only the second look is missing.
            SharedStore.setScheduledEnd(nil, for: .creditCheck)
            SharedStore.note("given time check failed: \(error)")
        }
    }

    private static func sameApps(_ a: FamilyActivitySelection, _ b: FamilyActivitySelection) -> Bool {
        a.applicationTokens == b.applicationTokens && a.categoryTokens == b.categoryTokens
            && a.webDomainTokens == b.webDomainTokens
    }

    // MARK: Focus times

    /// While locked, wakes the monitor extension at every minute a focus time
    /// starts or ends (one daily interval each, `FocusTrigger`), and stops the
    /// wake-ups no longer wanted. Starts only what isn't running, so calling it
    /// on every refresh costs nothing.
    static func ensureFocus() {
        let center = DeviceActivityCenter()
        let boundaries = SharedStore.blockActive ? SharedStore.focusSchedule.boundaries : []
        let wanted = Set(boundaries.map { DeviceActivityName(FocusTrigger.name($0)) })
        let running = Set(center.activities.filter { FocusTrigger.minute($0.rawValue) != nil })
        let unwanted = Array(running.subtracting(wanted))
        if !unwanted.isEmpty {
            SharedStore.forgetStarted(unwanted)
            center.stopMonitoring(unwanted)
        }
        for minute in boundaries.sorted() {
            let name = DeviceActivityName(FocusTrigger.name(minute))
            guard !running.contains(name) else { continue }
            let t = FocusTrigger.interval(for: minute)
            let schedule = DeviceActivitySchedule(
                intervalStart: DateComponents(hour: t.start / 60, minute: t.start % 60),
                intervalEnd: DateComponents(hour: t.end / 60, minute: t.end % 60),
                repeats: true
            )
            SharedStore.noteStarted([name])
            do {
                try center.startMonitoring(name, during: schedule)
            } catch {
                SharedStore.note("focus wake-up \(name.rawValue) failed: \(error)")
            }
        }
    }

    /// Starts the named focus wake-ups afresh: Screen Time stopped them, and
    /// may still list them.
    static func restartFocus(_ names: [DeviceActivityName]) {
        let center = DeviceActivityCenter()
        let listed = names.filter { center.activities.contains($0) }
        if !listed.isEmpty {
            // A restart, not a stop: tell the extension before the echo.
            SharedStore.noteStarted(listed)
            center.stopMonitoring(listed)
        }
        ensureFocus()
    }

    /// A repeating daily interval. intervalDidStart/End give the extension two
    /// chances a day to post a heartbeat without the app being opened. Returns
    /// whether it's running.
    @discardableResult
    static func ensureDailyHeartbeat() -> Bool {
        let center = DeviceActivityCenter()
        guard !center.activities.contains(.heartbeat) else { return true }
        let schedule = DeviceActivitySchedule(
            intervalStart: DateComponents(hour: 0, minute: 0),
            intervalEnd: DateComponents(hour: 23, minute: 59),
            repeats: true
        )
        SharedStore.noteStarted([.heartbeat])
        do {
            try center.startMonitoring(.heartbeat, during: schedule)
            return true
        } catch {
            SharedStore.note("heartbeat failed: \(error)")
            return false
        }
    }
}
