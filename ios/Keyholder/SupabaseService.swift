import Foundation
import Supabase
import UIKit

/// All network access. One method per RPC in supabase/migrations/0001_init.sql.
final class SupabaseService {
    static let shared = SupabaseService()

    let client: SupabaseClient

    private init() {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        decoder.dateDecodingStrategy = .custom(SupabaseDates.decode)

        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        encoder.dateEncodingStrategy = .iso8601

        client = SupabaseClient(
            supabaseURL: SharedConfig.supabaseURL,
            supabaseKey: SharedConfig.supabaseAnonKey,
            options: SupabaseClientOptions(db: .init(encoder: encoder, decoder: decoder))
        )
    }

    // MARK: Auth

    var currentUserID: UUID? { client.auth.currentUser?.id }

    func signInWithApple(idToken: String, nonce: String) async throws {
        _ = try await client.auth.signInWithIdToken(
            credentials: OpenIDConnectCredentials(provider: .apple, idToken: idToken, nonce: nonce)
        )
    }

    func signOut() async throws {
        try await client.auth.signOut()
    }

    /// Forgets the session on this phone without asking the server. For after
    /// the account was deleted, when the server no longer knows the session.
    func forgetSession() async {
        try? await client.auth.signOut(scope: .local)
    }

    // MARK: Edge functions

    private struct FunctionReply: Decodable {
        let ok: Bool?
    }

    /// Hands Apple's one-time sign-in code to the server, which keeps what it
    /// needs to revoke the Apple sign-in when the account is deleted.
    func linkApple(authorizationCode: String) async {
        do {
            let _: FunctionReply = try await client.functions.invoke(
                "apple-link", options: FunctionInvokeOptions(body: ["authorizationCode": authorizationCode]))
        } catch {
            // Only needed for deleting the account later; sign-in goes on without it.
        }
    }

    /// Asks the server to read this account from RevenueCat now (billing-sync),
    /// after a purchase or a restore, instead of waiting for RevenueCat's
    /// webhook. The new state arrives with the next snapshot.
    func syncPlus() async throws {
        let _: FunctionReply = try await client.functions.invoke(
            "billing-sync", options: FunctionInvokeOptions(body: [String: String]()))
    }

    func deleteAccount() async throws {
        let _: FunctionReply = try await client.functions.invoke(
            "delete-account", options: FunctionInvokeOptions(body: [String: String]()))
    }

    /// Everything stored for this account, as JSON.
    func exportData() async throws -> Data {
        try await client.rpc("export_my_data").execute().data
    }

    // MARK: Snapshot

    func snapshot() async throws -> Snapshot {
        try await client.rpc("me_snapshot").execute().value
    }

    /// My latest request for time, with its answer. Time given unasked is kept
    /// as one too, so a no that time followed is never the latest.
    func latestTimeRequest() async throws -> UnlockRequest? {
        guard let me = currentUserID else { return nil }
        let latest: [UnlockRequest] = try await client.from("unlock_requests")
            .select()
            .eq("requester_id", value: me.uuidString)
            .eq("kind", value: RequestKind.time.rawValue)
            .order("created_at", ascending: false)
            .limit(1)
            .execute().value
        return latest.first
    }

    // MARK: Invites and keys

    func createInvite(mode: InviteMode) async throws -> String {
        try await client.rpc("create_invite", params: ["p_mode": mode.rawValue]).execute().value
    }

    /// Nil when there is no usable invite for the code.
    func getInvite(code: String) async throws -> InvitePreview? {
        try await client.rpc("get_invite", params: ["p_code": code]).execute().value
    }

    @discardableResult
    func acceptInvite(code: String) async throws -> [Key] {
        let keys: [Key] = try await client.rpc("accept_invite", params: ["p_code": code]).execute().value
        // The server answers a wrong code with no keys, so the guess is counted.
        if keys.isEmpty { throw KeyholderError.noSuchInvite }
        return keys
    }

    @discardableResult
    func endKey(id: UUID) async throws -> Key {
        try await client.rpc("end_key", params: ["p_key_id": id.uuidString]).execute().value
    }

