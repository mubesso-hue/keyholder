import Foundation

// Decoded with .convertFromSnakeCase and SupabaseDates.decode (see SupabaseService).

struct Profile: Codable, Identifiable, Equatable {
    let id: UUID
    /// Your nickname for this person if you set one, otherwise their own name.
    var displayName: String
    /// Their own name, when it differs from what you see (snapshot profiles only).
    var realName: String?
    /// When the account was made (your own profile only).
    var createdAt: Date?
    /// Asked to be deleted while locked: it goes when the lock is over (your own profile only).
    var deletionRequestedAt: Date?
    /// Focus times (your own profile only).
    var focusOn: Bool? = nil
    var focusWindows: [FocusWindow]? = nil
    /// The time zone the focus times were last saved in.
    var focusTz: String? = nil

    var hasNickname: Bool { realName != nil && realName != displayName }
    var focusSchedule: FocusSchedule { FocusSchedule(on: focusOn ?? false, windows: focusWindows ?? []) }
}

enum KeyStatus: String, Codable { case active, ended }

struct Key: Codable, Identifiable, Equatable {
    let id: UUID
    let holderId: UUID
    let lockedId: UUID
    let status: KeyStatus
    let createdAt: Date
    let endedAt: Date?
    let endedReason: String?
}

enum BlockStatus: String, Codable { case active, ended }

enum BlockEndReason: String, Codable {
    case holderEnded = "holder_ended"
    case breakGlass = "break_glass"
    case revoked
    case orphaned
    /// Keyholder Plus ended during the lock and the wait after it ran out.
    case plusEnded = "plus_ended"
    /// A reason added on the server after this build.
    case other

    init(from decoder: Decoder) throws {
        self = BlockEndReason(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .other
    }
}

struct Block: Codable, Identifiable, Equatable {
    let id: UUID
    let userId: UUID
    /// Nil in old history once the keyholder's account is gone.
    let keyId: UUID?
    let status: BlockStatus
    let coolingOffHours: Int
    let appCount: Int
    let categoryCount: Int
    let startedAt: Date
    let endedAt: Date?
    let endedReason: BlockEndReason?
    let unlockUntil: Date?
    let breakGlassStartedAt: Date?
    let breakGlassEndsAt: Date?
    let lastHeartbeatAt: Date
    let verified: Bool
    /// "selected" or "all_except". Optional so rows from before the column existed decode.
    let mode: String?
    let allowedCount: Int?
    /// Minutes a day on chosen apps before they block. Optional for older rows.
    let allowanceMinutes: Int?
    /// The allowance for each day, Monday first, when the days differ.
    /// `allowanceMinutes` is then the biggest day.
    let allowanceDays: [Int]?
    /// When the allowance was last changed, by either side.
    let allowanceSetAt: Date?
    /// Time given by the keyholder and not used yet. On picked apps it goes
    /// down as Screen Time counts use; on everything-except it's what was
    /// saved with Lock again.
    let creditSeconds: Int?
    /// Given time used on picked apps, as reported by the locked phone.
    let creditUsedSeconds: Int?
    /// When given time ends: midnight where the locked person lives, on the
    /// day it was given. Nil when none is left, or from servers before 0024.
    var creditExpiresAt: Date? = nil
    /// The emergency unlock wait running now was started because Keyholder
    /// Plus ended: renewing stops it; it can't be cancelled otherwise.
    var plusEndedWait: Bool? = nil
    /// Websites the lock blocks: a count only, the list stays on the phone
    /// (migration 0026). Nil from older servers.
    var websiteCount: Int? = nil

    var credit: Int { creditSeconds ?? 0 }
    var usedCredit: Int { creditUsedSeconds ?? 0 }

    var isActive: Bool { status == .active }

    /// The allowance for each day of the week.
    var allowance: AllowanceSchedule { AllowanceSchedule(minutes: allowanceMinutes ?? 0, days: allowanceDays) }

