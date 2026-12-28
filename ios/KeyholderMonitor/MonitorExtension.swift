import DeviceActivity
import ManagedSettings
import FamilyControls
import Foundation

/// Runs without the app. Restores shields when an approved unlock expires,
/// lifts everything when Break Glass completes, and posts heartbeats.
///
/// Each interval starting or ending is also the moment to check Keyholder's
/// activities are all still there: another Screen Time app, Screen Time access
/// changing, or iOS can stop them, and they are started again from here
/// (`ScreenTimeRepair`).
final class MonitorExtension: DeviceActivityMonitor {
    /// Callbacks can overlap; deciding what to start again and noting it is done under this.
    private static let lock = NSLock()

    override func intervalDidStart(for activity: DeviceActivityName) {
        super.intervalDidStart(for: activity)
        // The habit test has nothing to do with the lock: written down, and nothing else.
        if HabitWatch.owns(activity) { return HabitWatch.began(activity) }
        SharedStore.note("intervalDidStart \(activity.rawValue)")
        // The widgets come last of all, after what keeps the lock.
        defer { WidgetRefresh.checkFromMonitor() }
        defer { keepArmed(after: .started(activity.rawValue)) }
        rollAllowanceDay()
        if activity == .heartbeat {
            postHeartbeat()
        }
        if let minute = FocusTrigger.minute(activity.rawValue) {
            focusBoundary(minute, callbackAtStart: true)
        }
        // Changing the date in Settings starts Screen Time's day again. The
        // allowance stays shut meanwhile; ask the server what time it really
        // is (any answer re-anchors the clock), in case the anchor was stale.
        if SharedStore.blockActive && SharedStore.clockLooksMoved {
            SharedStore.note("clock looks moved")
            DeviceAPI.post(.status) { [weak self] _ in self?.reapplyShieldsIfLocked() }
        }
        if activity == .allowance {
            // At midnight the allowance apps open again. Used minutes and the
            // used-up flag are stored with their day, so yesterday's no longer
            // count. (iOS may also call this when counting restarts mid-day;
            // nothing is reset here, so today's count survives.)
            recountGivenTime()
            reapplyShieldsIfLocked()
        }
    }

    override func eventDidReachThreshold(_ event: DeviceActivityEvent.Name, activity: DeviceActivityName) {
        super.eventDidReachThreshold(event, activity: activity)
        if HabitWatch.owns(activity) { return HabitWatch.reached(event.rawValue) }
        defer { WidgetRefresh.checkFromMonitor() }
        if activity == .credit, let used = event.creditUsedSeconds {
            creditMark(used)
            return
        }
        guard activity == .allowance || activity == .allowanceToday else { return }
        if event == .allowanceDone {
            SharedStore.allowanceExhaustedDay = SharedStore.today
            // Given time comes after the allowance: from here its apps count
            // against whatever the keyholder gave, and stay open while that lasts.
            recountGivenTime()
            reapplyShieldsIfLocked()
            // The records come after the lock, never before it.
            SharedStore.note("allowance used up")
            SharedStore.setAllowanceUsed(SharedStore.allowanceMinutes)
            AllowanceLog.ranOut()
        } else if let minutes = event.allowanceUsedMinutes {
            SharedStore.setAllowanceUsed(max(SharedStore.allowanceUsedToday, minutes))
        }
    }

    /// Today may have a different allowance from yesterday (more at weekends,
    /// say). The daily intervals start at midnight, so this is where the new
    /// day's amount takes over; the shields and given time follow.
    private func rollAllowanceDay() {
        let changed = Self.lock.withLock { MonitorScheduler.rollAllowanceDay() }
        guard changed else { return }
        recountGivenTime()
        reapplyShieldsIfLocked()
    }

    /// The allowance is spent before given time, so what given time counts
    /// changes when the allowance runs out, comes back at midnight or changes
    /// size: nothing while the allowance lasts, the blocked apps after it.
    /// Starting is tried whenever time is left, not only while it's already
    /// being counted: during the allowance it waits uncounted.
    private func recountGivenTime() {
        guard SharedStore.blockActive, SharedStore.creditLeftSeconds > 0 else { return }
        MonitorScheduler.ensureCreditCounting()
    }

    /// Shields follow the allowance, except during time the keyholder gave.
    private func reapplyShieldsIfLocked() {
        guard SharedStore.blockActive else { return }
        ShieldController.applyStoredShieldsUnlessOpen()
    }

