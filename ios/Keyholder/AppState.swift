import Foundation
import SwiftUI
import FamilyControls
import Supabase

/// Single source of truth for the UI. Talks to SupabaseService, keeps the
/// device reconciled through ScreenTimeController.
@MainActor
final class AppState: ObservableObject {
    static let shared = AppState()

    enum Phase: Equatable { case loading, signedOut, signedIn }

    enum Sheet: Identifiable {
        case lock, request, breakGlass, invite, settings, editApps, allowance
        case accept(code: String?)
        case decide(HeldKey)

        var id: String {
            switch self {
            case .lock: return "lock"
            case .request: return "request"
            case .breakGlass: return "breakGlass"
            case .invite: return "invite"
            case .settings: return "settings"
            case .editApps: return "editApps"
            case .allowance: return "allowance"
            case .accept: return "accept"
            case .decide(let held): return "decide-\(held.id)"
            }
        }
    }

    @Published private(set) var phase: Phase = .loading
    @Published private(set) var snapshot: Snapshot?
    @Published private(set) var isRefreshing = false
    @Published var errorMessage: String?
    /// The last refresh couldn't reach the server. Shown as a quiet label, not an alert.
    @Published private(set) var isOffline = false
    @Published var sheet: Sheet?
    /// A key to open on the home screen, e.g. after tapping a request notification.
    @Published var openKey: UUID?
    @Published var busy = false
    /// A paywall to show, and where it was asked for. Each screen presents its own.
    @Published var paywall: PaywallSource?
    /// The kind of invite to open with, set by the pact card.
    var invitePreset: InviteMode?

    /// serverTime - localTime at last snapshot. Streak display uses server time.
    @Published private(set) var clockOffset: TimeInterval = 0

    /// Keyholder-only users skip the Screen Time prompt. Persisted so it stays skipped.
    @Published var skippedPermission: Bool = UserDefaults.standard.bool(forKey: "skippedPermission") {
        didSet { UserDefaults.standard.set(skippedPermission, forKey: "skippedPermission") }
    }

    let screenTime = ScreenTimeController()
    /// This person's own plan. Only the actions that start or tighten their own
    /// lock ask it anything; nothing a keyholder does goes near it.
    let entitlements = EntitlementManager()
    private let api = SupabaseService.shared
    private var channel: RealtimeChannelV2?
    private var unlockTimer: Task<Void, Never>?
    private var pendingAppleName: String?

    var serverNow: Date { Date().addingTimeInterval(clockOffset) }

    // MARK: Lifecycle

    func bootstrap() async {
        screenTime.refreshStatus()
        entitlements.refreshServer = { [weak self] in await self?.refresh() }
        for await (event, session) in api.client.auth.authStateChanges {
            switch event {
            case .initialSession, .signedIn, .tokenRefreshed:
                if session != nil {
                    if phase != .signedIn {
                        phase = .signedIn
                        await onSignedIn()
                    }
                } else {
                    phase = .signedOut
                }
            case .signedOut, .userDeleted:
                phase = .signedOut
                snapshot = nil
                channel = nil
                paywall = nil
                await entitlements.signedOut()
            default:
                break
            }
        }
    }

    private func onSignedIn() async {
        if let name = pendingAppleName {
            pendingAppleName = nil
            _ = try? await api.updateDisplayName(name)
        }
        if let id = api.currentUserID { await entitlements.signedIn(userID: id) }
        await refresh()
        await registerDevice(apnsToken: nil)
        channel = await api.subscribeToChanges { [weak self] in
            Task { @MainActor in self?.refreshSoon() }
        }
        await PushRegistrar.requestPermissionAndRegister()
    }

    func signIn(idToken: String, nonce: String, fullName: String?) async {
        pendingAppleName = fullName
        await run { try await self.api.signInWithApple(idToken: idToken, nonce: nonce) }
    }