    // MARK: Switching keyholders (migration 0028)

    /// Locked: asks the keyholder to let go of the key. Not locked: starts right away.
    @discardableResult
    func requestKeySwitch() async throws -> KeySwitch {
        try await client.rpc("request_key_switch").execute().value
    }

    func cancelKeySwitch() async throws {
        try await client.rpc("cancel_key_switch").execute()
    }

    /// The invite for the next keyholder, once the switch is agreed.
    func createSwitchInvite() async throws -> SwitchInvite {
        try await client.rpc("create_switch_invite").execute().value
    }

    private struct DecideSwitchParams: Encodable {
        let pSwitchId: String
        let pApprove: Bool
    }

    func decideKeySwitch(id: UUID, approve: Bool) async throws {
        try await client.rpc("decide_key_switch", params: DecideSwitchParams(
            pSwitchId: id.uuidString, pApprove: approve)).execute()
    }

    /// The keyholder lets go of a locked person's key: they choose who's next.
    func handBackKey(id: UUID) async throws {
        try await client.rpc("hand_back_key", params: ["p_key_id": id.uuidString]).execute()
    }

    // MARK: Blocks

    private struct StartBlockParams: Encodable {
        let pCoolingOffHours: Int
        let pAppCount: Int
        let pCategoryCount: Int
    }

    private struct StartBlockAllExceptParams: Encodable {
        let pCoolingOffHours: Int
        let pAppCount: Int
        let pCategoryCount: Int
        let pMode: String
        let pAllowedCount: Int
    }

    /// Selected mode sends only the original three arguments, so it works against
    /// any server version. Everything-except mode needs migration 0004.
    func startBlock(coolingOffHours: Int, mode: BlockMode, appCount: Int, categoryCount: Int,
                    allowedCount: Int) async throws -> Block {
        switch mode {
        case .selected:
            return try await client.rpc("start_block", params: StartBlockParams(
                pCoolingOffHours: coolingOffHours, pAppCount: appCount, pCategoryCount: categoryCount
            )).execute().value
        case .allExcept:
            return try await client.rpc("start_block", params: StartBlockAllExceptParams(
                pCoolingOffHours: coolingOffHours, pAppCount: 0, pCategoryCount: 0,
                pMode: mode.rawValue, pAllowedCount: allowedCount
            )).execute().value
        }
    }

    func lengthenCoolingOff(hours: Int) async throws -> Block {
        try await client.rpc("lengthen_cooling_off", params: ["p_hours": hours]).execute().value
    }

    /// While locked: deletes the account once the lock is over (migration 0019).
    func requestAccountDeletion() async throws {
        _ = try await client.rpc("request_account_deletion").execute()
    }

    func cancelAccountDeletion() async throws {
        _ = try await client.rpc("cancel_account_deletion").execute()
    }

    func startBreakGlass() async throws -> Block {
        try await client.rpc("start_break_glass").execute().value
    }

    func cancelBreakGlass() async throws -> Block {
        try await client.rpc("cancel_break_glass").execute().value
    }

    func completeBreakGlass() async throws -> Block {
        try await client.rpc("complete_break_glass").execute().value
    }

    func reportRevocation() async throws {
        try await client.rpc("report_revocation").execute()
    }

    private struct HeartbeatParams: Encodable {
        let pAuthorized: Bool
        let pShielded: Bool
    }

    func heartbeat(authorized: Bool, shielded: Bool) async throws {
        try await client.rpc("heartbeat", params: HeartbeatParams(pAuthorized: authorized, pShielded: shielded)).execute()
    }

    // MARK: Requests

    private struct RequestUnlockParams: Encodable {
        let pMinutes: Int?
    }

    func requestUnlock(minutes: Int?) async throws -> UnlockRequest {
        try await client.rpc("request_unlock", params: RequestUnlockParams(pMinutes: minutes)).execute().value
    }

    private struct DecideParams: Encodable {
        let pRequestId: String
        let pDecision: String
        let pMinutes: Int?
    }