    /// Screen Time counted more of the given time. When it's used up the
    /// shields come back. The server hears every 5 minutes and at the end.
    private func creditMark(_ used: Int) {
        guard SharedStore.blockActive else { return }
        SharedStore.noteCreditUsed(used)
        SharedStore.creditMarkAt = Date()
        if SharedStore.creditLeftSeconds <= 0 {
            endGivenTime()
            return
        }
        if let counting = SharedStore.creditCountingTotal, counting != SharedStore.creditTotalSeconds {
            // More was given since this count began, and only the notification
            // helper heard: count on to the new end.
            if !MonitorScheduler.ensureCreditCounting() { ShieldController.applyStoredShieldsUnlessOpen() }
        } else {
            MonitorScheduler.ensureCreditCheck()
        }
        if SharedStore.creditUsedSeconds - SharedStore.creditReportedSeconds >= 300 {
            reportCredit()
        }
    }

    /// All the given time is used. The apps shut before anything else, and the
    /// count is stopped last: on build 30 a phone recorded the last minute, got
    /// no further than stopping the count, and the apps stayed open until
    /// Keyholder was opened.
    private func endGivenTime() {
        ShieldController.applyStoredShieldsUnlessOpen()
        // Marks can come several at once; the rest is for the first of them.
        guard SharedStore.creditCountingTotal != nil else { return }
        SharedStore.note("given time used up")
        reportLastCredit()
        WidgetRefresh.checkFromMonitor()
        MonitorScheduler.stopCreditCounting(keepingCheck: true)
    }

    /// The clock's look at given time, when it could first all be used. iOS
    /// can hand the marks over late while someone stays in one app, and until
    /// this check that kept the apps open past their time.
    private func checkGivenTime() {
        guard SharedStore.blockActive else { return }
        if let until = SharedStore.unlockUntil, until > Date() { return }
        // Used up: shut already, or cut short on the way and shut now.
        if SharedStore.creditLeftSeconds <= 0 { return endGivenTime() }
        switch GivenTime.atCheck(left: SharedStore.creditLeftSeconds, lastMark: SharedStore.creditMarkAt,
                                 markMinutes: SharedStore.creditMarkMinutes, now: Date()) {
        case .checkAgain:
            MonitorScheduler.ensureCreditCheck()
        case .shut:
            // Counting goes on, so marks still on their way are taken off what's left.
            ShieldController.applyStoredShields()
            SharedStore.note("given time check: shut, \(SharedStore.creditLeftSeconds) s left")
        }
    }

    private func reportCredit() {
        let used = SharedStore.creditUsedSeconds
        guard let blockID = SharedStore.blockID, used > SharedStore.creditReportedSeconds else { return }
        DeviceAPI.post(.creditUsed, payload: ["block_id": blockID, "used_seconds": used]) { ok in
            if ok { SharedStore.creditReportedSeconds = max(SharedStore.creditReportedSeconds, used) }
        }
    }

    /// The last of it: waits for the answer, since no mark comes after this
    /// one to keep the extension running while it's sent.
    private func reportLastCredit() {
        let used = SharedStore.creditUsedSeconds
        guard let blockID = SharedStore.blockID, used > SharedStore.creditReportedSeconds else { return }
        let status = DeviceAPI.postAndWait(.creditUsed, payload: ["block_id": blockID, "used_seconds": used], timeout: 4)
        if let status, (200..<300).contains(status) {
            SharedStore.creditReportedSeconds = max(SharedStore.creditReportedSeconds, used)
        }
    }