    var isAllExcept: Bool { mode == BlockMode.allExcept.rawValue }

    /// "Everything except 6 apps · 30 min a day allowed" or "5 apps, 1 category".
    var summary: String {
        var text: String
        if isAllExcept {
            let n = allowedCount ?? 0
            text = AppChange.everythingExcept(n)
        } else {
            text = "\(AppChange.apps(appCount)), \(AppChange.categories(categoryCount))"
        }
        if !allowance.isOff {
            text += String(localized: " · \(allowance.summary) allowed")
        }
        return text
    }

    func isTemporarilyUnlocked(at now: Date = Date()) -> Bool {
        guard let unlockUntil else { return false }
        return unlockUntil > now
    }

    var isBreakingGlass: Bool { breakGlassEndsAt != nil }

    /// Keyholder Plus ended: the lock ends when the wait is over, unless it's renewed.
    var endsForPlus: Bool { plusEndedWait == true && breakGlassEndsAt != nil }
}

enum RequestStatus: String, Codable { case pending, approved, denied, cancelled, expired }

enum RequestDecision: String, Codable {
    case approvedTimed = "approved_timed"
    case approvedEnd = "approved_end"
    case denied
}

enum RequestKind: String, Codable {
    /// Asking for time out of the block.
    case time
    /// Asking to open up apps that are blocked.
    case apps
}

/// What an app change asks for. Counts only: Apple keeps the apps themselves
/// private on the locked person's phone.
struct AppChange: Codable, Equatable {
    let mode: String?
    let openedApps: Int?
    let openedCategories: Int?
    let appCount: Int?
    let categoryCount: Int?
    let allowedCount: Int?
    /// Websites to unblock (migration 0026). Nil in older requests.
    var openedWebsites: Int? = nil

    /// "keep 2 more apps open", "unblock 1 app and 1 category",
    /// "keep 1 more app open and unblock 2 websites".
    var request: String {
        let apps = openedApps ?? 0, categories = openedCategories ?? 0, websites = openedWebsites ?? 0
        if mode == BlockMode.allExcept.rawValue {
            let parts = [
                apps > 0 ? (apps == 1 ? String(localized: "\(apps) more app") : String(localized: "\(apps) more apps")) : nil,
                categories > 0 ? (categories == 1 ? String(localized: "\(categories) more category")
                                                  : String(localized: "\(categories) more categories")) : nil,
            ].compactMap { $0 }
            let keep = parts.isEmpty ? nil : String(localized: "keep \(parts.joined(separator: String(localized: " and "))) open")
            let unblock = websites > 0 ? String(localized: "unblock \(Self.websites(websites))") : nil
            return [keep, unblock].compactMap { $0 }.joined(separator: String(localized: " and "))
        }
        return String(localized: "unblock \(AppChange.describe(apps: apps, categories: categories, websites: websites))")
    }

    /// "2 apps and 1 category", "3 apps, 1 category and 2 websites".
    static func describe(apps: Int, categories: Int, websites: Int = 0) -> String {
        let parts = [
            apps > 0 ? Self.apps(apps) : nil,
            categories > 0 ? Self.categories(categories) : nil,
            websites > 0 ? Self.websites(websites) : nil,
        ].compactMap { $0 }
        guard parts.count > 2 else { return parts.joined(separator: String(localized: " and ")) }
        return parts.dropLast().joined(separator: ", ") + String(localized: " and ") + parts[parts.count - 1]
    }

    /// "1 website", "3 websites".
    static func websites(_ n: Int) -> String {
        n == 1 ? String(localized: "\(n) website") : String(localized: "\(n) websites")
    }

    /// What an everything-except block covers: "Everything except 6 apps", or
    /// "Every app" when nothing is kept open.
    static func everythingExcept(_ n: Int) -> String {
        n == 0 ? String(localized: "Every app") : String(localized: "Everything except \(apps(n))")
    }