    func decideUnlock(requestID: UUID, decision: RequestDecision, minutes: Int?) async throws -> UnlockRequest {
        try await client.rpc("decide_unlock", params: DecideParams(
            pRequestId: requestID.uuidString, pDecision: decision.rawValue, pMinutes: minutes
        )).execute().value
    }

    private struct HolderUnlockParams: Encodable {
        let pLockedId: String
        let pDecision: String
        let pMinutes: Int?
    }

    /// Keyholder gives time without being asked.
    func holderUnlock(lockedID: UUID, decision: RequestDecision, minutes: Int?) async throws -> UnlockRequest {
        try await client.rpc("holder_unlock", params: HolderUnlockParams(
            pLockedId: lockedID.uuidString, pDecision: decision.rawValue, pMinutes: minutes
        )).execute().value
    }

    // MARK: Changing apps while locked (migration 0005)

    private struct RequestAppChangeParams: Encodable {
        let pOpenedApps: Int
        let pOpenedCategories: Int
        let pAppCount: Int
        let pCategoryCount: Int
        let pAllowedCount: Int
        /// Left out when no website is involved (migration 0026).
        let pOpenedWebsites: Int?
        let pWebsiteCount: Int?
    }

    /// Ask the keyholder to open apps up or unblock websites. The counts after
    /// the change describe the new block size.
    func requestAppChange(openedApps: Int, openedCategories: Int, openedWebsites: Int = 0,
                          appCount: Int, categoryCount: Int, allowedCount: Int,
                          websiteCount: Int? = nil) async throws -> UnlockRequest {
        try await client.rpc("request_app_change", params: RequestAppChangeParams(
            pOpenedApps: openedApps, pOpenedCategories: openedCategories,
            pAppCount: appCount, pCategoryCount: categoryCount, pAllowedCount: allowedCount,
            pOpenedWebsites: openedWebsites > 0 ? openedWebsites : nil,
            pWebsiteCount: openedWebsites > 0 ? websiteCount : nil
        )).execute().value
    }

    private struct DecideAppChangeParams: Encodable {
        let pRequestId: String
        let pApprove: Bool
    }

    func decideAppChange(requestID: UUID, approve: Bool) async throws -> UnlockRequest {
        try await client.rpc("decide_app_change", params: DecideAppChangeParams(
            pRequestId: requestID.uuidString, pApprove: approve
        )).execute().value
    }

    func cancelAppChange() async throws {
        try await client.rpc("cancel_app_change").execute()
    }

    private struct UpdateBlockAppsParams: Encodable {
        let pAppCount: Int
        let pCategoryCount: Int
        let pAllowedCount: Int
        /// Left out to keep the count the server has (migration 0026).
        let pWebsiteCount: Int?
    }

    /// Tell the server the block's new size after a change took effect on the phone.
    func updateBlockApps(appCount: Int, categoryCount: Int, allowedCount: Int,
                         websiteCount: Int? = nil) async throws -> Block {
        try await client.rpc("update_block_apps", params: UpdateBlockAppsParams(
            pAppCount: appCount, pCategoryCount: categoryCount, pAllowedCount: allowedCount,
            pWebsiteCount: websiteCount
        )).execute().value
    }

    // MARK: Nicknames and allowance (migration 0008)

    private struct NicknameParams: Encodable {
        let pTarget: String
        let pName: String
    }

    /// An empty name clears the nickname.
    func setNickname(target: UUID, name: String) async throws {
        try await client.rpc("set_nickname", params: NicknameParams(pTarget: target.uuidString, pName: name)).execute()
    }

    func setBlockAllowance(minutes: Int) async throws -> Block {
        try await client.rpc("set_block_allowance", params: ["p_minutes": minutes]).execute().value
    }

    // MARK: Time balance (migration 0012)

    private struct GiveCreditParams: Encodable {
        let pLockedId: String
        let pMinutes: Int
    }

    /// The keyholder gives time: it goes into the locked person's balance.
    func giveCredit(lockedID: UUID, minutes: Int) async throws -> Block {
        try await client.rpc("give_credit", params: GiveCreditParams(
            pLockedId: lockedID.uuidString, pMinutes: minutes)).execute().value
    }

