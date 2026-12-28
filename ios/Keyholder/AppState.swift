import Foundation
import SwiftUI
import FamilyControls
import Supabase
import Network
import UserNotifications

/// Single source of truth for the UI. Talks to SupabaseService, keeps the
/// device reconciled through ScreenTimeController.
@MainActor
final class AppState: ObservableObject {
    static let shared = AppState()

    enum Phase: Equatable { case loading, signedOut, signedIn }

    /// Pages pushed on top of the home screen.
    enum Route: Hashable {
        /// "Keys in your hand": everyone whose key you hold.
        case keys
        /// One person whose key you hold, by key id.
        case key(UUID)
        case settings
        /// Your account: name, data, sign out, delete.
        case account
        /// "Report a bug or suggest an idea", from Settings.
        case feedback
        /// "Your time": what was asked for, given and used.
        case statistics
        /// TestFlight only: which apps are becoming a habit (`HabitWatch`).
        case habitTest
        /// "Want less of this?", for one app by its place in `HabitWatch.apps`.
        case habitAsk(Int)
        /// The minutes behind it, day by day.
        case habitTime
    }

    enum Sheet: Identifiable {
        case lock, request, breakGlass, invite, editApps, allowance, focus
        /// Settings › Websites to block / Blocked websites.
        case websites
        /// Keyholder Plus, to keep a lock whose Plus has ended.
        case plus
        /// Settings › Switch keyholder.
        case switchKeyholder
        /// The invite for the next keyholder, once the switch is agreed.
        case switchInvite
        case accept(code: String?)
        case decide(HeldKey)

        var id: String {
            switch self {
            case .lock: return "lock"
            case .request: return "request"
            case .breakGlass: return "breakGlass"
            case .invite: return "invite"
            case .editApps: return "editApps"
            case .allowance: return "allowance"
            case .focus: return "focus"
            case .websites: return "websites"
            case .plus: return "plus"
            case .switchKeyholder: return "switchKeyholder"
            case .switchInvite: return "switchInvite"
            case .accept: return "accept"
            case .decide(let held): return "decide-\(held.id)"
            }
        }
    }

    @Published private(set) var phase: Phase = .loading
    @Published private(set) var snapshot: Snapshot?
    /// My latest request for time, for the home page to say when it was refused.
    @Published private(set) var latestTimeRequest: UnlockRequest?
    @Published var errorMessage: String?
    /// The last refresh couldn't reach the server. Shown as a quiet label, not an alert.
    @Published private(set) var isOffline = false
    @Published var sheet: Sheet?
    /// The pages open on top of the home screen.
    @Published var path: [Route] = []
    /// An invite code from a link that arrived before sign-in finished.
    @Published private(set) var pendingInviteCode: String?
    /// Whether iOS has been asked about notifications, and the answer. Nil
    /// until iOS says: a guess would flash the offer on the home screen.
    @Published private(set) var notificationStatus: UNAuthorizationStatus?
    /// This phone is locked under a different account than the one signed in.
    @Published private(set) var lockedByAnotherAccount = false
    @Published var busy = false

    /// serverTime - localTime at last snapshot. Streak display uses server time.
    @Published private(set) var clockOffset: TimeInterval = 0

    let screenTime = ScreenTimeController()
    let plus = PlusStore()
    let tour = TourController()
    private let api = SupabaseService.shared
    private var channel: RealtimeSubscription?
    private var bootstrapTask: Task<Void, Never>?
    private var pendingAppleCode: String?
    private let pathMonitor = NWPathMonitor()

    /// The signed-in account, once the first snapshot is in.
    var userID: UUID? { snapshot?.me.id ?? api.currentUserID }

    /// Whether this account may start a block, or make one stricter. The server decides.
    var canLock: Bool { snapshot?.access?.canLock ?? true }
    /// Whether locking needs Keyholder Plus that this account doesn't have.
    var needsPlus: Bool { !canLock }

    /// "Lock my apps". Keyholder Plus, if it's needed, is offered at the
    /// flow's last step, on Lock.
    func startLocking() {
        guard !lockedByAnotherAccount else { return }
        sheet = .lock
    }
    private var unlockTimer: Task<Void, Never>?
    private var pendingAppleName: String?

    var serverNow: Date { Date().addingTimeInterval(clockOffset) }

    // MARK: Lifecycle

    /// Starts listening for sign-in changes. Called from the app delegate, so
    /// it also runs when iOS launches the app in the background, and from the
    /// first view. Runs once.
    func start() {
        guard bootstrapTask == nil else { return }
        #if DEBUG
        if let shot = StoreShot.current {
            showStoreShot(shot)
            return
        }
        #endif
        plus.onChange = { [weak self] active in await self?.plusChanged(active) }
        pathMonitor.pathUpdateHandler = { [weak self] path in
            guard path.status == .satisfied else { return }
            Task { @MainActor in
                guard let self, self.isOffline else { return }
                await self.refresh()
            }
        }
        pathMonitor.start(queue: DispatchQueue(label: "keyholder.path"))
        bootstrapTask = Task { [weak self] in await self?.bootstrap() }
    }

