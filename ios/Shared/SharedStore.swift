import Foundation
import FamilyControls
import DeviceActivity

/// App Group storage shared by the app and its extensions. Everything the
/// extensions need to act without the app running lives here.
enum SharedStore {
    private static var defaults: UserDefaults {
        UserDefaults(suiteName: SharedConfig.appGroupID) ?? .standard
    }

    private enum Key {
        static let selection = "selection"
        static let holderName = "holderName"
        static let blockID = "blockID"
        static let blockActive = "blockActive"
        static let unlockUntil = "unlockUntil"
        static let breakGlassEndsAt = "breakGlassEndsAt"
        static let deviceID = "deviceID"
        static let deviceSecret = "deviceSecret"
        static let pendingShieldRequestAt = "pendingShieldRequestAt"
        static let lastExtensionEvent = "lastExtensionEvent"
        static let blockMode = "blockMode"
        static let allowedSelection = "allowedSelection"
        static let pendingAppChange = "pendingAppChange"
        static let allowanceMinutes = "allowanceMinutes"
        static let allowanceDays = "allowanceDays"
        static let allowanceSelection = "allowanceSelection"
        static let allowanceExhaustedDay = "allowanceExhaustedDay"
        static let allowanceUsedDay = "allowanceUsedDay"
        static let allowanceUsedMinutes = "allowanceUsedMinutes"
        static let allowanceSetAt = "allowanceSetAt"
        static let denyAppRemoval = "denyAppRemoval"
        static let focusSchedule = "focusSchedule"
        static let blockedWebsites = "blockedWebsites"
    }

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

    /// The websites the current or next block blocks, in the order chosen.
    /// Kept between locks, like the apps.
    static var blockedWebsites: [BlockedWebsite] {
        get {
            guard let data = defaults.data(forKey: Key.blockedWebsites) else { return [] }
            return (try? JSONDecoder().decode([BlockedWebsite].self, from: data)) ?? []
        }
        set {
            if !newValue.isEmpty, let data = try? JSONEncoder().encode(newValue) {
                defaults.set(data, forKey: Key.blockedWebsites)
            } else {
                defaults.removeObject(forKey: Key.blockedWebsites)
            }
        }
    }

    /// How the current or next block shields apps. Defaults to everything-except.
    static var blockMode: BlockMode {
        get { savedBlockMode ?? .allExcept }
        set { defaults.set(newValue.rawValue, forKey: Key.blockMode) }
    }

