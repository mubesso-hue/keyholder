import Foundation
import FamilyControls
import ManagedSettings
import DeviceActivity

/// Owns Screen Time authorization, the chosen apps, and the job of making the
/// phone match the server's idea of the block.
@MainActor
final class ScreenTimeController: ObservableObject {
    @Published private(set) var status: AuthorizationStatus = AuthorizationCenter.shared.authorizationStatus
    @Published var selection: FamilyActivitySelection = SharedStore.selection ?? FamilyActivitySelection()
    /// Apps that stay open in everything-except mode. Picking a category such as
    /// Finance keeps every app in it open, hence includeEntireCategory.
    @Published var allowedSelection: FamilyActivitySelection =
        SharedStore.allowedSelection ?? FamilyActivitySelection(includeEntireCategory: true)
    /// The last lock's mode. Before a first lock, picked apps (recommended in Lock).
    @Published var mode: BlockMode = SharedStore.savedBlockMode ?? .selected
    /// Daily allowance chosen at Lock, in minutes a day. 0 = none. On picked
    /// apps it covers all of them; `allowanceSelection` is only for
    /// everything-except, where the apps it covers are chosen.
    @Published var allowanceMinutes: Int = UserDefaults.standard.integer(forKey: "lastAllowanceMinutes")
    @Published var allowanceSelection: FamilyActivitySelection =
        SharedStore.allowanceSelection ?? FamilyActivitySelection(includeEntireCategory: true)
    /// Websites to block. Before locking, kept for the next lock as they
    /// change; while locked, changed only through `setWebsites`.
    @Published var websites: [BlockedWebsite] = SharedStore.blockedWebsites {
        didSet {
            // A running lock's list (this account's or another's) is not edited here.
            guard !SharedStore.blockActive, websites != SharedStore.blockedWebsites else { return }
            SharedStore.blockedWebsites = websites
        }
    }

    var isAuthorized: Bool {
        #if DEBUG
        // The simulator has no Screen Time: some pages could never be looked at.
        if PageCheck.screenTimeAllowed { return true }
        #endif
        return status == .approved
    }

    var selectionCounts: (apps: Int, categories: Int) {
        (selection.applicationTokens.count, selection.categoryTokens.count)
    }

    func refreshStatus() {
        status = AuthorizationCenter.shared.authorizationStatus
    }

    func requestAuthorization() async {
        do {
            try await AuthorizationCenter.shared.requestAuthorization(for: .individual)
        } catch {
            // Denied or unavailable: `status` says which.
        }
        refreshStatus()
    }

    /// Number of apps kept open in everything-except mode.
    var allowedCount: Int { allowedSelection.applicationTokens.count }

    /// Replaces the websites while locked and blocks them as they now are.
    func setWebsites(_ newValue: [BlockedWebsite]) {
        SharedStore.blockedWebsites = newValue
        websites = newValue
        ShieldController.applyWebsites()
    }

    /// Replaces the selection for a mode while locked, without touching the mode.
    func setSelection(_ newValue: FamilyActivitySelection, for mode: BlockMode) {
        switch mode {
        case .selected:
            selection = newValue
            SharedStore.selection = newValue
            // The allowance covers every blocked app, so it follows the list.
            MonitorScheduler.alignAllowanceApps()
        case .allExcept:
            allowedSelection = newValue
            SharedStore.allowedSelection = newValue
        }
    }

    func persistSelection() {
        // Another account's block is running on this phone: its choices stay.
        guard !AppState.shared.lockedByAnotherAccount else { return }
        SharedStore.selection = selection
        SharedStore.allowedSelection = allowedSelection
        SharedStore.blockMode = mode
        SharedStore.blockedWebsites = websites
    }