    func signOut() async {
        guard snapshot?.block?.isActive != true else {
            errorMessage = "You cannot sign out while locked. Ask your keyholder to end the block first."
            return
        }
        await run { try await self.api.signOut() }
    }

    // MARK: Refresh and reconcile

    func refresh() async {
        guard phase == .signedIn else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        do {
            let snap = try await fetchSnapshot()
            markOnline()
            snapshot = snap
            entitlements.update(from: snap)
            clockOffset = snap.serverTime.timeIntervalSinceNow
            settlePendingAppChange(snap)
            settleAllowance(snap)
            screenTime.reconcile(block: snap.block, holderName: snap.keyholder?.profile.displayName, now: serverNow)
            scheduleLocalTimers(for: snap.block)
            await reportCreditUse(block: snap.block)
            await checkAuthorizationAndHeartbeat(block: snap.block)
        } catch let error where error.isCancellation {
            return
        } catch let error where error.isConnectionProblem {
            // The block lives on the phone and keeps working; just try again soon.
            markOffline()
        } catch {
            errorMessage = error.userMessage
        }
    }

    /// iOS closes the app's connections while it's in the background, so the
    /// first request after coming back often fails with "The network connection
    /// was lost" even though the network is fine. Reading is safe to repeat.
    private func fetchSnapshot() async throws -> Snapshot {
        var attempt = 0
        while true {
            do {
                return try await api.snapshot()
            } catch let error where error.isConnectionProblem && !error.isCancellation && attempt < 2 {
                attempt += 1
                try await Task.sleep(nanoseconds: UInt64(attempt) * 700_000_000)
            }
        }
    }

    private var offlineRetry: Task<Void, Never>?
    private var needsDeviceRegistration = false
    private var unsentAPNsToken: String?