    /// For background launches: gives the stored session a moment to load.
    func waitUntilReady() async {
        start()
        for _ in 0..<40 where phase == .loading {
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
    }

    private func bootstrap() async {
        screenTime.refreshStatus()
        for await (event, session) in api.client.auth.authStateChanges {
            switch event {
            case .initialSession, .signedIn, .tokenRefreshed:
                if session != nil {
                    if phase != .signedIn {
                        phase = .signedIn
                        await onSignedIn()
                        openPendingInvite()
                    }
                } else {
                    phase = .signedOut
                }
            case .signedOut, .userDeleted:
                await onSignedOut()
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
        if let code = pendingAppleCode {
            pendingAppleCode = nil
            Task { await api.linkApple(authorizationCode: code) }
        }
        // Before the home screen has something to show: its offer to turn
        // notifications on is there from the start, or not at all.
        await refreshNotificationStatus()
        await refresh()
        if let userID { await plus.start(userID: userID) }
        channel = await api.subscribeToChanges { [weak self] in
            Task { @MainActor in self?.refreshSoon() }
        }
        // Notifications are asked for when they first matter, not here. If
        // they were allowed before, registering gets this phone its token.
        await refreshNotificationStatus()
        if notificationStatus == .authorized || notificationStatus == .provisional {
            UIApplication.shared.registerForRemoteNotifications()
        }
        // Every sign-in: the secret on the phone must belong to this account,
        // and a device row the server has cleaned up is made again.
        await registerDevice(apnsToken: nil)
    }

    private func onSignedOut() async {
        phase = .signedOut
        snapshot = nil
        latestTimeRequest = nil
        path = []
        sheet = nil
        lockedByAnotherAccount = false
        isOffline = false
        offlineRetry?.cancel()
        offlineRetry = nil
        pendingRealtimeRefresh?.cancel()
        unlockTimer?.cancel()
        SharedStore.streak = nil
        wantsToAskSince = nil
        WidgetRefresh.check()
        await plus.stop()
        tour.stop()
        let old = channel
        channel = nil
        await old?.stop()
    }

    // MARK: Notifications permission

    func refreshNotificationStatus() async {
        #if DEBUG
        guard storeShot == nil else { return }
        #endif
        notificationStatus = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    /// Whether to offer turning notifications on: iOS hasn't been asked yet,
    /// and there is someone to hear from.
    var shouldOfferNotifications: Bool {
        guard let snapshot else { return false }
        return Self.offersNotifications(notificationStatus,
                                        someoneToHearFrom: snapshot.keyholder != nil || !snapshot.held.isEmpty)
    }

    nonisolated static func offersNotifications(_ status: UNAuthorizationStatus?, someoneToHearFrom: Bool) -> Bool {
        status == .notDetermined && someoneToHearFrom
    }

    func askForNotifications() async {
        await PushRegistrar.requestPermissionAndRegister()
        await refreshNotificationStatus()
    }

    func signIn(idToken: String, nonce: String, fullName: String?, authorizationCode: String?) async {
        pendingAppleName = fullName
        pendingAppleCode = authorizationCode
        await run { try await self.api.signInWithApple(idToken: idToken, nonce: nonce) }
    }

    /// Whether a block is on, by the server or by what this phone remembers.
    /// The phone's memory covers the moments the server can't be asked.
    /// A block that belongs to another account doesn't hold this one here:
    /// they have to be able to sign out so its owner can sign in.
    var isLockedHere: Bool {
        snapshot?.block?.isActive == true || (SharedStore.blockActive && !lockedByAnotherAccount)
    }

    func signOut() async {
        guard !isLockedHere else {
            errorMessage = String(localized: "You can't sign out while your apps are locked. Ask your keyholder to end the block first.")
            return
        }
        await run { try await self.api.signOut() }
    }

    // MARK: Keyholder Plus

    /// RevenueCat says `plus` changed on this phone (a purchase, a restore, a
    /// renewal, an expiry). If the server sees it differently, it's asked to
    /// read RevenueCat now rather than wait for the webhook.
    private func plusChanged(_ active: Bool) async {
        guard phase == .signedIn, let access = snapshot?.access, active != access.hasPlus else { return }
        await syncPlus()
    }

    /// Asks the server to read this account from RevenueCat now, then reloads.
    func syncPlus() async {
        try? await api.syncPlus()
        await refresh()
    }

    /// After a purchase or a restore: asks the server to read RevenueCat, a few
    /// times while the store catches up. True once locking is open.
    func confirmPlus() async -> Bool {
        for attempt in 0..<4 {
            if attempt > 0 { try? await Task.sleep(nanoseconds: 1_500_000_000) }
            await syncPlus()
            if canLock { return true }
        }
        return false
    }

    /// Making a running lock stricter needs Keyholder Plus, as locking does.
    /// Checked before anything changes on the phone, since the server refuses it.
    private func mayTighten() -> Bool {
        guard canLock else {
            errorMessage = String(localized: "Making your lock stricter needs Keyholder Plus.")
            return false
        }
        return true
    }

    // MARK: Account

    /// While locked: starts the emergency unlock wait (or uses the one already
    /// running) and the server deletes the account once the lock is over.
    func deleteAccountWhenUnlocked() async {
        await run { try await self.api.requestAccountDeletion() }
    }

    /// Keeps an account that was waiting to be deleted. If asking to delete
    /// started the emergency unlock wait, the wait stops too.
    func keepAccount() async {
        await run { try await self.api.cancelAccountDeletion() }
    }

    /// The server deleted this account: it asked to be deleted while locked,
    /// and the lock ended while the app was closed. An account is only deleted
    /// once nothing is locked, so whatever this phone still enforces for it goes.
    private func letGoOfDeletedAccount() async {
        tour.forget(userID: userID)
        if let userID { AllowanceLog.forget(owner: "\(userID)") }
        if !lockedByAnotherAccount {
            ShieldController.clearEverything()
            SharedStore.clearBlockState()
            MonitorScheduler.cancel(.unlockWindow, .breakGlass, .allowance, .allowanceToday, .credit, .creditCheck)
            MonitorScheduler.ensureFocus()
            SharedStore.deviceID = nil
            SharedStore.deviceSecret = nil
        }
        await api.forgetSession()
        if phase != .signedOut { await onSignedOut() }
    }

    /// Deletes the account and everything stored for it. Refused by the server
    /// while locked: then deleteAccountWhenUnlocked. True when it's gone.
    func deleteAccount() async -> Bool {
        guard !isLockedHere else {
            await deleteAccountWhenUnlocked()
            return false
        }
        busy = true
        defer { busy = false }
        do {
            try await api.deleteAccount()
        } catch {
            errorMessage = error.isConnectionProblem ? String(localized: "No connection. Your account was not deleted.") : error.userMessage
            return false
        }
        tour.forget(userID: userID)
        if let userID { AllowanceLog.forget(owner: "\(userID)") }
        await plus.stop()
        // Another account's running block keeps its device identity.
        if !lockedByAnotherAccount {
            SharedStore.deviceID = nil
            SharedStore.deviceSecret = nil
        }
        await api.forgetSession()
        if phase != .signedOut { await onSignedOut() }
        return true
    }

    /// Writes everything stored for this account to a file to share.
    func exportData() async -> URL? {
        busy = true
        defer { busy = false }
        do {
            let data = try await api.exportData()
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("keyholder-my-data.json")
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            errorMessage = error.userMessage
            return nil
        }
    }

    /// Sends a bug report or an idea from Settings. Nil once it is saved,
    /// otherwise what to show under the box; the message stays there.
    func sendFeedback(kind: FeedbackKind, message: String) async -> String? {
        #if DEBUG
        // The screenshots' made-up story sends nothing anywhere.
        if storeShot != nil { return nil }
        #endif
        do {
            try await api.sendFeedback(kind: kind.rawValue, message: message)
            return nil
        } catch {
            return error.isConnectionProblem
                ? String(localized: "Couldn't send. Check your connection and try again.")
                : error.userMessage
        }
    }

    // MARK: Refresh and reconcile

    private var refreshLoop: Task<Void, Never>?
    private var refreshWanted = false

    /// Loads the state from the server and makes the phone match it.
    ///
    /// Only one request runs at a time. A call that arrives while one is
    /// running asks for one more after it and waits for that, so every caller
    /// sees a state at least as new as its own change, responses never land
    /// out of order, and a burst of calls costs two requests, not one each.
    func refresh() async {
        guard phase == .signedIn else { return }
        #if DEBUG
        guard storeShot == nil else { return }
        #endif
        refreshWanted = true
        if refreshLoop == nil {
            refreshLoop = Task { [weak self] in
                while let self, self.refreshWanted {
                    self.refreshWanted = false
                    await self.performRefresh()
                }
                self?.refreshLoop = nil
            }
        }
        await refreshLoop?.value
    }

    private func performRefresh() async {
        // Asked for along with the snapshot, so the home page has both at
        // about the same moment; nothing waits for it.
        let latest = Task { try? await api.latestTimeRequest() }
        do {
            let snap = try await fetchSnapshot()
            // Signed out, or signed in as someone else, while it was on its way.
            guard phase == .signedIn, api.currentUserID.map({ $0 == snap.me.id }) ?? true else { return }
            markOnline()
            apply(snap)
            Task {
                // Without an answer, what was known stays.
                guard let request = await latest.value, request.requesterId == snapshot?.me.id,
                      request != latestTimeRequest else { return }
                latestTimeRequest = request
            }
            scheduleLocalTimers(for: snap.block)
            await reportCreditUse(block: snap.block)
            await checkAuthorizationAndHeartbeat(block: snap.block)
        } catch let error where error.isCancellation {
            return
        } catch let error where error.isAccountGone {
            await letGoOfDeletedAccount()
        } catch let error where error.isConnectionProblem {
            // The block lives on the phone and keeps working; the path monitor
            // tries again when the network is back.
            markOffline()
        } catch {
            errorMessage = error.userMessage
        }
    }

    /// Takes a fresh snapshot: the published state, the clock, and the phone's shields.
    private func apply(_ snap: Snapshot) {
        snapshot = snap
        clockOffset = snap.serverTime.timeIntervalSinceNow
        let me = snap.me.id.uuidString
        lockedByAnotherAccount = SharedStore.isLockedByAnotherAccount(than: me)
        SharedStore.streak = snap.streak
        // Last, once the phone's lock is in step with the server.
        defer { WidgetRefresh.check() }
        guard !lockedByAnotherAccount else {
            checkLeftoverBlock()
            return
        }
        // Before anything can count: whose numbers these are.
        AllowanceLog.start(owner: me)
        settlePendingAppChange(snap)
        settleAllowance(snap)
        // Focus times first: they decide what reconcile leaves open.
        SharedStore.focusSchedule = snap.me.focusSchedule
        keepFocusTimeZone(snap.me)
        screenTime.reconcile(block: snap.block, holderName: snap.keyholder?.profile.displayName,
                             userID: me, now: serverNow)
        tour.snapshotChanged(snap, userID: snap.me.id)
        openAskFromWidget()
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

    private var leftoverCheck: Task<Void, Never>?
    private var focusZoneUpdating = false

    /// The phone holds a block from another account. If that block has since
    /// ended on the server, or its account is gone, nobody could ever sign in
    /// to clear it: ask the server with the phone's own secret, which belongs
    /// to the block's owner, and clear it here when there is nothing left to
    /// enforce. A block that is still on is left exactly as it is.
    private func checkLeftoverBlock() {
        guard leftoverCheck == nil else { return }
        leftoverCheck = Task { [weak self] in
            let active = await DeviceAPI.ownerHasActiveBlock()
            guard let self else { return }
            self.leftoverCheck = nil
            guard active == false, self.lockedByAnotherAccount else { return }
            ShieldController.clearEverything()
            SharedStore.clearBlockState()
            MonitorScheduler.cancel(.unlockWindow, .breakGlass, .allowance, .allowanceToday, .credit, .creditCheck)
            MonitorScheduler.ensureFocus()
            self.lockedByAnotherAccount = false
            await self.registerDevice(apnsToken: nil)
            await self.refresh()
        }
    }

    /// Offline: the path monitor refreshes when the network returns. One
    /// slower retry covers a network that is up but wasn't answering.
    private func markOffline() {
        isOffline = true
        guard offlineRetry == nil else { return }
        offlineRetry = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 60_000_000_000)
            guard let self, !Task.isCancelled else { return }
            self.offlineRetry = nil
            if self.isOffline { await self.refresh() }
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
            await checkIn()
            return
        }
        guard !revocationCheckInFlight else { return }
        revocationCheckInFlight = true
        defer { revocationCheckInFlight = false }

        for _ in 0..<4 {
            try? await Task.sleep(nanoseconds: 1_250_000_000)
            screenTime.refreshStatus()
            if screenTime.isAuthorized {
                await checkIn()
                return
            }
        }
        checkInFailed = true
        guard serverNow.timeIntervalSince(block.startedAt) > 60 else { return }
        try? await api.reportRevocation()
        await refreshSilently()
    }

    private func checkIn() async {
        do {
            try await api.heartbeat(authorized: true, shielded: ShieldController.isShielding)
            checkInFailed = false
        } catch {
            checkInFailed = true
        }
    }

    /// This phone's last check-in didn't get through. Home says the block is
    /// unverified only then: after 12 hours without opening Keyholder the
    /// server says so too, but opening it checks in within a second or two,
    /// and the note only flashed by.
    @Published private(set) var checkInFailed = false

    private var revocationCheckInFlight = false
    private var lastHeartbeatAt: Date?
    private var pendingRealtimeRefresh: Task<Void, Never>?

    /// Realtime changes and pushes arrive in bursts, often for the same
    /// change; refresh once they settle.
    func refreshSoon() {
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
        let server = block.allowance
        let local = SharedStore.allowanceSchedule
        let serverAt = block.allowanceSetAt ?? .distantPast
        let localAt = SharedStore.allowanceSetAt ?? .distantPast
        if server == local {
            if serverAt > localAt { SharedStore.allowanceSetAt = serverAt }
        } else if serverAt > localAt {
            SharedStore.allowanceSetAt = serverAt
            MonitorScheduler.applyAllowance(server)
        } else if local.isAtMost(server) {
            Task { [weak self] in _ = try? await self?.api.setBlockAllowance(days: local.days) }
        }
        // A new day may have a different amount.
        MonitorScheduler.rollAllowanceDay()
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
            var websiteCount: Int?
            if !pending.websitesToOpen.isEmpty {
                let remaining = SharedStore.blockedWebsites.filter { !pending.websitesToOpen.contains($0.id) }
                screenTime.setWebsites(remaining)
                websiteCount = remaining.count
            }
            SharedStore.pendingAppChange = nil
            let size = AppChangePlan.blockSize(updated, mode: pending.mode)
            Task { [weak self] in
                _ = try? await self?.api.updateBlockApps(appCount: size.appCount, categoryCount: size.categoryCount,
                                                         allowedCount: size.allowedCount, websiteCount: websiteCount)
            }
        case .denied, .cancelled, .expired:
            SharedStore.pendingAppChange = nil
        }
    }

    private func refreshSilently() async {
        if let snap = try? await fetchSnapshot() { apply(snap) }
    }

    func onForeground() async {
        guard phase == .signedIn else { return }
        await refreshNotificationStatus()
        await refresh()
    }

    // MARK: Device

    func registerDevice(apnsToken: String?) async {
        guard phase == .signedIn else { return }
        // The secret on this phone belongs to the account whose block is
        // running; registering for another account would replace it.
        guard !SharedStore.isLockedByAnotherAccount(than: userID?.uuidString) else { return }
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

    func lock(coolingOffHours: Int, denyAppRemoval: Bool = false) async {
        guard !lockedByAnotherAccount else {
            errorMessage = String(localized: "This iPhone is locked under another Keyholder account. Its block has to end first.")
            return
        }
        let mode = screenTime.mode
        let counts = screenTime.selectionCounts
        let allowedCount = screenTime.allowedCount
        if mode == .selected && counts.apps + counts.categories == 0 {
            errorMessage = String(localized: "Pick at least one app or category.")
            return
        }
        screenTime.persistSelection()

        // The allowance is stored before locking so the very first shields
        // already leave its apps open. On picked apps it covers all of them;
        // on everything-except, the apps chosen for it.
        let allowance = screenTime.allowanceMinutes
        let allowanceApps = mode == .selected ? screenTime.selection : screenTime.allowanceSelection
        let useAllowance = allowance > 0 && !AppChangePlan.isEmpty(allowanceApps)
        UserDefaults.standard.set(allowance, forKey: "lastAllowanceMinutes")
        SharedStore.allowanceSelection = allowanceApps
        SharedStore.allowanceMinutes = useAllowance ? allowance : 0
        SharedStore.allowanceDays = nil
        SharedStore.allowanceExhaustedDay = nil
        SharedStore.setAllowanceUsed(0)
        SharedStore.allowanceSetAt = serverNow
        SharedStore.denyAppRemoval = denyAppRemoval
        MonitorScheduler.cancel(.allowance, .allowanceToday)

        await run {
            _ = try await self.api.startBlock(coolingOffHours: coolingOffHours, mode: mode,
                                              appCount: counts.apps, categoryCount: counts.categories,
                                              allowedCount: allowedCount)
        }
        guard snapshot?.block?.isActive == true else {
            SharedStore.allowanceMinutes = 0
            SharedStore.denyAppRemoval = false
            return
        }
        let websites = SharedStore.blockedWebsites.count
        if websites > 0 {
            // The phone already blocks them; this tells the keyholder how many.
            let size = AppChangePlan.blockSize(SharedStore.selection(for: mode), mode: mode)
            _ = try? await api.updateBlockApps(appCount: size.appCount, categoryCount: size.categoryCount,
                                               allowedCount: size.allowedCount, websiteCount: websites)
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
        guard mayTighten() else { return }
        SharedStore.allowanceSetAt = serverNow
        SharedStore.allowanceDays = nil
        MonitorScheduler.restartAllowance(minutes: 0, selection: MonitorScheduler.allowanceApps())
        reapplyShieldsUnlessUnlocked()
        await run { _ = try await self.api.setBlockAllowance(minutes: 0) }
    }

    /// The locked person changes their own week. Days that only go down take
    /// effect at once; anything bigger is sent to the keyholder to decide.
    func changeAllowance(to schedule: AllowanceSchedule) async {
        guard !lockedByAnotherAccount else { return }
        let current = SharedStore.allowanceSchedule
        guard schedule != current else { return }
        #if DEBUG
        // A made-up lock: no Screen Time and no server.
        if storeShot != nil {
            if schedule.isAtMost(current) {
                SharedStore.allowanceDays = schedule.storedDays
                SharedStore.allowanceMinutes = schedule.minutes(on: serverNow)
                objectWillChange.send()
            }
            return
        }
        #endif
        if schedule.isAtMost(current) {
            guard mayTighten() else { return }
            SharedStore.allowanceSetAt = serverNow
            MonitorScheduler.applyAllowance(schedule)
            reapplyShieldsUnlessUnlocked()
            await run { _ = try await self.api.setBlockAllowance(days: schedule.days) }
        } else {
            await run { _ = try await self.api.requestAllowance(days: schedule.days) }
        }
    }

    /// Picks which apps the allowance covers, on an everything-except block.
    /// (On picked apps it covers every blocked app.) The minutes stay the
    /// same, and what's already used today still counts.
    func setAllowanceApps(_ selection: FamilyActivitySelection) {
        guard !lockedByAnotherAccount, SharedStore.blockMode == .allExcept else { return }
        MonitorScheduler.restartAllowance(minutes: SharedStore.allowanceMinutes, selection: selection)
        screenTime.allowanceSelection = selection
        reapplyShieldsUnlessUnlocked()
        objectWillChange.send()
    }

    func withdrawAllowanceRequest() async {
        await run { try await self.api.cancelAllowanceRequest() }
    }

    /// Keyholder answers a request for more allowance.
    func decideAllowance(requestID: UUID, approve: Bool) async {
        await run { _ = try await self.api.decideAllowance(requestID: requestID, approve: approve) }
    }

    /// Keyholder sets someone's daily allowance, day by day. All zero turns it off.
    func setAllowance(for held: HeldKey, schedule: AllowanceSchedule) async {
        await run { _ = try await self.api.holderSetAllowance(lockedID: held.profile.id, days: schedule.days) }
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
        #if DEBUG
        if let storeShot { return storeShot.history }
        #endif
        return try? await api.keyHistory(lockedID: held.profile.id)
    }

    /// For the statistics page: the server's part since a moment, and this
    /// phone's allowance. Throws when the server can't be read.
    func usageHistory(since: Date) async throws -> UsageHistory {
        #if DEBUG
        if let storeShot { return storeShot.usage }
        #endif
        var history = try await api.usageHistory(since: since, now: serverNow)
        (history.allowance, history.allowanceSince) = await Task.detached { (AllowanceLog.all(), AllowanceLog.since) }.value
        return history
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

    // MARK: App Store screenshots

    #if DEBUG
    /// Set when launched for App Store screenshots (StoreShots.swift).
    private(set) var storeShot: StoreShot?

    /// Made-up people at 9:41, no account and no network. Debug builds only.
    private func showStoreShot(_ shot: StoreShot) {
        storeShot = shot
        UserDefaults.standard.set(true, forKey: "askedForRating")
        SharedStore.focusSchedule = shot.focusSchedule
        PageCheck.setAllowance()
        notificationStatus = PageCheck.situation == .offer ? .notDetermined : .authorized
        checkInFailed = PageCheck.situation == .quiet
        if shot.scene == .paywall { plus.showStoreShotPlans() }
        if ProcessInfo.processInfo.arguments.contains("-HabitSample") { HabitSample.install() }
        let story = PageCheck.changed(shot.snapshot, now: shot.now)
        snapshot = story
        latestTimeRequest = PageCheck.refusal(in: story, now: shot.now)
        clockOffset = shot.now.timeIntervalSinceNow
        phase = .signedIn
        guard !PageCheck.staysHome else { return }
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 600_000_000)
            self?.path = PageCheck.path(story) ?? shot.path
            self?.sheet = PageCheck.sheet(story) ?? shot.sheet
        }
    }
    #endif

    // MARK: Focus times

    /// Saves focus times, then puts them in force on this phone. The refresh
    /// that follows picks up a clock of given time the server moved.
    @discardableResult
    func saveFocus(_ schedule: FocusSchedule) async -> Bool {
        var saved = false
        await run {
            try await self.api.setFocusTimes(schedule)
            self.screenTime.applyFocus(schedule, userID: self.userID?.uuidString)
            WidgetRefresh.check()
            saved = true
        }
        return saved
    }

    /// The focus time going on now on this phone, if locked.
    var currentFocus: DateInterval? {
        guard snapshot?.block?.isActive == true, !lockedByAnotherAccount else { return nil }
        #if DEBUG
        if let storeShot { return storeShot.focus }
        #endif
        return SharedStore.focusSchedule.current(at: SharedStore.trustedNow)
    }

    /// Focus times follow the phone's time zone. After travelling, the server's
    /// copy (used to start given time after focus) is brought along quietly.
    private func keepFocusTimeZone(_ me: Profile) {
        guard me.focusOn == true, let saved = me.focusTz, saved != TimeZone.current.identifier,
              !focusZoneUpdating else { return }
        focusZoneUpdating = true
        let schedule = me.focusSchedule
        Task { [weak self] in
            try? await self?.api.setFocusTimes(schedule)
            self?.focusZoneUpdating = false
        }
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
        if plan.tightensAnything && !mayTighten() { return false }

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

            let websites = pending?.websitesToOpen ?? []
            if plan.opensAnything {
                let unchanged = pending.map { AppChangePlan.same($0.opened, plan.opened) } ?? false
                if !unchanged {
                    try await sendAppChange(block: block, mode: mode, opened: plan.opened, openedWebsites: websites)
                }
            } else if let pending, !AppChangePlan.isEmpty(pending.opened) {
                if websites.isEmpty {
                    try await api.cancelAppChange()
                    SharedStore.pendingAppChange = nil
                } else {
                    // The apps part is dropped; the websites asked for still wait.
                    try await sendAppChange(block: block, mode: mode, opened: AppChangePlan.empty(for: mode),
                                            openedWebsites: websites)
                }
            }
            await refresh()
            return true
        } catch {
            errorMessage = error.userMessage
            await refresh()
            return false
        }
    }

    /// Sends the one request the keyholder sees for this block, replacing any
    /// earlier one: apps to open up and websites to unblock, together.
    private func sendAppChange(block: Block, mode: BlockMode, opened: FamilyActivitySelection,
                               openedWebsites: [String]) async throws {
        let counts = AppChangePlan.counts(opened)
        let after = AppChangePlan.applying(opened, to: SharedStore.selection(for: mode), mode: mode)
        let size = AppChangePlan.blockSize(after, mode: mode)
        let websitesLeft = SharedStore.blockedWebsites.filter { !openedWebsites.contains($0.id) }.count
        let request = try await api.requestAppChange(
            openedApps: counts.apps, openedCategories: counts.categories, openedWebsites: openedWebsites.count,
            appCount: size.appCount, categoryCount: size.categoryCount, allowedCount: size.allowedCount,
            websiteCount: websitesLeft)
        SharedStore.pendingAppChange = PendingAppChange(
            requestID: request.id, createdAt: request.createdAt, blockID: block.id.uuidString,
            mode: mode, opened: opened, openedWebsites: openedWebsites.isEmpty ? nil : openedWebsites)
    }

    // MARK: Websites while locked

    /// Blocks one more website on the running lock, right away; the keyholder
    /// sees the new count.
    func blockWebsite(_ site: BlockedWebsite) async {
        guard let block = snapshot?.block, block.isActive, !lockedByAnotherAccount else { return }
        var sites = SharedStore.blockedWebsites
        guard !sites.contains(where: { $0.id == site.id }), WebsiteLimits.fits(site, in: sites),
              mayTighten() else { return }
        sites.append(site)
        screenTime.setWebsites(sites)
        let mode = SharedStore.blockMode
        let size = AppChangePlan.blockSize(SharedStore.selection(for: mode), mode: mode)
        await run {
            _ = try await self.api.updateBlockApps(appCount: size.appCount, categoryCount: size.categoryCount,
                                                   allowedCount: size.allowedCount, websiteCount: sites.count)
        }
    }

    /// Asks the keyholder to unblock a website. Apps already asked for stay
    /// in the same request.
    func askToUnblockWebsite(_ site: BlockedWebsite) async {
        guard let block = snapshot?.block, block.isActive, !lockedByAnotherAccount else { return }
        let mode = SharedStore.blockMode
        let pending = pendingAppChange
        var websites = pending?.websitesToOpen ?? []
        guard !websites.contains(site.id) else { return }
        websites.append(site.id)
        let opened = pending.map { $0.mode == mode ? $0.opened : AppChangePlan.empty(for: mode) }
            ?? AppChangePlan.empty(for: mode)
        await run {
            try await self.sendAppChange(block: block, mode: mode, opened: opened, openedWebsites: websites)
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
        guard mayTighten() else { return }
        await run { _ = try await self.api.lengthenCoolingOff(hours: hours) }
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

    /// The invite for a code, or nil when there is none (or it was used, or
    /// has expired). Only real failures raise the alert.
    func previewInvite(code: String) async -> InvitePreview? {
        #if DEBUG
        if storeShot != nil { return PageCheck.invite(code: code) }
        #endif
        do {
            return try await api.getInvite(code: code)
        } catch let error where error.isCancellation {
            return nil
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

    // MARK: Switching keyholders

    /// Asks the keyholder to let go of the key. True when they've been asked.
    func askToSwitch() async -> Bool {
        var asked = false
        await run {
            try await self.api.requestKeySwitch()
            asked = true
        }
        return asked
    }

    /// The invite to send to the next keyholder, made when there isn't one yet.
    /// While nothing is locked, this is also what starts the switch.
    func switchInvite() async -> SwitchInvite? {
        let going = snapshot?.mySwitch
        if let invite = going?.invite, going?.isAgreed(at: serverNow) == true, invite.expiresAt > serverNow { return invite }
        var invite: SwitchInvite?
        await run {
            if self.snapshot?.block?.isActive != true, going?.isAgreed(at: self.serverNow) != true {
                try await self.api.requestKeySwitch()
            }
            invite = try await self.api.createSwitchInvite()
        }
        return invite
    }

    func cancelSwitch() async {
        await run { try await self.api.cancelKeySwitch() }
    }

    /// The keyholder answers someone who would like to switch.
    func decideSwitch(id: UUID, approve: Bool) async {
        await run { try await self.api.decideKeySwitch(id: id, approve: approve) }
    }

    func handBack(_ key: Key) async {
        await run { try await self.api.handBackKey(id: key.id) }
    }

    func updateDisplayName(_ name: String) async {
        await run { _ = try await self.api.updateDisplayName(name) }
    }

    // MARK: Deep links and notifications

    /// Invite links: `keyholder://invite/CODE` and `https://<site>/invite/CODE`.
    /// And the widget's "Ask Sam" button: `keyholder://ask`.
    func handle(url: URL) {
        if WidgetLink.isAsk(url) {
            wantsToAskSince = Date()
            openAskFromWidget()
            return
        }
        guard let code = InviteLink.code(from: url) else { return }
        if phase == .signedIn {
            tour.stop()
            path = []
            sheet = .accept(code: code)
        } else {
            // Opened from a link before signing in: show it right after.
            pendingInviteCode = code
        }
    }

    /// When the widget's button was tapped, until the page to ask opens. The
    /// tap may have started the app, which first has to hear from the server.
    private var wantsToAskSince: Date?

    /// Opens the page to ask for time, where the home page would offer it.
    /// Otherwise the tap just leads home.
    private func openAskFromWidget() {
        guard let since = wantsToAskSince, phase == .signedIn, let snapshot else { return }
        wantsToAskSince = nil
        // Too late: it would open in the middle of something else.
        guard abs(since.timeIntervalSinceNow) < 20, !lockedByAnotherAccount, sheet == nil,
              let block = snapshot.block, block.isActive, snapshot.keyholder != nil,
              snapshot.myPendingRequest == nil, !block.isTemporarilyUnlocked(at: serverNow) else { return }
        tour.stop()
        path = []
        sheet = .request
    }

    /// Opens an invite that arrived while signed out. Called once signed in.
    private func openPendingInvite() {
        guard phase == .signedIn, let code = pendingInviteCode else { return }
        pendingInviteCode = nil
        sheet = .accept(code: code)
    }

    func handleNotification(userInfo: [AnyHashable: Any], actionIdentifier: String) async {
        let data = userInfo["data"] as? [String: Any]
        let requestID = (data?["request_id"] as? String).flatMap(UUID.init(uuidString:))

        switch actionIdentifier {
        case PushRegistrar.Action.approve5:
            if let requestID { await decide(requestID: requestID, decision: .approvedTimed, minutes: 5) }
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
        case PushRegistrar.Action.approveSwitch:
            if let requestID { await decideSwitch(id: requestID, approve: true) }
        case PushRegistrar.Action.denySwitch:
            if let requestID { await decideSwitch(id: requestID, approve: false) }
        default:
            await refresh()
            // Tapping a request notification lands on the home screen, where
            // every request waits with its answer buttons.
            let category = userInfo["category"] as? String
            let asksHolder = [PushRegistrar.unlockRequestCategory, PushRegistrar.appChangeRequestCategory,
                              PushRegistrar.allowanceRequestCategory, PushRegistrar.switchRequestCategory].contains(category ?? "")
            // So does the answer about a switch: its card is there.
            if asksHolder || PushRegistrar.switchNewsCategories.contains(category ?? "") {
                tour.stop()
                sheet = nil
                path = []
            } else if category == HabitWatch.notificationCategory {
                // The tap can be what opened the app.
                await waitUntilReady()
                guard phase == .signedIn else { return }
                tour.stop()
                sheet = nil
                path = [.settings, .habitTest]
                if let app = userInfo[HabitWatch.notificationApp] as? Int { path.append(.habitAsk(app)) }
            }
        }
    }

    // MARK: Helpers

    private func run(_ work: @escaping () async throws -> Void) async {
        busy = true
        defer { busy = false }
        do {
            try await work()
            await refresh()
        } catch let error where error.isCancellation {
            return
        } catch let error where error.isConnectionProblem {
            // The request may or may not have reached the server: show what's true now.
            await refresh()
            errorMessage = String(localized: "The connection dropped. If nothing changed, try again.")
        } catch {
            errorMessage = error.userMessage
        }
    }
}