    /// Make the device match the server. Safe to call often.
    ///
    /// `userID` is the signed-in account. A block that another account started
    /// on this phone is left exactly as it is: signing in as someone else is
    /// not a way out.
    func reconcile(block: Block?, holderName: String?, userID: String?, now: Date = Date()) {
        SharedStore.setTimeAnchor(serverNow: now)
        if SharedStore.isLockedByAnotherAccount(than: userID) { return }
        SharedStore.holderName = holderName

        guard let block, block.isActive else {
            ShieldController.clearEverything()
            // Cleared first: the extension starts again what a block still wants.
            SharedStore.clearBlockState()
            MonitorScheduler.cancel(.unlockWindow, .breakGlass, .allowance, .allowanceToday, .credit, .creditCheck)
            MonitorScheduler.ensureFocus()
            return
        }

        SharedStore.blockID = block.id.uuidString
        SharedStore.blockActive = true
        SharedStore.blockOwnerID = userID
        SharedStore.creditSeconds = block.credit
        SharedStore.givenClockUntil = nil
        syncCredit(block)
        // Settled first: which apps the allowance covers decides what the
        // shields leave open and what given time counts.
        MonitorScheduler.alignAllowanceApps()
        // Given time on picked apps: open while Screen Time counts it. If it
        // can't count, the apps stay blocked rather than open uncounted.
        let counting = MonitorScheduler.ensureCreditCounting()

        // During a focus time everything stays shut, open time or not; time
        // given meanwhile starts when it ends (the server sets unlockUntil so).
        let inFocus = SharedStore.inFocus()
        if let until = block.unlockUntil, until > now {
            SharedStore.unlockUntil = until
            SharedStore.pendingShieldRequestAt = nil
            try? MonitorScheduler.schedule(.unlockWindow, until: until)
            if inFocus {
                ShieldController.applyStoredShields()
            } else {
                ShieldController.liftShieldsKeepingRemovalDenied()
            }
        } else {
            SharedStore.unlockUntil = nil
            MonitorScheduler.cancel(.unlockWindow)
            if counting && !inFocus {
                ShieldController.liftShieldsKeepingRemovalDenied()
                SharedStore.pendingShieldRequestAt = nil
            } else {
                ShieldController.applyStoredShields()
            }
        }

        if let endsAt = block.breakGlassEndsAt {
            SharedStore.breakGlassEndsAt = endsAt
            try? MonitorScheduler.schedule(.breakGlass, until: endsAt)
        } else {
            SharedStore.breakGlassEndsAt = nil
            MonitorScheduler.cancel(.breakGlass)
        }

        MonitorScheduler.ensureDailyHeartbeat()
        MonitorScheduler.ensureAllowance()
        MonitorScheduler.ensureFocus()
    }

    /// New focus times from the server or from Settings: remembered, woken
    /// up for, and the shields brought in line at once.
    func applyFocus(_ schedule: FocusSchedule, userID: String?) {
        guard !SharedStore.isLockedByAnotherAccount(than: userID) else { return }
        guard schedule != SharedStore.focusSchedule else { return }
        SharedStore.focusSchedule = schedule
        MonitorScheduler.ensureFocus()
        if SharedStore.blockActive { ShieldController.applyCurrentState() }
    }

    /// Takes the server's figures for given time. Used time only grows, so
    /// minutes counted here and not yet reported are kept.
    private func syncCredit(_ block: Block) {
        if SharedStore.creditBlockID != block.id.uuidString {
            MonitorScheduler.stopCreditCounting()
            SharedStore.creditBlockID = block.id.uuidString
            SharedStore.creditUsedSeconds = 0
            SharedStore.creditReportedSeconds = 0
            SharedStore.creditBarBaseUsed = nil
        }
        let used = block.usedCredit
        SharedStore.takeCreditFigures {
            SharedStore.noteCreditUsed(used)
            SharedStore.creditReportedSeconds = max(SharedStore.creditReportedSeconds, used)
            SharedStore.creditTotalSeconds = block.isAllExcept ? 0 : used + block.credit
            // Given time ends at midnight; past it, what's left counts as none.
            SharedStore.creditExpiresAt = block.creditExpiresAt
        }
    }

    /// Used seconds counted on this phone that the server hasn't heard yet.
    func unreportedCreditUse(for block: Block) -> Int? {
        guard block.isActive, !block.isAllExcept, SharedStore.creditBlockID == block.id.uuidString else { return nil }
        let used = SharedStore.creditUsedSeconds
        return used > max(SharedStore.creditReportedSeconds, block.usedCredit) ? used : nil
    }
}