    /// "1 app", "3 apps".
    static func apps(_ n: Int) -> String {
        n == 1 ? String(localized: "\(n) app") : String(localized: "\(n) apps")
    }

    /// "1 category", "2 categories".
    static func categories(_ n: Int) -> String {
        n == 1 ? String(localized: "\(n) category") : String(localized: "\(n) categories")
    }
}

struct UnlockRequest: Codable, Identifiable, Equatable {
    let id: UUID
    let blockId: UUID
    let requesterId: UUID
    let holderId: UUID
    let requestedMinutes: Int?
    let status: RequestStatus
    let decision: RequestDecision?
    let approvedMinutes: Int?
    let unlockUntil: Date?
    let createdAt: Date
    let decidedAt: Date?
    /// Optional so rows from before migration 0005 decode as time requests.
    let kind: RequestKind?
    let change: AppChange?

    var isAppChange: Bool { kind == .apps }

    /// A request for time answered with a no on that day, where this phone is.
    func isRefused(onTheDayOf now: Date, calendar: Calendar = .current) -> Bool {
        guard status == .denied, !isAppChange, let decidedAt else { return false }
        return calendar.isDate(decidedAt, inSameDayAs: now)
    }
}

struct Keyholder: Codable, Equatable {
    let key: Key
    let profile: Profile
}

/// A locked person asking for a bigger daily allowance.
struct AllowanceRequest: Codable, Identifiable, Equatable {
    let id: UUID
    let blockId: UUID
    let requesterId: UUID
    let holderId: UUID
    let minutes: Int
    /// The week asked for, Monday first, when the days differ.
    let days: [Int]?
    let status: RequestStatus
    let createdAt: Date
    let decidedAt: Date?

    var schedule: AllowanceSchedule { AllowanceSchedule(minutes: minutes, days: days) }
}

extension AllowanceSchedule {
    /// "30 min a day", "30 min · 2 h weekends", "2 h weekends only",
    /// "15 min to 2 h a day", "Off". Short enough for one line in a row.
    var summary: String {
        if isOff { return String(localized: "Off") }
        if isUniform { return String(localized: "\(UnlockDuration.format(minutes: biggest)) a day") }
        if isWeekdaysAndWeekend {
            if days[0] == 0 { return String(localized: "\(UnlockDuration.format(minutes: days[5])) weekends only") }
            if days[5] == 0 { return String(localized: "\(UnlockDuration.format(minutes: days[0])) weekdays only") }
            return String(localized: "\(UnlockDuration.format(minutes: days[0])) · \(UnlockDuration.format(minutes: days[5])) weekends")
        }
        return smallest == 0
            ? String(localized: "up to \(UnlockDuration.format(minutes: biggest)) a day")
            : String(localized: "\(UnlockDuration.format(minutes: smallest)) to \(UnlockDuration.format(minutes: biggest)) a day")
    }
}

/// My key on its way from one keyholder to another (migration 0028). The lock
/// goes on meanwhile, and the keyholder has the key until someone new accepts.
struct KeySwitch: Codable, Identifiable, Equatable {
    enum Status: String, Codable {
        /// Asked, and not answered yet.
        case pending
        /// Someone new may be invited.
        case approved
        case denied, cancelled, expired, done
        /// They had their yes, and nobody accepted in 7 days (migration 0029).
        case ranOut = "ran_out"
        /// Added on the server after this build.
        case other

        init(from decoder: Decoder) throws {
            self = Status(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .other
        }
    }

    let id: UUID
    let status: Status
    /// "locked" when the locked person asked, "holder" when the key was handed back.
    let askedBy: String
    /// Started while nothing was locked: nobody had to agree, and the
    /// keyholder is told once the key has moved.
    let quiet: Bool
    let createdAt: Date
    /// A day to answer, then a week to find someone, whoever wanted the switch.
    /// At the end of a key that was handed back, the lock ends.
    let expiresAt: Date?
    let closedAt: Date?
    /// The invite sent for it, for as long as it can be used. Mine only.
    var invite: SwitchInvite? = nil