    override func intervalDidEnd(for activity: DeviceActivityName) {
        super.intervalDidEnd(for: activity)
        if HabitWatch.owns(activity) { return HabitWatch.ended(activity) }
        SharedStore.note("intervalDidEnd \(activity.rawValue)")
        defer { WidgetRefresh.checkFromMonitor() }
        // After the end is handled, so a block that just finished wants nothing.
        defer { keepArmed(after: .ended(activity.rawValue)) }
        rollAllowanceDay()

        switch activity {
        case .unlockWindow:
            // A window being replaced, restarted or stopped is reported as
            // ended too. Only act when the given time is really over; a stop
            // is started again by keepArmed.
            if let until = SharedStore.unlockUntil, until.timeIntervalSinceNow > ScreenTimeRepair.endTolerance {
                SharedStore.note("unlockWindow early end")
                return
            }
            SharedStore.unlockUntil = nil
            SharedStore.pendingShieldRequestAt = nil
            if SharedStore.blockActive {
                ShieldController.applyStoredShieldsUnlessOpen()
            }
            postHeartbeat()

        case .credit:
            // Restarts and stops are reported as ends too. A stop clears the
            // end first; a restart moves it later.
            guard let end = SharedStore.scheduledEnd(for: .credit) else { return }
            if end.timeIntervalSinceNow > ScreenTimeRepair.endTolerance {
                SharedStore.note("credit early end")
                return
            }
            // The day's count is over. Count tomorrow's from zero if time is left.
            SharedStore.setScheduledEnd(nil, for: .credit)
            reportCredit()
            guard SharedStore.blockActive else { return }
            if !MonitorScheduler.ensureCreditCounting() {
                // Not counting means not open: better blocked than uncounted.
                ShieldController.applyStoredShieldsUnlessOpen()
            }

        case .creditCheck:
            // Cancelled, or moved later: not this one's end.
            guard let end = SharedStore.scheduledEnd(for: .creditCheck),
                  end.timeIntervalSinceNow <= ScreenTimeRepair.endTolerance else { return }
            SharedStore.setScheduledEnd(nil, for: .creditCheck)
            checkGivenTime()

        case .breakGlass:
            // Same for Break Glass: never lift the block before the wait is over.
            guard let endsAt = SharedStore.breakGlassEndsAt, endsAt.timeIntervalSinceNow <= ScreenTimeRepair.endTolerance else {
                SharedStore.note("breakGlass early end")
                return
            }
            finishBreakGlass(endsAt: endsAt)

        case .heartbeat:
            postHeartbeat()

        default:
            if let minute = FocusTrigger.minute(activity.rawValue) {
                focusBoundary(minute, callbackAtStart: false)
            }
        }
    }

    /// A focus time starts or ends about now: everything shuts, or what was
    /// open before (allowance, time the keyholder gave) opens again. Screen
    /// Time can call a little early, so when the boundary is a few minutes
    /// away the shields are judged as of the boundary.
    private func focusBoundary(_ minute: Int, callbackAtStart: Bool) {
        guard SharedStore.blockActive else { return }
        var at = SharedStore.trustedNow
        if callbackAtStart == FocusTrigger.interval(for: minute).wakesAtStart {
            let candidates = [at, at.addingTimeInterval(86_400)].compactMap { FocusSchedule.wallClock(minute, on: $0) }
            if let boundary = candidates.first(where: { $0 > at && $0.timeIntervalSince(at) < 300 }) {
                at = boundary.addingTimeInterval(1)
            }
        }
        SharedStore.note("focus boundary \(minute): \(SharedStore.inFocus(at: at) ? "in focus" : "out of focus")")
        recountGivenTime()
        ShieldController.applyCurrentState(focusAt: at)
    }

    /// The emergency unlock wait is over by the phone's clock. That clock can
    /// be set forward in Settings, so the block is only lifted when a clock
    /// that can't be moved agrees, or when the server does. Otherwise it stays
    /// on and this is tried again in a quarter of an hour.
    private func finishBreakGlass(endsAt: Date) {
        if TrustedClock.hasPassed(endsAt, anchor: SharedStore.timeAnchor, tolerance: ScreenTimeRepair.endTolerance) {
            ShieldController.clearEverything()
            SharedStore.clearBlockState()
            MonitorScheduler.ensureFocus()
            DeviceAPI.post(.breakGlassDone)
            return
        }
        let status = DeviceAPI.postAndWait(.breakGlassDone)
        if let status, (200..<300).contains(status) {
            SharedStore.note("breakGlass confirmed by server")
            ShieldController.clearEverything()
            SharedStore.clearBlockState()
            MonitorScheduler.ensureFocus()
            return
        }
        SharedStore.note("breakGlass not confirmed (\(status.map(String.init) ?? "offline")), trying again")
        try? MonitorScheduler.schedule(.breakGlass, until: Date().addingTimeInterval(MonitorScheduler.minimumInterval))
    }

    // MARK: Starting again what was stopped

