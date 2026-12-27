#if DEBUG
import Foundation

/// App Store screenshots, in Debug builds only. Launched with
/// `-StoreShot home` (or another scene below), the app shows made-up people at
/// 9:41 instead of an account: no sign-in, no network, nothing saved to a
/// server. `scripts/store_screenshots.sh` runs the store's scenes in the
/// simulator, each at its own time of day:
///
///     -StoreTime 16:41        another time than 9:41
///     -StoreSky afternoon     that sky (a `SkyMode`), wherever the sun is
struct StoreShot {
    enum Scene: String, CaseIterable {
        /// Locked, with Alex asking for time and today's allowance.
        case home
        /// Answering Alex.
        case decide
        /// Asking Sam for time.
        case request
        /// Choosing focus times.
        case focus
        /// Home during a focus time.
        case focusHome
        /// Alex's page: their streak and their week.
        case key
        /// The store's own: locked, nobody asking, no allowance to explain yet.
        case locked
        /// The same, just after asking Sam for 30 minutes.
        case asked
        /// The other side: Alex asks for 30 minutes. Alex holds this phone's key too.
        case answer
        /// Locked with today's allowance, nobody asking.
        case daily
        /// Alex's page when each holds the other's key.
        case pact
        /// The Keyholder Plus paywall, with sample plans at the US launch prices and
        /// the free week. Not a store screenshot: it's the review screenshot for
        /// the in-app purchases (App Store Connect › each purchase › Review Information).
        case paywall
        /// Blocked websites, while locked. Not a store screenshot: the UI
        /// tests open it (WebsitesUITests), as the simulator has no Screen
        /// Time access and Settings hides the row without it.
        case websites
    }

    let scene: Scene
    /// The sky to hold, with `-StoreSky`.
    let sky = UserDefaults.standard.string(forKey: "StoreSky").flatMap(SkyMode.init(rawValue:))
    /// 9:41 today unless `-StoreTime` says otherwise: the time in the status
    /// bar. The app's clock runs from it.
    let now: Date
    let snapshot: Snapshot
    /// Today's allowance on the home screen: minutes a day, minutes used.
    let allowance: (total: Int, used: Int)?
    /// The focus time going on, for `focusHome`.
    let focus: DateInterval?
    let focusSchedule: FocusSchedule
    let history: KeyHistory
    /// Jordan's own time, for the statistics page: ten weeks of it.
    let usage: UsageHistory

    static let current: StoreShot? = UserDefaults.standard.string(forKey: "StoreShot")
        .flatMap(Scene.init(rawValue:))
        .map(StoreShot.init(scene:))

    /// What opens on top of the home screen.
    var sheet: AppState.Sheet? {
        switch scene {
        case .decide: return snapshot.held.first.map { .decide($0) }
        case .request: return .request
        case .focus: return .focus
        case .paywall: return .plus
        case .websites: return .websites
        case .home, .focusHome, .key, .locked, .asked, .answer, .daily, .pact: return nil
        }
    }

    var path: [AppState.Route] {
        guard scene == .key || scene == .pact, let alex = snapshot.held.first else { return [] }
        return [.keys, .key(alex.id)]
    }

    // MARK: The story

    private static let me = UUID(uuidString: "5A000000-0000-4000-8000-000000000001")!
    private static let sam = UUID(uuidString: "5A000000-0000-4000-8000-000000000002")!
    private static let alex = UUID(uuidString: "5A000000-0000-4000-8000-000000000003")!
    private static let myBlock = UUID(uuidString: "5A000000-0000-4000-8000-000000000011")!
    private static let alexBlock = UUID(uuidString: "5A000000-0000-4000-8000-000000000012")!