    /// The locked person starts using their balance.
    func useCredit() async throws -> Block {
        try await client.rpc("use_credit").execute().value
    }

    /// The locked person locks again; what's left stays in the balance.
    func stopCredit() async throws -> Block {
        try await client.rpc("stop_credit").execute().value
    }

    private struct CreditUsedParams: Encodable {
        let pBlockId: String
        let pUsedSeconds: Int
    }

    /// Given time used on picked apps so far, as a running total (migration 0013).
    @discardableResult
    func reportCreditUsed(blockID: UUID, usedSeconds: Int) async throws -> Block {
        try await client.rpc("report_credit_used", params: CreditUsedParams(
            pBlockId: blockID.uuidString, pUsedSeconds: usedSeconds)).execute().value
    }

    // MARK: Focus times (migration 0021)

    private struct FocusParams: Encodable {
        let pOn: Bool
        let pWindows: [FocusWindow]
        let pTz: String
    }

    /// The person's focus times, in this phone's time zone. Free to change at any time.
    func setFocusTimes(_ schedule: FocusSchedule) async throws {
        try await client.rpc("set_focus_times", params: FocusParams(
            pOn: schedule.on, pWindows: schedule.windows, pTz: TimeZone.current.identifier)).execute()
    }

    // MARK: Allowance control (migration 0010)

    // MARK: A different allowance on different days (migration 0016)

    private struct AllowanceDaysParams: Encodable {
        let pDays: [Int]
    }

    private struct HolderAllowanceDaysParams: Encodable {
        let pLockedId: String
        let pDays: [Int]
    }

    /// The keyholder sets the allowance for each day, Monday first.
    func holderSetAllowance(lockedID: UUID, days: [Int]) async throws -> Block {
        try await client.rpc("holder_set_allowance_days", params: HolderAllowanceDaysParams(
            pLockedId: lockedID.uuidString, pDays: days)).execute().value
    }

    /// The locked person lowers days of their own allowance.
    @discardableResult
    func setBlockAllowance(days: [Int]) async throws -> Block {
        try await client.rpc("set_block_allowance_days", params: AllowanceDaysParams(pDays: days)).execute().value
    }

    /// The locked person asks for a week with more in it.
    func requestAllowance(days: [Int]) async throws -> AllowanceRequest {
        try await client.rpc("request_allowance_days", params: AllowanceDaysParams(pDays: days)).execute().value
    }

    private struct DecideAllowanceParams: Encodable {
        let pRequestId: String
        let pApprove: Bool
    }

    func decideAllowance(requestID: UUID, approve: Bool) async throws -> AllowanceRequest {
        try await client.rpc("decide_allowance", params: DecideAllowanceParams(
            pRequestId: requestID.uuidString, pApprove: approve)).execute().value
    }

    func cancelAllowanceRequest() async throws {
        try await client.rpc("cancel_allowance_request").execute()
    }

    func keyHistory(lockedID: UUID) async throws -> KeyHistory {
        try await client.rpc("key_history", params: ["p_locked_id": lockedID.uuidString]).execute().value
    }

    // MARK: Statistics

    /// My requests, the use of given time and my locks since a moment, from
    /// rows I'm allowed to read. The allowance isn't here: it's on the phone.
    func usageHistory(since: Date, now: Date) async throws -> UsageHistory {
        guard let me = currentUserID?.uuidString else { return UsageHistory() }
        let from = ISO8601DateFormatter().string(from: since)

        async let requests: [UnlockRequest] = pages { range in
            try await self.client.from("unlock_requests")
                .select()
                .eq("requester_id", value: me)
                .eq("kind", value: RequestKind.time.rawValue)
                .gte("created_at", value: from)
                .order("created_at", ascending: true)
                .range(from: range.lowerBound, to: range.upperBound)
                .execute().value
        }
        async let events: [CreditRow] = pages { range in
            try await self.client.from("events")
                .select("id,block_id,type,payload,created_at")
                .eq("user_id", value: me)
                .in("type", values: ["credit_used", "credit_given", "credit_started", "credit_stopped", "credit_expired"])
                .gte("created_at", value: from)
                .order("id", ascending: true)
                .range(from: range.lowerBound, to: range.upperBound)
                .execute().value
        }
        async let blocks: [LockRow] = pages { range in
            try await self.client.from("blocks")
                .select("id,started_at,ended_at")
                .eq("user_id", value: me)
                .order("started_at", ascending: true)
                .range(from: range.lowerBound, to: range.upperBound)
                .execute().value
        }
        return UsageHistory(requests: try await requests, credit: try await events.compactMap(\.event),
                            locks: try await blocks.map { ($0.id, $0.startedAt, $0.endedAt) }, now: now)
    }