    var isHandedBack: Bool { askedBy == "holder" }

    func isPending(at now: Date) -> Bool { status == .pending && !isOver(at: now) }
    func isAgreed(at now: Date) -> Bool { status == .approved && !isOver(at: now) }
    private func isOver(at now: Date) -> Bool { expiresAt.map { $0 <= now } ?? false }

    /// What the home page of the locked person says about it.
    enum Note: Equatable { case waiting, agreed, handedBack, sent, refused, unanswered, ranOut, done }

    func note(isLocked: Bool, at now: Date) -> Note? {
        switch status {
        case .pending:
            guard isLocked else { return nil }
            return isPending(at: now) ? .waiting : .unanswered
        case .approved:
            guard isAgreed(at: now) else {
                // Not locked, another can start at once. Handed back, the lock is ending.
                return isLocked && !quiet && !isHandedBack ? .ranOut : nil
            }
            if let invite, invite.expiresAt > now { return .sent }
            if isHandedBack { return .handedBack }
            return quiet ? nil : .agreed
        case .denied: return isLocked ? .refused : nil
        case .expired: return isLocked ? .unanswered : nil
        case .ranOut: return isLocked ? .ranOut : nil
        case .done: return .done
        case .cancelled, .other: return nil
        }
    }
}

/// The invite that brings the next keyholder.
struct SwitchInvite: Codable, Equatable {
    let code: String
    let expiresAt: Date
}

/// One person whose key I hold.
struct HeldKey: Codable, Identifiable, Equatable {
    let key: Key
    let profile: Profile
    let block: Block?
    let streak: StreakState?
    let pendingRequest: UnlockRequest?
    /// A pending request to open up apps, separate from any request for time.
    let pendingAppChange: UnlockRequest?
    /// A pending request for a bigger daily allowance.
    let pendingAllowance: AllowanceRequest?
    let requestsThisWeek: Int
    /// When the focus time they're in now ends; nil when they aren't in one.
    var focusUntil: Date? = nil
    /// They asked to switch keyholders, or may do it now. Nil from older servers.
    var keySwitch: KeySwitch? = nil

    var id: UUID { key.id }

    /// They're locked, and the key could start looking for someone new: not
    /// while the lock is ending anyway, nor once it already does.
    func canHandBack(at now: Date) -> Bool {
        guard let block, block.isActive else { return false }
        return !block.isBreakingGlass && keySwitch?.isAgreed(at: now) != true
    }
}

/// Everything the home screen needs. Produced by the `me_snapshot()` RPC.
struct Snapshot: Codable, Equatable {
    let serverTime: Date
    let me: Profile
    let streak: StreakState
    let block: Block?
    let keyholder: Keyholder?
    let myPendingRequest: UnlockRequest?
    /// My latest app change for the current block, whatever its status.
    let myAppChange: UnlockRequest?
    /// My pending request for a bigger daily allowance.
    let myAllowanceRequest: AllowanceRequest?
    let held: [HeldKey]
    /// Whether locking is open to this account. Nil from servers that don't send it yet.
    let access: AccessState?
    /// When the focus time going on now ends, by the server's clock.
    var focusUntil: Date? = nil
    /// My switch to another keyholder: the one going on, or for a day how the
    /// last one ended. Nil from older servers.
    var mySwitch: KeySwitch? = nil
}

/// Keyholder Plus, as the server sees it (`me_snapshot().access`). Only
/// locking your own phone needs it; holding a key never does. RevenueCat
/// tells the server; the app never decides this itself.
struct AccessState: Codable, Equatable {
    /// Where access comes from.
    enum Source: String, Codable {
        case subscription, lifetime, grant, none
        init(from decoder: Decoder) throws {
            self = Source(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .none
        }
    }

    /// The entitlement's state with the store.
    enum Status: String, Codable {
        case trial, active, billingIssue = "billing_issue", expired, refunded, unknown
        init(from decoder: Decoder) throws {
            self = Status(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .unknown
        }
    }