    init(scene: Scene) {
        self.scene = scene
        let calendar = Calendar.current
        let clock = (UserDefaults.standard.string(forKey: "StoreTime") ?? "9:41").split(separator: ":").compactMap { Int($0) }
        let (hour, minute) = clock.count == 2 ? (clock[0], clock[1]) : (9, 41)
        let now = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: Date()) ?? Date()
        self.now = now
        func ago(days: Double = 0, hours: Double = 0, minutes: Double = 0) -> Date {
            now.addingTimeInterval(-(days * 86_400 + hours * 3_600 + minutes * 60))
        }
        /// A daytime moment some days back: shown on Alex's page.
        func on(daysAgo: Int, _ hour: Int, _ minute: Int) -> Date {
            let day = calendar.date(byAdding: .day, value: -daysAgo, to: now) ?? now
            return calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day) ?? day
        }

        let morning = FocusSchedule.Moment.morning.window
        let evening = FocusSchedule.Moment.evening.window
        let deepWork = FocusWindow(days: FocusWindow.weekdays, start: 14 * 60, end: 16 * 60 + 30)
        // After noon the focus time going on is the afternoon's.
        let isAfternoon = hour >= 13
        let schedule = isAfternoon
            ? FocusSchedule(on: true, windows: [FocusSchedule.Moment.afternoon.window, FocusSchedule.Moment.night.window])
            : FocusSchedule(on: true, windows: [morning, evening, deepWork])
        focusSchedule = scene == .focus || scene == .focusHome ? schedule : .off
        focus = scene == .focusHome
            ? DateInterval(start: calendar.date(bySettingHour: isAfternoon ? 13 : 8, minute: 0, second: 0, of: now) ?? now,
                           end: calendar.date(bySettingHour: isAfternoon ? 18 : 12, minute: 0, second: 0, of: now) ?? now)
            : nil
        allowance = scene == .locked || scene == .asked || scene == .answer ? nil : (total: 45, used: 15)

        let meProfile = Profile(id: Self.me, displayName: "Jordan",
                                createdAt: ago(days: 40),
                                focusOn: focusSchedule.on, focusWindows: focusSchedule.windows,
                                focusTz: TimeZone.current.identifier)
        let samProfile = Profile(id: Self.sam, displayName: "Sam")
        let alexProfile = Profile(id: Self.alex, displayName: "Alex")

        // In these two, Alex holds this phone's key as well: a pact.
        let inPact = scene == .answer || scene == .pact
        let myHolder = inPact ? alexProfile : samProfile
        let myKey = Key(id: UUID(uuidString: "5A000000-0000-4000-8000-000000000021")!, holderId: myHolder.id,
                        lockedId: Self.me, status: .active, createdAt: ago(days: 30), endedAt: nil, endedReason: nil)
        let alexKey = Key(id: UUID(uuidString: "5A000000-0000-4000-8000-000000000022")!, holderId: Self.me,
                          lockedId: Self.alex, status: .active, createdAt: ago(days: 21), endedAt: nil, endedReason: nil)

        let block = Block(id: Self.myBlock, userId: Self.me, keyId: myKey.id, status: .active, coolingOffHours: 24,
                          appCount: 6, categoryCount: 1, startedAt: on(daysAgo: 12, 20, 15),
                          endedAt: nil, endedReason: nil, unlockUntil: nil, breakGlassStartedAt: nil,
                          breakGlassEndsAt: nil, lastHeartbeatAt: ago(minutes: 4), verified: true,
                          mode: BlockMode.selected.rawValue, allowedCount: nil, allowanceMinutes: 45,
                          allowanceDays: nil, allowanceSetAt: ago(days: 12), creditSeconds: nil, creditUsedSeconds: nil)
        let alexBlockRow = Block(id: Self.alexBlock, userId: Self.alex, keyId: alexKey.id, status: .active,
                                 coolingOffHours: 48, appCount: 4, categoryCount: 2,
                                 startedAt: on(daysAgo: 5, 21, 30), endedAt: nil, endedReason: nil, unlockUntil: nil,
                                 breakGlassStartedAt: nil, breakGlassEndsAt: nil, lastHeartbeatAt: ago(minutes: 2),
                                 verified: true, mode: BlockMode.selected.rawValue, allowedCount: nil,
                                 allowanceMinutes: 30, allowanceDays: nil, allowanceSetAt: ago(days: 5),
                                 creditSeconds: nil, creditUsedSeconds: nil)

        // Alex asks on home, in the answer sheet and in the store's answer scene only.
        let asking = scene == .home || scene == .decide || scene == .answer
        let alexRequest = UnlockRequest(id: UUID(uuidString: "5A000000-0000-4000-8000-000000000031")!,
                                        blockId: Self.alexBlock, requesterId: Self.alex, holderId: Self.me,
                                        requestedMinutes: scene == .answer ? 30 : 20,
                                        status: .pending, decision: nil, approvedMinutes: nil,
                                        unlockUntil: nil, createdAt: ago(minutes: 2), decidedAt: nil,
                                        kind: .time, change: nil)
        let myRequest = UnlockRequest(id: UUID(uuidString: "5A000000-0000-4000-8000-000000000032")!,
                                      blockId: Self.myBlock, requesterId: Self.me, holderId: myHolder.id,
                                      requestedMinutes: 30, status: .pending, decision: nil, approvedMinutes: nil,
                                      unlockUntil: nil, createdAt: ago(minutes: 1), decidedAt: nil,
                                      kind: .time, change: nil)

        let myStreak = StreakState(startedAt: block.startedAt, pausedSeconds: 3_600, pauseStartedAt: nil,
                                   pauseUntil: nil, bestSeconds: 12 * 86_400, graceUntil: nil)
        let alexStreak = StreakState(startedAt: alexBlockRow.startedAt, pausedSeconds: 1_800, pauseStartedAt: nil,
                                     pauseUntil: nil, bestSeconds: 9 * 86_400, graceUntil: nil)

        let held = HeldKey(key: alexKey, profile: alexProfile, block: alexBlockRow, streak: alexStreak,
                           pendingRequest: asking ? alexRequest : nil, pendingAppChange: nil, pendingAllowance: nil,
                           requestsThisWeek: 2)

        snapshot = Snapshot(serverTime: now, me: meProfile, streak: myStreak, block: block,
                            keyholder: Keyholder(key: myKey, profile: myHolder),
                            myPendingRequest: scene == .asked ? myRequest : nil, myAppChange: nil, myAllowanceRequest: nil, held: [held],
                            access: AccessState(enforced: true, hasAccess: true, active: true, source: .subscription,
                                                status: .active, productId: "keyholder.plus.annual.a",
                                                expiresAt: now.addingTimeInterval(300 * 86_400), willRenew: true),
                            focusUntil: focus?.end)

        // Alex's week: asked three times, given twice.
        func answered(_ n: Int, asked: Date, minutes: Int, given: Bool) -> UnlockRequest {
            return UnlockRequest(id: UUID(uuidString: "5A000000-0000-4000-8000-00000000004\(n)")!,
                                 blockId: Self.alexBlock, requesterId: Self.alex, holderId: Self.me,
                                 requestedMinutes: minutes, status: given ? .approved : .denied,
                                 decision: given ? .approvedTimed : .denied, approvedMinutes: given ? minutes : nil,
                                 unlockUntil: given ? asked.addingTimeInterval(Double(minutes) * 60 + 120) : nil,
                                 createdAt: asked, decidedAt: asked.addingTimeInterval(120), kind: .time, change: nil)
        }
        history = KeyHistory(requests: 3, given: 2, unlockedMinutes: 45,
                             requestsList: [answered(1, asked: on(daysAgo: 1, 18, 20), minutes: 15, given: true),
                                            answered(2, asked: on(daysAgo: 2, 21, 5), minutes: 60, given: false),
                                            answered(3, asked: on(daysAgo: 4, 13, 10), minutes: 30, given: true)],
                             blocks: [HistoryBlock(startedAt: alexBlockRow.startedAt, endedAt: nil, endedReason: nil,
                                                   mode: alexBlockRow.mode, allowedCount: nil,
                                                   appCount: alexBlockRow.appCount,
                                                   categoryCount: alexBlockRow.categoryCount)],
                             lastBlock: nil)
        usage = Self.usage(now: now, holder: Self.sam, calendar: calendar)
    }

    /// 45 minutes a day, asking Sam for more now and then: a little less this
    /// month than the one before.
    private static func usage(now: Date, holder: UUID, calendar: Calendar) -> UsageHistory {
        var usage = UsageHistory()
        let today = calendar.startOfDay(for: now)
        func moment(_ daysAgo: Int, _ minute: Int) -> Date {
            let day = calendar.date(byAdding: .day, value: -daysAgo, to: today) ?? today
            return calendar.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: day) ?? day
        }
        usage.locks = [.init(start: moment(70, 600), end: nil)]
        usage.allowanceSince = AllowanceLog.key(moment(70, 600))
        let evenings = [45, 30, 45, 20, 35, 45, 40, 45, 25, 45, 30]
        for ago in 0...70 {
            var day = AllowanceDay()
            let older = ago > 30 ? 5 : 0
            let evening = min(45, evenings[ago % evenings.count] + older)
            day.note(used: 5, at: 8 * 60 + 10)
            day.note(used: ago == 0 ? 15 : 20, at: 9 * 60 + 5)
            if ago > 0 {
                day.note(used: evening, at: 12 * 60 + 40)
                if evening == 45 { day.ranOut(at: 12 * 60 + 40) }
                // Sam's time comes after the allowance.
                if evening == 45, ago % 3 != 0 {
                    for (minute, minutes) in [(13 * 60 + 5, 20), (21 * 60 + 30, ago % 2 == 0 ? 10 : 25)] {
                        usage.asks.append(.init(at: moment(ago, minute), answeredAt: moment(ago, minute + 2), holderID: holder,
                                                asked: minutes + 10, given: minutes, answer: .yes))
                        usage.uses.append(.init(interval: DateInterval(start: moment(ago, minute + 4), duration: Double(minutes) * 60),
                                                seconds: Double(minutes) * 60))
                    }
                } else if evening == 45 {
                    usage.asks.append(.init(at: moment(ago, 18 * 60 + 15), answeredAt: moment(ago, 18 * 60 + 20), holderID: holder,
                                            asked: 60, given: nil, answer: .no))
                }
            }
            usage.allowance[AllowanceLog.key(moment(ago, 600))] = day
        }
        return usage
    }

    /// The whole phone's screen time, an hour at a time: the simulator has none.
    /// Four times as much with `-PageHeavy`.
    static func screenTime(now: Date) -> [ScreenTimeFigures.Piece] {
        let calendar = StatsPeriod.calendar
        let today = calendar.startOfDay(for: now)
        return (0...70).flatMap { ago -> [ScreenTimeFigures.Piece] in
            let day = calendar.date(byAdding: .day, value: -ago, to: today) ?? today
            return (8..<23).compactMap { hour in
                guard let start = calendar.date(bySettingHour: hour, minute: 0, second: 0, of: day), start < now else { return nil }
                let minutes = 8 + (ago * 5 + hour) % 7 + (ago > 6 ? 2 : 0)
                return .init(interval: DateInterval(start: start, duration: 3_600),
                             seconds: Double(PageCheck.heavy ? min(minutes * 4, 60) : minutes) * 60)
            }
        }
    }
}
#endif