    /// Every row, a thousand at a time: the most the server gives at once.
    private func pages<Row>(_ load: (ClosedRange<Int>) async throws -> [Row]) async throws -> [Row] {
        var rows: [Row] = []
        while true {
            let page = try await load(rows.count...(rows.count + 999))
            rows += page
            if page.count < 1_000 { return rows }
        }
    }

    private struct LockRow: Decodable {
        let id: UUID
        let startedAt: Date
        let endedAt: Date?
    }

    private struct CreditRow: Decodable {
        struct Payload: Decodable {
            let seconds: Int?
            let secondsLeft: Int?
            let minutes: Int?
            let running: Bool?
            let mode: String?
            let until: Date?
            let focusUntil: Date?
            let expiresAt: Date?
        }
        let blockId: UUID?
        let type: String
        let payload: Payload
        let createdAt: Date

        var event: UsageHistory.CreditEvent? {
            guard let kind = UsageHistory.CreditEvent.Kind(rawValue: type) else { return nil }
            return .init(kind: kind, blockID: blockId, at: createdAt, seconds: payload.seconds ?? payload.secondsLeft,
                         minutes: payload.minutes, running: payload.running ?? false, mode: payload.mode,
                         until: payload.until, focusUntil: payload.focusUntil, expiresAt: payload.expiresAt)
        }
    }

    // MARK: Device and profile

    private struct RegisterDeviceParams: Encodable {
        let pApnsToken: String?
        let pDeviceId: String?
        let pLang: String
        /// The phone's time zone, so given time ends at midnight where it is.
        let pTz: String
    }

    /// The language the app is showing, so the server sends pushes in it.
    /// Only English and French exist on both sides.
    private static var appLanguage: String {
        Bundle.main.preferredLocalizations.first?.hasPrefix("fr") == true ? "fr" : "en"
    }

    func registerDevice(apnsToken: String?, deviceID: String?) async throws -> Device {
        try await client.rpc("register_device", params: RegisterDeviceParams(
            pApnsToken: apnsToken, pDeviceId: deviceID, pLang: Self.appLanguage,
            pTz: TimeZone.current.identifier
        )).execute().value
    }

    // MARK: Feedback

    private struct FeedbackParams: Encodable {
        let pKind: String
        let pMessage: String
        let pAppVersion: String?
        let pOsVersion: String
        let pDevice: String
        let pLang: String
    }

    /// A bug report or an idea from Settings, with what it takes to find a
    /// bug: the app's version and build, the iOS version and the iPhone model.
    func sendFeedback(kind: String, message: String) async throws {
        try await client.rpc("send_feedback", params: FeedbackParams(
            pKind: kind, pMessage: message, pAppVersion: Self.appVersion,
            pOsVersion: UIDevice.current.systemVersion, pDevice: Self.deviceModel,
            pLang: Self.appLanguage
        )).execute()
    }

    /// "1.0 (22)".
    private static var appVersion: String? {
        let info = Bundle.main.infoDictionary
        guard let version = info?["CFBundleShortVersionString"] as? String else { return nil }
        guard let build = info?["CFBundleVersion"] as? String else { return version }
        return "\(version) (\(build))"
    }