    /// The mode saved at the last lock, or nil on a phone that has never locked.
    static var savedBlockMode: BlockMode? {
        defaults.string(forKey: Key.blockMode).flatMap(BlockMode.init(rawValue:))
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

    /// Minutes the current block allows today on `allowanceSelection`, as
    /// Screen Time is counting them. 0 = none today.
    static var allowanceMinutes: Int {
        get { defaults.integer(forKey: Key.allowanceMinutes) }
        set { defaults.set(newValue, forKey: Key.allowanceMinutes) }
    }

    /// The allowance for each day, Monday first, when the days differ. Empty
    /// when it's `allowanceMinutes` every day.
    static var allowanceDays: [Int]? {
        get {
            guard let days = defaults.array(forKey: Key.allowanceDays) as? [Int], days.count == 7 else { return nil }
            return days
        }
        set {
            if let newValue, newValue.count == 7 {
                defaults.set(newValue, forKey: Key.allowanceDays)
            } else {
                defaults.removeObject(forKey: Key.allowanceDays)
            }
        }
    }

    /// The whole week as this phone has it.
    static var allowanceSchedule: AllowanceSchedule {
        AllowanceSchedule(minutes: allowanceMinutes, days: allowanceDays)
    }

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
        }
    }

    /// Time given and not used yet, for the shield screen.
    static var creditSeconds: Int {
        get { defaults.integer(forKey: "creditSeconds") }
        set { defaults.set(newValue, forKey: "creditSeconds") }
    }

    // MARK: Given time counted by Screen Time (blocks of picked apps)

    /// The block the counts below belong to.
    static var creditBlockID: String? {
        get { defaults.string(forKey: "creditBlockID") }
        set { defaults.set(newValue, forKey: "creditBlockID") }
    }

    /// Seconds given in total for this block (used plus left), as last heard
    /// from the server. 0 for everything-except blocks, which use a clock.
    static var creditTotalSeconds: Int {
        get { defaults.integer(forKey: "creditTotalSeconds") }
        set { defaults.set(newValue, forKey: "creditTotalSeconds") }
    }

    /// Seconds of given time used, as counted on this phone. Only grows.
    static var creditUsedSeconds: Int {
        get { defaults.integer(forKey: "creditUsedSeconds") }
        set { defaults.set(newValue, forKey: "creditUsedSeconds") }
    }

    /// The used figure the server has accepted.
    static var creditReportedSeconds: Int {
        get { defaults.integer(forKey: "creditReportedSeconds") }
        set { defaults.set(newValue, forKey: "creditReportedSeconds") }
    }

    /// The total the running count was started for. nil when not counting.
    static var creditCountingTotal: Int? {
        get { defaults.object(forKey: "creditCountingTotal") as? Int }
        set { defaults.set(newValue, forKey: "creditCountingTotal") }
    }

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

    /// When given time ends: midnight where this phone is, on the day it was
    /// given (the server works it out). Nil from servers before that rule.
    static var creditExpiresAt: Date? {
        get { defaults.object(forKey: "creditExpiresAt") as? Date }
        set { defaults.set(newValue, forKey: "creditExpiresAt") }
    }

    /// Given time is over for the day. Judged by the trusted clock, so
    /// setting the phone's clock back doesn't bring it back.
    static var givenTimeExpired: Bool { GivenTime.expired(creditExpiresAt, now: trustedNow) }

    static var creditLeftSeconds: Int {
        GivenTime.left(total: creditTotalSeconds, used: creditUsedSeconds, expiresAt: creditExpiresAt, now: trustedNow)
    }

    /// Everything-except: time saved with Lock again, until it ends at midnight.
    static var savedCreditSeconds: Int { givenTimeExpired ? 0 : creditSeconds }

    /// True while given time is left and Screen Time is counting it: the
    /// blocked apps stay open.
    static var isOpenForGivenTime: Bool { creditLeftSeconds > 0 && creditCountingTotal != nil }

    static func noteCreditUsed(_ seconds: Int) {
        if seconds > creditUsedSeconds { creditUsedSeconds = seconds }
    }

    /// The used figure when given time last started from nothing. Used time
    /// only grows over the block's life, so this is what tells today's from
    /// earlier days'. Nil until first known.
    static var creditBarBaseUsed: Int? {
        get { defaults.object(forKey: "creditBarBaseUsed") as? Int }
        set { defaults.set(newValue, forKey: "creditBarBaseUsed") }
    }

    /// Takes new figures for given time from the server. If none was left
    /// before them, what arrives starts a new bar: it fills up to what was
    /// given and drains as it's used. Time given on top of some left adds to it.
    static func takeCreditFigures(_ apply: () -> Void) {
        let afresh = creditBarStartsAfresh
        apply()
        if afresh { startCreditBar() }
    }

    /// Read before taking new figures: nothing was left (or no bar yet).
    static var creditBarStartsAfresh: Bool { creditLeftSeconds == 0 || creditBarBaseUsed == nil }

    /// After taking new figures that start afresh: the bar counts from here.
    static func startCreditBar() { creditBarBaseUsed = creditUsedSeconds }

    /// The whole of the given-time bar, in seconds: what's left plus what was
    /// used of it.
    static var creditBarTotalSeconds: Int {
        GivenTime.barTotal(left: creditLeftSeconds, used: creditUsedSeconds, baseUsed: creditBarBaseUsed)
    }

    /// When this phone last applied an allowance change, in server time. A
    /// change on the server that is newer (from the keyholder) replaces it.
    static var allowanceSetAt: Date? {
        get { defaults.object(forKey: Key.allowanceSetAt) as? Date }
        set { defaults.set(newValue, forKey: Key.allowanceSetAt) }
    }

    /// The day ("2026-11-02") the allowance ran out. Tomorrow it's available again.
    static var allowanceExhaustedDay: String? {
        get { defaults.string(forKey: Key.allowanceExhaustedDay) }
        set { defaults.set(newValue, forKey: Key.allowanceExhaustedDay) }
    }

    /// How much of today's allowance is used, in minutes: every minute for
    /// allowances up to an hour, in a few minutes' steps above (UsageMarks).
    static var allowanceUsedToday: Int {
        defaults.string(forKey: Key.allowanceUsedDay) == today ? defaults.integer(forKey: Key.allowanceUsedMinutes) : 0
    }

    static func setAllowanceUsed(_ minutes: Int) {
        defaults.set(today, forKey: Key.allowanceUsedDay)
        defaults.set(minutes, forKey: Key.allowanceUsedMinutes)
    }

    /// The UsageMarks version the running allowance count was started with
    /// (0: before versions, every 5 minutes).
    static var allowanceMarksVersion: Int {
        get { defaults.integer(forKey: "allowanceMarksVersion") }
        set { defaults.set(newValue, forKey: "allowanceMarksVersion") }
    }

    /// True while today's allowance apps may be open. Not while the phone's
    /// date looks set by hand: Screen Time would start counting a new day.
    static var allowanceAvailableToday: Bool {
        guard allowanceMinutes > 0, allowanceExhaustedDay != today, !clockLooksMoved,
              let selection = allowanceSelection, !AppChangePlan.isEmpty(selection) else { return false }
        return true
    }

    /// Now, to tell which day it is: the phone's clock, unless it looks set by
    /// hand; then the server's time at the last contact plus the seconds
    /// counted since. Time zones are the phone's, so travelling works.
    static var trustedNow: Date { TrustedClock.now(wall: Date(), anchor: timeAnchor) }

    /// The phone's date or time looks set by hand (see TrustedClock.looksMoved).
    static var clockLooksMoved: Bool { TrustedClock.looksMoved(wall: Date(), anchor: timeAnchor) }

    /// Re-anchors the trusted clock from a server answer's `Date` header.
    static func noteServerTime(_ response: URLResponse?) {
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let date = TrustedClock.date(httpHeader: http.value(forHTTPHeaderField: "Date")) else { return }
        setTimeAnchor(serverNow: date)
    }

    static var today: String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: trustedNow)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    // MARK: Focus times

    /// The person's focus times, from the server. Kept when a block ends:
    /// they belong to the person and apply to every lock.
    static var focusSchedule: FocusSchedule {
        get {
            guard let data = defaults.data(forKey: Key.focusSchedule),
                  let schedule = try? JSONDecoder().decode(FocusSchedule.self, from: data) else { return .off }
            return schedule
        }
        set {
            if let data = try? JSONEncoder().encode(newValue) {
                defaults.set(data, forKey: Key.focusSchedule)
            }
        }
    }

    /// The focus time going on now, if any, by the trusted clock: setting the
    /// phone's clock forward doesn't end one early.
    static func currentFocus(at date: Date? = nil) -> DateInterval? {
        guard blockActive else { return nil }
        return focusSchedule.current(at: date ?? trustedNow)
    }

    static func inFocus(at date: Date? = nil) -> Bool { currentFocus(at: date) != nil }

    // MARK: Block state mirrored from the server

    static var holderName: String? {
        get { defaults.string(forKey: Key.holderName) }
        set { defaults.set(newValue, forKey: Key.holderName) }
    }

    static var blockID: String? {
        get { defaults.string(forKey: Key.blockID) }
        set { defaults.set(newValue, forKey: Key.blockID) }
    }

    static var blockActive: Bool {
        get { defaults.bool(forKey: Key.blockActive) }
        set { defaults.set(newValue, forKey: Key.blockActive) }
    }

    /// Chosen at Lock: no app can be deleted while locked. Apple's setting
    /// covers every app on the phone, so it is off unless asked for.
    static var denyAppRemoval: Bool {
        get { defaults.bool(forKey: Key.denyAppRemoval) }
        set { defaults.set(newValue, forKey: Key.denyAppRemoval) }
    }

    static var unlockUntil: Date? {
        get { defaults.object(forKey: Key.unlockUntil) as? Date }
        set { defaults.set(newValue, forKey: Key.unlockUntil) }
    }

    static var breakGlassEndsAt: Date? {
        get { defaults.object(forKey: Key.breakGlassEndsAt) as? Date }
        set { defaults.set(newValue, forKey: Key.breakGlassEndsAt) }
    }

    // MARK: Device identity for the extensions

    static var deviceID: String? {
        get { defaults.string(forKey: Key.deviceID) }
        set { defaults.set(newValue, forKey: Key.deviceID) }
    }

    /// Secret issued by register_device(). Lets extensions talk to the backend
    /// without a user session. Kept in the Keychain, shared with the
    /// extensions through the App Group; readable after the first unlock so
    /// the monitor can report while the phone is locked.
    static var deviceSecret: String? {
        get {
            if let secret = SharedKeychain.read(Key.deviceSecret) { return secret }
            // Stored by an earlier build in the App Group defaults: move it.
            guard let old = defaults.string(forKey: Key.deviceSecret) else { return nil }
            if SharedKeychain.write(old, for: Key.deviceSecret) { defaults.removeObject(forKey: Key.deviceSecret) }
            return old
        }
        set {
            if SharedKeychain.write(newValue, for: Key.deviceSecret) {
                defaults.removeObject(forKey: Key.deviceSecret)
            } else {
                // No Keychain (a misconfigured build): better stored than lost.
                defaults.set(newValue, forKey: Key.deviceSecret)
            }
        }
    }

    // MARK: Whose block this is

    /// The account the running block belongs to. Another account signing in
    /// on this phone must not lift it.
    static var blockOwnerID: String? {
        get { defaults.string(forKey: "blockOwnerID") }
        set { defaults.set(newValue, forKey: "blockOwnerID") }
    }

    /// True when a block is on that belongs to someone other than `userID`.
    static func isLockedByAnotherAccount(than userID: String?) -> Bool {
        guard blockActive, let owner = blockOwnerID, let userID else { return false }
        return owner.lowercased() != userID.lowercased()
    }

    // MARK: A clock that the Settings app can't move

    /// The server's time at the last refresh, with the device's continuous
    /// clock at that moment. The continuous clock keeps running through sleep
    /// and ignores changes to the date in Settings; it restarts on reboot.
    static func setTimeAnchor(serverNow: Date, continuous: TimeInterval = TrustedClock.continuousSeconds()) {
        defaults.set(serverNow.timeIntervalSince1970, forKey: "anchorServerTime")
        defaults.set(continuous, forKey: "anchorContinuous")
    }

    static var timeAnchor: TrustedClock.Anchor? {
        guard defaults.object(forKey: "anchorServerTime") != nil else { return nil }
        return TrustedClock.Anchor(serverTime: Date(timeIntervalSince1970: defaults.double(forKey: "anchorServerTime")),
                                   continuous: defaults.double(forKey: "anchorContinuous"))
    }

    // MARK: Shield UI state

    /// When the user tapped "Ask" on the shield. Used to show "Asked" instead of re-sending.
    static var pendingShieldRequestAt: Date? {
        get { defaults.object(forKey: Key.pendingShieldRequestAt) as? Date }
        set { defaults.set(newValue, forKey: Key.pendingShieldRequestAt) }
    }

    /// What the last button press on the locked-app page came to, shown on
    /// the page for a couple of minutes.
    static var shieldNotice: String? {
        get {
            guard let at = defaults.object(forKey: "shieldNoticeAt") as? Date,
                  Date().timeIntervalSince(at) < 120 else { return nil }
            return defaults.string(forKey: "shieldNotice")
        }
        set {
            defaults.set(newValue, forKey: "shieldNotice")
            defaults.set(newValue == nil ? nil : Date(), forKey: "shieldNoticeAt")
        }
    }

    /// Debug breadcrumb from the extensions, visible in Settings.
    static var lastExtensionEvent: String? {
        get { defaults.string(forKey: Key.lastExtensionEvent) }
        set { defaults.set(newValue, forKey: Key.lastExtensionEvent) }
    }

    static func note(_ event: String) {
        lastExtensionEvent = "\(ISO8601DateFormatter().string(from: Date())) \(event)"
    }

    /// When a one-off DeviceActivity window (unlock, Break Glass) is meant to end.
    static func scheduledEnd(for name: DeviceActivityName) -> Date? {
        defaults.object(forKey: "scheduledEnd.\(name.rawValue)") as? Date
    }

    static func setScheduledEnd(_ date: Date?, for name: DeviceActivityName) {
        defaults.set(date, forKey: "scheduledEnd.\(name.rawValue)")
    }

    /// When Keyholder last started each activity, to tell its echoes from a stop
    /// (`ScreenTimeRepair`). Kept after a block ends, so a late echo is still known.
    static var startedAt: [String: Date] {
        (defaults.dictionary(forKey: "activityStartedAt") as? [String: Double] ?? [:])
            .mapValues(Date.init(timeIntervalSince1970:))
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
            allowanceOn: allowanceMinutes > 0 && allowanceSelection.map { !AppChangePlan.isEmpty($0) } == true,
            allowanceUsedUp: allowanceExhaustedDay == today,
            allowanceTodayStartedAt: startedAt[DeviceActivityName.allowanceToday.rawValue],
            focusBoundaries: blockActive ? focusSchedule.boundaries : []
        )
    }

    static func clearBlockState() {
        blockID = nil
        blockActive = false
        blockOwnerID = nil
        unlockUntil = nil
        breakGlassEndsAt = nil
        pendingShieldRequestAt = nil
        shieldNotice = nil
        pendingAppChange = nil
        allowanceMinutes = 0
        allowanceDays = nil
        allowanceExhaustedDay = nil
        allowanceSetAt = nil
        creditSeconds = 0
        creditBlockID = nil
        creditTotalSeconds = 0
        creditUsedSeconds = 0
        creditReportedSeconds = 0
        creditBarBaseUsed = nil
        creditCountingTotal = nil
        creditCountedSelection = nil
        creditExpiresAt = nil
        denyAppRemoval = false
    }
}