    /// Starts again whatever the block still wants and Screen Time stopped,
    /// unless Keyholder started something in the last 2 minutes.
    private func keepArmed(after callback: ScreenTimeRepair.Callback) {
        let names: Set<String> = Self.lock.withLock {
            let now = Date()
            let names = ScreenTimeRepair.toRearm(
                after: callback,
                running: Set(DeviceActivityCenter().activities.map(\.rawValue)),
                wanted: ScreenTimeRepair.wanted(SharedStore.repairState(), now: now),
                startedAt: SharedStore.startedAt,
                now: now
            )
            // Claimed here, so an overlapping callback doesn't start them too.
            if !names.isEmpty { SharedStore.noteStarted(names.map { DeviceActivityName($0) }, at: now) }
            return names
        }
        guard !names.isEmpty else { return }
        SharedStore.note("stopped, starting again: \(names.sorted().joined(separator: ", "))")
        // The heartbeat first: if the rest fail, it's still there to hear of the next stop.
        if names.contains(DeviceActivityName.heartbeat.rawValue) { rearmHeartbeat() }
        if names.contains(DeviceActivityName.allowance.rawValue) || names.contains(DeviceActivityName.allowanceToday.rawValue) {
            rearmAllowance()
        }
        if names.contains(DeviceActivityName.unlockWindow.rawValue) { rearmUnlock() }
        if names.contains(DeviceActivityName.breakGlass.rawValue) { rearmBreakGlass() }
        if names.contains(DeviceActivityName.credit.rawValue) {
            // Starts its check by the clock again too.
            rearmCredit()
        } else if names.contains(DeviceActivityName.creditCheck.rawValue) {
            rearmCreditCheck()
        }
        let focus = names.filter { FocusTrigger.minute($0) != nil }
        if !focus.isEmpty { MonitorScheduler.restartFocus(focus.map { DeviceActivityName($0) }) }
    }

    private func rearmHeartbeat() {
        // Still listed after ending early: stopped so it starts afresh.
        MonitorScheduler.cancel(.heartbeat)
        MonitorScheduler.ensureDailyHeartbeat()
    }

    /// Both counts start again, keeping what's used today.
    private func rearmAllowance() {
        guard let selection = SharedStore.allowanceSelection else { return }
        if !MonitorScheduler.restartAllowance(minutes: SharedStore.allowanceMinutes, selection: selection) {
            // Uncounted allowance apps would stay open all day: block them for today.
            SharedStore.allowanceExhaustedDay = SharedStore.today
            shieldAfterFailedRearm("allowance")
        }
    }

    private func rearmUnlock() {
        guard let until = SharedStore.unlockUntil else { return }
        do {
            // Forgotten so the same end doesn't read as already running.
            SharedStore.setScheduledEnd(nil, for: .unlockWindow)
            try MonitorScheduler.schedule(.unlockWindow, until: until)
        } catch {
            // Without the window nothing shields the apps when the time is up.
            // The app opens them again on its next refresh if it can schedule it.
            SharedStore.note("unlockWindow restart failed: \(error)")
            if SharedStore.blockActive { ShieldController.applyStoredShields() }
        }
    }

    private func rearmBreakGlass() {
        guard let endsAt = SharedStore.breakGlassEndsAt else { return }
        do {
            SharedStore.setScheduledEnd(nil, for: .breakGlass)
            try MonitorScheduler.schedule(.breakGlass, until: endsAt)
        } catch {
            shieldAfterFailedRearm("breakGlass")
        }
    }

    private func rearmCredit() {
        // Forgotten so ensureCreditCounting starts it afresh rather than trusting it runs.
        SharedStore.setScheduledEnd(nil, for: .credit)
        if !MonitorScheduler.ensureCreditCounting() {
            // It stopped counting, so the apps aren't open any more.
            shieldAfterFailedRearm("credit")
        }
    }

    /// With the same end, so being dropped never puts the check off.
    private func rearmCreditCheck() {
        guard let end = SharedStore.scheduledEnd(for: .creditCheck) else { return }
        do {
            SharedStore.setScheduledEnd(nil, for: .creditCheck)
            try MonitorScheduler.schedule(.creditCheck, until: end)
        } catch {
            // The next mark tries again (`ensureCreditCheck`).
            SharedStore.setScheduledEnd(nil, for: .creditCheck)
            SharedStore.note("creditCheck restart failed: \(error)")
        }
    }

    private func shieldAfterFailedRearm(_ name: String) {
        SharedStore.note("\(name) restart failed")
        reapplyShieldsIfLocked()
    }

    /// A liveness ping. It deliberately says nothing about Screen Time access:
    /// in the background the extension can read "not authorized" while access
    /// is fine, which once ended a block at midnight. Only the app, after
    /// repeated checks, reports a revocation.
    ///
    /// It also asks whether the lock is still on, so one that ended on the
    /// server ends here within a day even if no push got through.
    private func postHeartbeat() {
        DeviceAPI.post(.heartbeat, payload: [
            "shielded": ShieldController.isShielding,
        ])
        guard SharedStore.blockActive else { return }
        _ = ShieldUnlock.letGoIfEnded(DeviceAPI.answer(to: .status))
    }
}