    /// The model's identifier, such as "iPhone17,1"; the simulated one in the simulator.
    private static var deviceModel: String {
        if let simulated = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] { return simulated }
        var system = utsname()
        uname(&system)
        return withUnsafeBytes(of: &system.machine) { bytes in
            String(decoding: bytes.prefix(while: { $0 != 0 }), as: UTF8.self)
        }
    }

    func updateDisplayName(_ name: String) async throws -> Profile {
        try await client.rpc("update_display_name", params: ["p_name": name]).execute().value
    }

    // MARK: Realtime

    /// Fires `onChange` whenever a row the user can see changes in the tables
    /// that drive the home screen. RLS scopes what is delivered.
    func subscribeToChanges(onChange: @escaping @Sendable () -> Void) async -> RealtimeSubscription {
        let channel = client.channel("home")
        let streams = ["unlock_requests", "blocks", "keys", "streaks", "allowance_requests", "key_switches"].map { table in
            channel.postgresChange(AnyAction.self, schema: "public", table: table)
        }
        let listeners = streams.map { stream in
            Task {
                for await _ in stream { onChange() }
            }
        }
        // Realtime is a nicety; pushes and pull-to-refresh still work if this fails.
        try? await channel.subscribe()
        return RealtimeSubscription(channel: channel, listeners: listeners)
    }
}

/// The open realtime channel and the tasks listening to it, so both can be
/// stopped at sign-out.
struct RealtimeSubscription {
    let channel: RealtimeChannelV2
    let listeners: [Task<Void, Never>]

    func stop() async {
        listeners.forEach { $0.cancel() }
        await channel.unsubscribe()
    }
}

enum KeyholderError: LocalizedError {
    case noSuchInvite

    var errorDescription: String? {
        switch self {
        case .noSuchInvite: return String(localized: "No invite found for that code. Check it and try again.")
        }
    }
}

extension Error {
    /// The account was deleted on the server (it can happen while the app is
    /// closed, once a lock it was waiting on is over).
    var isAccountGone: Bool {
        (self as? PostgrestError)?.message.localizedCaseInsensitiveContains("account deleted") == true
    }

    /// Postgres `raise exception` messages come back wrapped; surface the useful part.
    var userMessage: String {
        if let pg = self as? PostgrestError {
            return Self.plain(pg.message)
        }
        // Edge functions answer errors as { "error": "..." }.
        if let failure = self as? FunctionsError, case let .httpError(_, data) = failure,
           let body = try? JSONDecoder().decode([String: String].self, from: data),
           let message = body["error"] {
            return Self.plain(message)
        }
        if isConnectionProblem {
            return String(localized: "No connection. Check your signal and try again.")
        }
        return localizedDescription
    }