    private func markOffline() {
        isOffline = true
        guard offlineRetry == nil else { return }
        offlineRetry = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 15_000_000_000)
            guard let self, !Task.isCancelled else { return }
            self.offlineRetry = nil
            await self.refresh()
        }
    }

    private func markOnline() {
        isOffline = false
        offlineRetry?.cancel()
        offlineRetry = nil
        if needsDeviceRegistration {
            needsDeviceRegistration = false
            let token = unsentAPNsToken
            Task { [weak self] in await self?.registerDevice(apnsToken: token) }
        }
    }

    /// While the app is alive, refresh exactly when an unlock window or Break Glass ends.
    private func scheduleLocalTimers(for block: Block?) {
        unlockTimer?.cancel()
        unlockTimer = nil
        guard let block, block.isActive else { return }
        let candidates = [block.unlockUntil, block.breakGlassEndsAt].compactMap { $0 }.filter { $0 > serverNow }
        guard let next = candidates.min() else { return }
        let delay = next.timeIntervalSince(serverNow) + 1
        unlockTimer = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(max(1, delay) * 1_000_000_000))
            guard !Task.isCancelled else { return }
            await self?.onLocalTimerFired()
        }
    }

    private func onLocalTimerFired() async {
        if let endsAt = snapshot?.block?.breakGlassEndsAt, endsAt <= serverNow {
            _ = try? await api.completeBreakGlass()
        }
        await refresh()
    }

    /// Detect a revoked Screen Time authorization and tell the server; otherwise heartbeat.
    ///
    /// iOS can briefly report "not authorized" when it isn't, for example right
    /// after access is granted during setup. A single reading once ended a fresh
    /// block, reset the streak and told the keyholder access was switched off.
    /// So: re-check several times over about five seconds, never act during the
    /// first minute of a block, and only then report a revocation.
    func checkAuthorizationAndHeartbeat(block: Block?) async {
        screenTime.refreshStatus()
        guard let block, block.isActive else { return }
        if screenTime.isAuthorized {
            // Every few minutes is plenty; each one used to set off another refresh.
            if let last = lastHeartbeatAt, Date().timeIntervalSince(last) < 5 * 60 { return }
            lastHeartbeatAt = Date()
            try? await api.heartbeat(authorized: true, shielded: ShieldController.isShielding)
            return
        }
        guard !revocationCheckInFlight else { return }
        revocationCheckInFlight = true
        defer { revocationCheckInFlight = false }

        for _ in 0..<4 {
            try? await Task.sleep(nanoseconds: 1_250_000_000)
            screenTime.refreshStatus()
            if screenTime.isAuthorized {
                try? await api.heartbeat(authorized: true, shielded: ShieldController.isShielding)
                return
            }
        }
        guard serverNow.timeIntervalSince(block.startedAt) > 60 else { return }
        try? await api.reportRevocation()
        await refreshSilently()
    }

    private var revocationCheckInFlight = false
    private var lastHeartbeatAt: Date?
    private var pendingRealtimeRefresh: Task<Void, Never>?

    /// Realtime changes arrive in bursts; refresh once they settle.
    private func refreshSoon() {
        pendingRealtimeRefresh?.cancel()
        pendingRealtimeRefresh = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 700_000_000)
            guard !Task.isCancelled else { return }
            await self?.refresh()
        }
    }

    /// Keeps this phone's allowance in step with the server. A newer change on
    /// the server (the keyholder's setting, or an approval) is applied, counting
    /// what's already used today. If this phone turned it down and the server
    /// missed it, the server is told again.
    private func settleAllowance(_ snap: Snapshot) {
        guard let block = snap.block, block.isActive else { return }
        let server = block.allowanceMinutes ?? 0
        let local = SharedStore.allowanceMinutes
        let serverAt = block.allowanceSetAt ?? .distantPast
        let localAt = SharedStore.allowanceSetAt ?? .distantPast
        guard server != local else {
            if serverAt > localAt { SharedStore.allowanceSetAt = serverAt }
            return
        }
        if serverAt > localAt {
            SharedStore.allowanceSetAt = serverAt
            let selection = SharedStore.allowanceSelection ?? FamilyActivitySelection(includeEntireCategory: true)
            MonitorScheduler.restartAllowance(minutes: server, selection: selection)
        } else if local < server {
            Task { [weak self] in _ = try? await self?.api.setBlockAllowance(minutes: local) }
        }
    }

    /// Applies an app change the keyholder approved, or drops one that was
    /// declined, withdrawn, expired or belongs to an earlier block. Runs before
    /// the shields are reconciled so an approval takes effect in the same pass.
    private func settlePendingAppChange(_ snap: Snapshot) {
        guard let pending = SharedStore.pendingAppChange else { return }
        guard let block = snap.block, block.isActive, block.id.uuidString == pending.blockID,
              pending.mode == SharedStore.blockMode else {
            SharedStore.pendingAppChange = nil
            return
        }
        guard let change = snap.myAppChange, change.id == pending.requestID else {
            // A snapshot fetched just before the request was made doesn't show it
            // yet. Only a newer request replaces this one.
            if let newer = snap.myAppChange, newer.createdAt > pending.createdAt {
                SharedStore.pendingAppChange = nil
            }
            return
        }
        switch change.status {
        case .pending:
            return
        case .approved:
            let current = SharedStore.selection(for: pending.mode)
            let updated = AppChangePlan.applying(pending.opened, to: current, mode: pending.mode)
            screenTime.setSelection(updated, for: pending.mode)
            SharedStore.pendingAppChange = nil
            let size = AppChangePlan.blockSize(updated, mode: pending.mode)
            Task { [weak self] in
                _ = try? await self?.api.updateBlockApps(appCount: size.appCount, categoryCount: size.categoryCount,
                                                         allowedCount: size.allowedCount)
            }
        case .denied, .cancelled, .expired:
            SharedStore.pendingAppChange = nil
        }
    }

    private func refreshSilently() async {
        if let snap = try? await fetchSnapshot() {
            snapshot = snap
            entitlements.update(from: snap)
            clockOffset = snap.serverTime.timeIntervalSinceNow
            settlePendingAppChange(snap)
            settleAllowance(snap)
            screenTime.reconcile(block: snap.block, holderName: snap.keyholder?.profile.displayName, now: serverNow)
        }
    }

    func onForeground() async {
        guard phase == .signedIn else { return }
        await refresh()
        await entitlements.onForeground()
    }

    // MARK: Plan

    /// Starting or tightening your own lock needs a plan. Without one this
    /// opens the paywall and answers false. Called before anything on the phone
    /// changes, so a refusal leaves no shields or settings behind. The server
    /// checks again inside the RPC.
    private func requirePlan(_ source: PaywallSource) -> Bool {
        if entitlements.canStartLock { return true }
        paywall = source
        return false
    }

    // MARK: Pact card

    func pactCardShown() async {
        try? await api.pactCardEvent("shown")
    }

    func pactCardDismissed() async {
        await run { try await self.api.pactCardEvent("dismissed") }
    }

    /// Into the ordinary path: invite this friend to hold my key, then Lock.
    func pactCardTapped() async {
        try? await api.pactCardEvent("tapped")
        invitePreset = .holdMine
        sheet = .invite
        await refresh()
    }

    // MARK: Device

    func registerDevice(apnsToken: String?) async {
        guard phase == .signedIn else { return }
        do {
            let device = try await api.registerDevice(apnsToken: apnsToken, deviceID: SharedStore.deviceID)
            SharedStore.deviceID = device.id.uuidString
            SharedStore.deviceSecret = device.deviceSecret
            if apnsToken != nil { unsentAPNsToken = nil }
        } catch let error where error.isConnectionProblem {
            // Try again after the next successful refresh, keeping the push token.
            if let apnsToken { unsentAPNsToken = apnsToken }
            needsDeviceRegistration = true
        } catch {
            errorMessage = error.userMessage
        }
    }

    // MARK: Actions

    func lock(coolingOffHours: Int) async {
        guard requirePlan(.lock) else { return }
        let mode = screenTime.mode
        let counts = screenTime.selectionCounts
        let allowedCount = screenTime.allowedCount
        if mode == .selected && counts.apps + counts.categories == 0 {
            errorMessage = "Pick at least one app or category."
            return
        }
        screenTime.persistSelection()

        // The allowance is stored before locking so the very first shields
        // already leave its apps open.
        let allowance = screenTime.allowanceMinutes
        let useAllowance = allowance > 0 && !AppChangePlan.isEmpty(screenTime.allowanceSelection)
        UserDefaults.standard.set(allowance, forKey: "lastAllowanceMinutes")
        SharedStore.allowanceSelection = screenTime.allowanceSelection
        SharedStore.allowanceMinutes = useAllowance ? allowance : 0
        SharedStore.allowanceExhaustedDay = nil
        SharedStore.setAllowanceUsed(0)
        SharedStore.allowanceSetAt = serverNow
        MonitorScheduler.cancel(.allowance, .allowanceToday)

        await run(plan: .lock) {
            _ = try await self.api.startBlock(coolingOffHours: coolingOffHours, mode: mode,
                                              appCount: counts.apps, categoryCount: counts.categories,
                                              allowedCount: allowedCount)
        }
        guard snapshot?.block?.isActive == true else {
            SharedStore.allowanceMinutes = 0
            return
        }
        if useAllowance {
            // Tells the keyholder; the phone already enforces it.
            _ = try? await api.setBlockAllowance(minutes: allowance)
            await refresh()
        }
    }

    /// Ends the daily allowance for this block: its apps block right away.
    /// Turning it back on is the keyholder's call, so it stays off until the block ends.
    func turnOffAllowance() async {
        guard requirePlan(.allowance) else { return }
        SharedStore.allowanceSetAt = serverNow
        MonitorScheduler.restartAllowance(minutes: 0, selection: SharedStore.allowanceSelection ?? FamilyActivitySelection())
        reapplyShieldsUnlessUnlocked()
        await run(plan: .allowance) { _ = try await self.api.setBlockAllowance(minutes: 0) }
    }

    /// Picks which apps the allowance covers. The minutes stay the same, and
    /// what's already used today still counts.
    func setAllowanceApps(_ selection: FamilyActivitySelection) {
        MonitorScheduler.restartAllowance(minutes: SharedStore.allowanceMinutes, selection: selection)
        screenTime.allowanceSelection = selection
        reapplyShieldsUnlessUnlocked()
        objectWillChange.send()
    }

    /// Asks the keyholder for a bigger daily allowance.
    func requestAllowance(minutes: Int) async {
        await run { _ = try await self.api.requestAllowance(minutes: minutes) }
    }

    func withdrawAllowanceRequest() async {
        await run { try await self.api.cancelAllowanceRequest() }
    }

    /// Keyholder answers a request for more allowance.
    func decideAllowance(requestID: UUID, approve: Bool) async {
        await run { _ = try await self.api.decideAllowance(requestID: requestID, approve: approve) }
    }

    /// Keyholder sets someone's daily allowance. 0 turns it off.
    func setAllowance(for held: HeldKey, minutes: Int) async {
        await run { _ = try await self.api.holderSetAllowance(lockedID: held.profile.id, minutes: minutes) }
    }

    private func reapplyShieldsUnlessUnlocked() {
        guard snapshot?.block?.isActive == true,
              snapshot?.block?.isTemporarilyUnlocked(at: serverNow) != true else { return }
        ShieldController.applyStoredShieldsUnlessOpen()
    }

    /// Tells the server about given time Screen Time counted while the
    /// extension couldn't report it. Quiet: it's retried on the next refresh.
    private func reportCreditUse(block: Block?) async {
        guard let block, let used = screenTime.unreportedCreditUse(for: block) else { return }
        if (try? await api.reportCreditUsed(blockID: block.id, usedSeconds: used)) != nil {
            SharedStore.creditReportedSeconds = max(SharedStore.creditReportedSeconds, used)
        }
    }

    func keyHistory(for held: HeldKey) async -> KeyHistory? {
        try? await api.keyHistory(lockedID: held.profile.id)
    }

    /// Your private name for someone you're tied to. Empty goes back to their own name.
    func rename(_ profile: Profile, to name: String) async {
        await run { try await self.api.setNickname(target: profile.id, name: name) }
    }

    func requestUnlock(_ duration: UnlockDuration) async {
        await run { _ = try await self.api.requestUnlock(minutes: duration.minutes(now: self.serverNow)) }
    }

    /// Keyholder answers a request. Giving time adds it to their balance;
    /// saying no and ending the block work as before.
    func decide(_ request: UnlockRequest, decision: RequestDecision, duration: UnlockDuration? = nil) async {
        let minutes = duration?.minutes(now: serverNow)
        if decision == .approvedTimed, let minutes {
            await run { _ = try await self.api.giveCredit(lockedID: request.requesterId, minutes: minutes) }
            return
        }
        await run { _ = try await self.api.decideUnlock(requestID: request.id, decision: decision, minutes: minutes) }
    }

    /// From a notification's quick action.
    func decide(requestID: UUID, decision: RequestDecision, minutes: Int?) async {
        if decision == .approvedTimed, let minutes {
            if snapshot?.held.contains(where: { $0.pendingRequest?.id == requestID }) != true { await refresh() }
            if let requester = snapshot?.held.first(where: { $0.pendingRequest?.id == requestID })?.profile.id {
                await run { _ = try await self.api.giveCredit(lockedID: requester, minutes: minutes) }
                return
            }
        }
        await run { _ = try await self.api.decideUnlock(requestID: requestID, decision: decision, minutes: minutes) }
    }

    /// Keyholder acts without a request: gives time, or ends the block.
    func holderUnlock(_ held: HeldKey, decision: RequestDecision, duration: UnlockDuration? = nil) async {
        let minutes = duration?.minutes(now: serverNow)
        if decision == .approvedTimed, let minutes {
            await run { _ = try await self.api.giveCredit(lockedID: held.profile.id, minutes: minutes) }
            return
        }
        await run { _ = try await self.api.holderUnlock(lockedID: held.profile.id, decision: decision, minutes: minutes) }
    }

    /// The locked person starts using the time they were given.
    func useCredit() async {
        await run { _ = try await self.api.useCredit() }
    }

    /// The locked person locks again early; the rest stays theirs.
    func stopCredit() async {
        await run { _ = try await self.api.stopCredit() }
    }

    // MARK: Changing apps while locked

    /// The editor's starting point: the apps in force, with any change still
    /// waiting for the keyholder shown as if approved.
    func appEditorStart() -> (mode: BlockMode, current: FamilyActivitySelection, start: FamilyActivitySelection) {
        let mode = SharedStore.blockMode
        let current = SharedStore.selection(for: mode)
        guard let pending = pendingAppChange, pending.mode == mode else { return (mode, current, current) }
        return (mode, current, AppChangePlan.applying(pending.opened, to: current, mode: mode))
    }

    /// The local half of a pending app change, if the server still shows it pending.
    var pendingAppChange: PendingAppChange? {
        guard let local = SharedStore.pendingAppChange,
              let remote = snapshot?.myAppChange, remote.id == local.requestID, remote.status == .pending
        else { return nil }
        return local
    }

    /// Saves an edit made while locked. Stricter parts apply right away; anything
    /// that opens apps up goes to the keyholder, replacing an earlier request.
    @discardableResult
    func saveAppChange(_ draft: FamilyActivitySelection) async -> Bool {
        guard let block = snapshot?.block, block.isActive else { return false }
        let mode = SharedStore.blockMode
        let plan = AppChangePlan(mode: mode, current: SharedStore.selection(for: mode), draft: draft)
        let pending = pendingAppChange
        // Blocking more needs a plan. Checked before the phone changes anything.
        if plan.tightensAnything, !requirePlan(.apps) { return false }

        busy = true
        defer { busy = false }
        do {
            if plan.tightensAnything {
                screenTime.setSelection(plan.immediate, for: mode)
                if !block.isTemporarilyUnlocked(at: serverNow) {
                    ShieldController.applyStoredShieldsUnlessOpen()
                }
                let size = AppChangePlan.blockSize(plan.immediate, mode: mode)
                _ = try await api.updateBlockApps(appCount: size.appCount, categoryCount: size.categoryCount,
                                                  allowedCount: size.allowedCount)
            }

            if plan.opensAnything {
                let unchanged = pending.map { AppChangePlan.same($0.opened, plan.opened) } ?? false
                if !unchanged {
                    let opened = AppChangePlan.counts(plan.opened)
                    let size = AppChangePlan.blockSize(plan.proposed, mode: mode)
                    let request = try await api.requestAppChange(
                        openedApps: opened.apps, openedCategories: opened.categories,
                        appCount: size.appCount, categoryCount: size.categoryCount, allowedCount: size.allowedCount)
                    SharedStore.pendingAppChange = PendingAppChange(
                        requestID: request.id, createdAt: request.createdAt, blockID: block.id.uuidString,
                        mode: mode, opened: plan.opened)
                }
            } else if pending != nil {
                try await api.cancelAppChange()
                SharedStore.pendingAppChange = nil
            }
            await refresh()
            return true
        } catch {
            await refresh()
            if error.needsPlan { paywall = .apps } else { errorMessage = error.userMessage }
            return false
        }
    }

    func withdrawAppChange() async {
        await run {
            try await self.api.cancelAppChange()
            SharedStore.pendingAppChange = nil
        }
    }

    /// Keyholder approves or declines an app change.
    func decideAppChange(requestID: UUID, approve: Bool) async {
        await run { _ = try await self.api.decideAppChange(requestID: requestID, approve: approve) }
    }

    func startBreakGlass() async {
        await run { _ = try await self.api.startBreakGlass() }
    }

    func cancelBreakGlass() async {
        await run { _ = try await self.api.cancelBreakGlass() }
    }

    func lengthenCoolingOff(hours: Int) async {
        guard requirePlan(.settings) else { return }
        await run(plan: .settings) { _ = try await self.api.lengthenCoolingOff(hours: hours) }
    }

    func createInvite(mode: InviteMode) async -> String? {
        busy = true
        defer { busy = false }
        do {
            return try await api.createInvite(mode: mode)
        } catch {
            errorMessage = error.userMessage
            return nil
        }
    }

    func previewInvite(code: String) async -> InvitePreview? {
        do {
            return try await api.getInvite(code: code)
        } catch {
            errorMessage = error.userMessage
            return nil
        }
    }

    func acceptInvite(code: String) async -> Bool {
        var ok = false
        await run {
            try await self.api.acceptInvite(code: code)
            ok = true
        }
        return ok
    }

    func endKey(_ key: Key) async {
        await run { try await self.api.endKey(id: key.id) }
    }

    func updateDisplayName(_ name: String) async {
        await run { _ = try await self.api.updateDisplayName(name) }
    }

    // MARK: Deep links and notifications

    func handle(url: URL) {
        // keyholder://invite/CODE
        guard url.scheme == "keyholder", url.host == "invite" else { return }
        let code = url.pathComponents.dropFirst().first
        sheet = .accept(code: code)
    }

    func handleNotification(userInfo: [AnyHashable: Any], actionIdentifier: String) async {
        let data = userInfo["data"] as? [String: Any]
        let requestID = (data?["request_id"] as? String).flatMap(UUID.init(uuidString:))

        switch actionIdentifier {
        case PushRegistrar.Action.approve15:
            if let requestID { await decide(requestID: requestID, decision: .approvedTimed, minutes: 15) }
        case PushRegistrar.Action.approve60:
            if let requestID { await decide(requestID: requestID, decision: .approvedTimed, minutes: 60) }
        case PushRegistrar.Action.deny:
            if let requestID { await decide(requestID: requestID, decision: .denied, minutes: nil) }
        case PushRegistrar.Action.approveApps:
            if let requestID { await decideAppChange(requestID: requestID, approve: true) }
        case PushRegistrar.Action.denyApps:
            if let requestID { await decideAppChange(requestID: requestID, approve: false) }
        case PushRegistrar.Action.approveAllowance:
            if let requestID { await decideAllowance(requestID: requestID, approve: true) }
        case PushRegistrar.Action.denyAllowance:
            if let requestID { await decideAllowance(requestID: requestID, approve: false) }
        default:
            await refresh()
            // Tapping a request notification opens the decide sheet.
            let category = userInfo["category"] as? String
            let asksHolder = [PushRegistrar.unlockRequestCategory, PushRegistrar.appChangeRequestCategory,
                              PushRegistrar.allowanceRequestCategory].contains(category ?? "")
            if asksHolder,
               let held = snapshot?.held.first(where: {
                   $0.pendingRequest?.id == requestID || $0.pendingAppChange?.id == requestID
                       || $0.pendingAllowance?.id == requestID
               }) {
                openKey = held.id
            }
        }
    }

    // MARK: Helpers

    /// `plan`: where to open the paywall if the server says a plan is needed
    /// (this phone's idea of the plan was out of date).
    private func run(plan: PaywallSource? = nil, _ work: @escaping () async throws -> Void) async {
        busy = true
        defer { busy = false }
        do {
            try await work()
            await refresh()
        } catch let error where error.isCancellation {
            return
        } catch let error where error.needsPlan && plan != nil {
            await refresh()
            paywall = plan
        } catch let error where error.isConnectionProblem {
            // The request may or may not have reached the server: show what's true now.
            await refresh()
            errorMessage = "The connection dropped. If nothing changed, try again."
        } catch {
            errorMessage = error.userMessage
        }
    }
}