    /// False while the server isn't asking for Keyholder Plus yet: everyone may lock.
    let enforced: Bool
    /// May lock, and make a lock stricter, right now.
    let hasAccess: Bool
    /// Keyholder Plus or free access is live (whether or not it is enforced).
    let active: Bool
    let source: Source
    /// Nil when there's nothing from the store to show (no purchase, or free access).
    let status: Status?
    let productId: String?
    let expiresAt: Date?
    let willRenew: Bool
    /// Where the store manages the subscription, when RevenueCat knows it.
    let managementUrl: String?

    init(enforced: Bool, hasAccess: Bool, active: Bool, source: Source, status: Status?,
         productId: String?, expiresAt: Date?, willRenew: Bool, managementUrl: String? = nil) {
        self.enforced = enforced
        self.hasAccess = hasAccess
        self.active = active
        self.source = source
        self.status = status
        self.productId = productId
        self.expiresAt = expiresAt
        self.willRenew = willRenew
        self.managementUrl = managementUrl
    }

    /// Lenient: a field the server doesn't send counts as nothing.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enforced = try c.decodeIfPresent(Bool.self, forKey: .enforced) ?? false
        hasAccess = try c.decodeIfPresent(Bool.self, forKey: .hasAccess) ?? true
        active = try c.decodeIfPresent(Bool.self, forKey: .active) ?? false
        source = try c.decodeIfPresent(Source.self, forKey: .source) ?? .none
        status = try c.decodeIfPresent(Status.self, forKey: .status)
        productId = try c.decodeIfPresent(String.self, forKey: .productId)
        expiresAt = try c.decodeIfPresent(Date.self, forKey: .expiresAt)
        willRenew = try c.decodeIfPresent(Bool.self, forKey: .willRenew) ?? false
        managementUrl = try c.decodeIfPresent(String.self, forKey: .managementUrl)
    }

    /// Whether this account may start a block.
    var canLock: Bool { !enforced || hasAccess }

    /// Paid for, through the store: a subscription or lifetime that is live.
    var hasPlus: Bool { active && (source == .subscription || source == .lifetime) }

    /// A subscription that will charge again: worth managing or cancelling.
    var isRenewingSubscription: Bool { source == .subscription && active && willRenew }

    /// Had Keyholder Plus, and it's over. The server only sends a status
    /// without a live grant, so any status here is a purchase that ended.
    var hasEnded: Bool { !active && status != nil }

    var management: URL? { managementUrl.flatMap(URL.init(string:)) }

    /// "Monthly", "Yearly", "Lifetime", from the product id.
    var planName: String {
        guard let id = productId?.lowercased() else { return String(localized: "Keyholder Plus") }
        if source == .lifetime || id.contains("lifetime") { return String(localized: "Lifetime") }
        if id.contains("annual") || id.contains("year") { return String(localized: "Yearly") }
        if id.contains("month") { return String(localized: "Monthly") }
        return String(localized: "Keyholder Plus")
    }