    /// The server's short reasons, as sentences for a person.
    private static func plain(_ message: String) -> String {
        let known: [(String, String)] = [
            ("make your lock stricter", String(localized: "Making your lock stricter needs Keyholder Plus.")),
            ("keep your lock", String(localized: "Your Keyholder Plus has ended. Renew it to keep your lock.")),
            ("subscription required", String(localized: "Locking your phone needs Keyholder Plus.")),
            ("too many wrong codes", String(localized: "Too many wrong codes. Try again in an hour.")),
            ("too many invites", String(localized: "That's a lot of invites for one day. Try again tomorrow.")),
            ("while locked", String(localized: "You can't delete your account while your apps are locked. Ask your keyholder to end the block, or use emergency unlock.")),
            ("someone already holds that key", String(localized: "Someone already holds that key.")),
            ("you already hold that key", String(localized: "You already hold that key.")),
            ("switch not open", String(localized: "That switch is over. Ask your keyholder again.")),
            ("emergency unlock is running", String(localized: "You can't switch keyholders while your lock is ending.")),
            ("too many switch requests", String(localized: "You've asked several times today. Try again tomorrow.")),
            ("invite already used", String(localized: "That invite was already used. Ask for a new one.")),
            ("invite expired", String(localized: "That invite has expired. Ask for a new one.")),
            ("own invite", String(localized: "That's your own invite. Send it to someone else.")),
            ("not authenticated", String(localized: "You're signed out. Sign in again.")),
            ("request already decided", String(localized: "That request was already answered.")),
            ("request not found", String(localized: "That request is no longer there.")),
            ("block already ended", String(localized: "That block has already ended.")),
            ("block not active", String(localized: "That block has already ended.")),
            ("already locked", String(localized: "Your apps are already locked.")),
            ("not locked", String(localized: "Your apps aren't locked right now.")),
            ("invalid code", String(localized: "That code doesn't work. Check it and try again.")),
            ("nobody holds your key", String(localized: "Nobody holds your key yet. Invite someone first.")),
            ("cannot end a key while a block is active", String(localized: "You can't stop holding this key while the block is on.")),
            ("purchase belongs to another account", String(localized: "This purchase belongs to another Keyholder account. Sign in with that account to use it.")),
            ("name must be 1 to 40 characters", String(localized: "Names can be 1 to 40 characters.")),
            ("already using time", String(localized: "Your apps are already open.")),
            ("no time to use", String(localized: "You have no granted time left.")),
            ("break glass not due", String(localized: "The emergency unlock wait isn't over yet.")),
            ("can only lengthen cooling off", String(localized: "The emergency unlock wait can only get longer.")),
            ("ask for more than you have now", String(localized: "Ask for more than you have now.")),
            ("only your keyholder can give you more time", String(localized: "Only your keyholder can give you more time.")),
            ("you do not hold that key", String(localized: "You don't hold that key anymore.")),
            ("not your key", String(localized: "You don't hold that key anymore.")),
            ("key not active", String(localized: "You don't hold that key anymore.")),
            ("you do not hold an active block", String(localized: "That block has already ended.")),
            ("not connected to that person", String(localized: "You're not connected to that person anymore.")),
            ("change your own name in Settings", String(localized: "Change your own name in Settings.")),
            ("nothing selected", String(localized: "Choose at least one app.")),
            ("add a focus time first", String(localized: "Add a focus time first.")),
            ("a focus time lasts at least 15 minutes", String(localized: "A focus time lasts at least 15 minutes.")),
            ("at most 6 focus times", String(localized: "You can have up to 6 focus times.")),
            ("pick at least one day for each focus time", String(localized: "Pick at least one day for each focus time.")),
            ("too many messages today", String(localized: "That's a lot of messages for one day. Try again tomorrow.")),
            ("message too long", String(localized: "Messages can be up to 4,000 characters.")),
            ("focus time", String(localized: "It's focus time. Your time waits until it ends.")),
        ]
        for (needle, sentence) in known where message.localizedCaseInsensitiveContains(needle) { return sentence }
        guard let first = message.first else { return String(localized: "Something went wrong. Try again.") }
        // Anything else is shown as the server wrote it, in English. In another
        // language, lead with a sentence the person can read and keep the
        // server's words for a support message.
        if Bundle.main.preferredLocalizations.first?.hasPrefix("en") == false {
            return String(localized: "Something went wrong. Try again.") + " (\(message))"
        }
        return first.uppercased() + message.dropFirst() + (message.hasSuffix(".") ? "" : ".")
    }

    /// The request was cancelled, e.g. a pull-to-refresh that was let go.
    var isCancellation: Bool {
        if self is CancellationError { return true }
        let ns = self as NSError
        return ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled
    }

    /// No signal, a dropped connection, a timeout, or a cancelled request:
    /// worth retrying quietly, not worth an alert.
    var isConnectionProblem: Bool {
        if self is CancellationError { return true }
        let ns = self as NSError
        guard ns.domain == NSURLErrorDomain else { return false }
        return connectionErrorCodes.contains(ns.code)
    }
}

private let connectionErrorCodes: Set<Int> = [
    NSURLErrorNetworkConnectionLost,
    NSURLErrorNotConnectedToInternet,
    NSURLErrorTimedOut,
    NSURLErrorCannotConnectToHost,
    NSURLErrorCannotFindHost,
    NSURLErrorDNSLookupFailed,
    NSURLErrorInternationalRoamingOff,
    NSURLErrorDataNotAllowed,
    NSURLErrorCallIsActive,
    NSURLErrorSecureConnectionFailed,
    NSURLErrorCancelled,
]