    /// "Free trial · ends 4 Dec", "Monthly · renews 4 Jan", "Lifetime", ...
    var summary: String {
        let date = expiresAt.map { $0.formatted(.dateTime.day().month(.abbreviated)) }
        if source == .grant {
            return date.map { String(localized: "Free access · until \($0)") } ?? String(localized: "Free access")
        }
        if source == .lifetime { return String(localized: "Lifetime") }
        if source == .subscription {
            switch status {
            case .trial:
                guard let date else { return String(localized: "Free trial") }
                return willRenew ? String(localized: "Free trial · ends \(date)") : String(localized: "Free trial · stops \(date)")
            case .billingIssue:
                return String(localized: "\(planName) · payment problem")
            default:
                guard let date else { return planName }
                return willRenew ? String(localized: "\(planName) · renews \(date)") : String(localized: "\(planName) · ends \(date)")
            }
        }
        switch status {
        case nil: return String(localized: "Not subscribed")
        case .refunded: return String(localized: "Refunded")
        default: return String(localized: "Ended")
        }
    }
}

/// A week under one key, for the key detail page. From `key_history()`.
struct KeyHistory: Decodable, Equatable {
    let requests: Int
    let given: Int
    let unlockedMinutes: Int
    let requestsList: [UnlockRequest]
    let blocks: [HistoryBlock]
    let lastBlock: HistoryBlock?
}

struct HistoryBlock: Decodable, Equatable {
    let startedAt: Date
    let endedAt: Date?
    let endedReason: BlockEndReason?
    let mode: String?
    let allowedCount: Int?
    let appCount: Int?
    let categoryCount: Int?
}

struct Device: Codable {
    let id: UUID
    let deviceSecret: String
    let apnsToken: String?
}

enum InviteMode: String, Codable, CaseIterable, Identifiable {
    case holdMine = "hold_mine"
    case iHoldYours = "i_hold_yours"
    case mutual

    var id: String { rawValue }

    var title: String {
        switch self {
        case .holdMine: return String(localized: "Hold my key")
        case .iHoldYours: return String(localized: "I'll hold your key")
        case .mutual: return String(localized: "Mutual pact")
        }
    }

    var detail: String {
        switch self {
        case .holdMine: return String(localized: "They can unlock you. They block nothing themselves.")
        case .iHoldYours: return String(localized: "You can unlock them. You block nothing yourself.")
        case .mutual: return String(localized: "You hold each other's keys.")
        }
    }
}

struct InvitePreview: Codable {
    let code: String
    let mode: InviteMode
    let inviterId: UUID
    let inviterName: String
    let usable: Bool
    /// The inviter is locked now: whoever accepts holds the key of a running
    /// lock. Nil from older servers.
    var alreadyLocked: Bool? = nil
}

/// Durations offered when asking for or granting time.
enum UnlockDuration: Hashable, Identifiable {
    case minutes(Int)
    case restOfDay
    /// Any length the person dials in, from 5 minutes to 24 hours.
    case custom(Int)

    static let minimumMinutes = 5
    static let maximumMinutes = 1440

    var id: String {
        switch self {
        case .minutes(let m): return "m\(m)"
        case .restOfDay: return "rest"
        case .custom(let m): return "c\(m)"
        }
    }

    static let presets: [UnlockDuration] = [.minutes(5), .minutes(15), .minutes(30), .minutes(60), .minutes(120)]

    var label: String {
        switch self {
        case .minutes(let m):
            if m >= 60 && m % 60 == 0 {
                return m >= 120 ? String(localized: "\(m / 60) hours") : String(localized: "\(m / 60) hour")
            }
            return Self.format(minutes: m)
        case .restOfDay: return String(localized: "Rest of today")
        case .custom(let m): return Self.format(minutes: m)
        }
    }

    /// A balance in seconds: "29 min", "1 h 5 min", or "under a minute".
    static func format(seconds: Int) -> String {
        seconds < 60 ? String(localized: "under a minute") : format(minutes: seconds / 60)
    }

    /// "45 min", "2 h", "1 h 20 min".
    static func format(minutes: Int) -> String {
        let h = minutes / 60, m = minutes % 60
        if h == 0 { return "\(m) min" }
        if m == 0 { return "\(h) h" }
        return "\(h) h \(m) min"
    }

    /// Minutes to send to the server, always within 5 minutes to 24 hours.
    func minutes(now: Date = Date()) -> Int {
        switch self {
        case .minutes(let m):
            return m
        case .custom(let m):
            return min(Self.maximumMinutes, max(Self.minimumMinutes, m))
        case .restOfDay:
            let midnight = Calendar.current.startOfDay(for: now.addingTimeInterval(86_400))
            let m = Int(midnight.timeIntervalSince(now) / 60)
            return min(Self.maximumMinutes, max(Self.minimumMinutes, m))
        }
    }
}
