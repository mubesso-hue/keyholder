import SwiftUI
import StoreKit

/// The app once signed in: the home screen, the pages pushed on top of it,
/// and every sheet.
struct HomeView: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.skyLook) private var look

    var body: some View {
        NavigationStack(path: $state.path) {
            HomePage()
                .navigationDestination(for: AppState.Route.self) { route in
                    switch route {
                    case .keys: KeysView()
                    case .key(let keyID): KeyDetailView(keyID: keyID)
                    case .settings: SettingsView()
                    case .account: AccountView()
                    case .feedback: FeedbackView()
                    case .statistics: StatisticsView()
                    case .habitTest: HabitTestView()
                    case .habitAsk(let app): HabitAskView(app: app)
                    case .habitTime: HabitTimeView()
                    }
                }
        }
        .tint(Theme.accent)
        // Dark status bar text over a daytime sky. The pages keep their
        // controls dark themselves (`NightPage`); sheets stay night.
        .preferredColorScheme(look.isLightAtTop ? .light : .dark)
        // Above every page, below the sheets: the tour never covers a sheet.
        .overlay { TourOverlay() }
        .sheet(item: $state.sheet) { sheet in
            switch sheet {
            case .lock: LockFlowView()
            case .request: RequestUnlockSheet()
            case .breakGlass: BreakGlassView()
            case .invite: InviteView()
            case .accept(let code): AcceptInviteView(initialCode: code ?? "")
            case .decide(let held): DecideRequestSheet(held: held)
            case .editApps:
                let editor = state.appEditorStart()
                EditAppsView(mode: editor.mode, current: editor.current, start: editor.start)
            case .allowance:
                AllowanceSheet()
            case .focus:
                FocusTimesSheet()
            case .websites:
                WebsitesSheet()
            case .plus:
                // Renewing stops the wait on the server; the snapshot it brings closes this.
                PaywallSheet(onUnlocked: {})
            case .switchKeyholder:
                SwitchKeyholderView()
            case .switchInvite:
                SwitchKeyholderView(sending: true)
            }
        }
    }
}

/// Home: who holds your key, anything waiting for your answer, your allowance,
/// and the one thing you can do right now.
private struct HomePage: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var tour: TourController
    @Environment(\.requestReview) private var requestReview
    @AppStorage("askedForRating") private var askedForRating = false
    @Environment(\.skyLook) private var look
    /// The bear, the owl in its tree and the birds: everything that moves here.
    @StateObject private var scene = HomeScene()

    /// A week locked is the moment to ask for a rating: once, and only on a
    /// calm home screen. iOS decides whether the prompt actually shows.
    private var readyForRating: Bool {
        guard !askedForRating, !tour.isActive, !tour.firstRunPending, state.sheet == nil, state.path.isEmpty,
              let snapshot = state.snapshot, snapshot.block?.isActive == true else { return false }
        return snapshot.streak.currentSeconds(at: state.serverNow) >= 7 * 86_400
    }

    /// The tour starts on a quiet home screen: loaded, nothing open on top.
    private var readyForTour: Bool {
        tour.firstRunPending && state.snapshot != nil && state.sheet == nil && state.path.isEmpty
    }

    var body: some View {
        NightPage(showsBack: false, scene: scene) {
            if let snapshot = state.snapshot {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    HomeContent(snapshot: snapshot, now: context.date.addingTimeInterval(state.clockOffset),
                                scene: scene)
                }
            } else {
                ProgressView()
                    .tint(look.ink(top: 0.2, bottom: 0.3).muted.color)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 120)
            }
        }
        .task(id: readyForTour) {
            guard readyForTour else { return }
            try? await Task.sleep(nanoseconds: 900_000_000)
            guard !Task.isCancelled, readyForTour, let snapshot = state.snapshot else { return }
            tour.startFirstRun(snapshot: snapshot, showSubscription: snapshot.access?.enforced == true)
        }
        .task(id: readyForRating) {
            guard readyForRating else { return }
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled, readyForRating else { return }
            askedForRating = true
            requestReview()
        }
    }
}

private struct HomeContent: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(SceneMotion.choiceKey) private var sceneMotion = SceneMotion.Choice.followIPhone
    @AppStorage(SceneMotion.noteDismissedKey) private var sceneMotionNoteDismissed = false
    let snapshot: Snapshot
    let now: Date
    let scene: HomeScene
    @Environment(\.nightPageHeight) private var pageHeight

    /// On a short screen the tree's branches reach the words above the
    /// buttons, which are hard to read over them by day: there they sit on
    /// cards, like the requests.
    private var wordsOnCards: Bool { HomeScene.Layout.isShort(pageHeight: pageHeight) }

    private var holderName: String { snapshot.keyholder?.profile.displayName ?? String(localized: "your keyholder") }
    private var block: Block? { snapshot.block?.isActive == true ? snapshot.block : nil }
    /// Everything-except mode, while the clock the keyholder started is running.
    private var unlocked: Bool { block?.isTemporarilyUnlocked(at: now) ?? false }
    /// Picked apps: open while Screen Time counts the given time.
    private var counting: Bool {
        guard let block else { return false }
        return !unlocked && !block.isAllExcept && SharedStore.isOpenForGivenTime
    }
    /// A focus time going on: every blocked app stays shut until it ends,
    /// whatever time is left. Time keeps until then.
    private var focus: DateInterval? { block != nil ? state.currentFocus : nil }
    private var open: Bool { focus == nil && (unlocked || counting) }
    /// Picked apps: time from the keyholder that waits while today's allowance
    /// lasts. The allowance is spent first.
    private var givenTimeWaiting: Bool {
        guard let block, !block.isAllExcept, !open else { return false }
        return SharedStore.creditLeftSeconds >= 60 && SharedStore.allowanceAvailableToday
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            TitleText(title)
                .padding(.top, 44)
            Text(subline)
                .font(Theme.body)
                .foregroundStyle(.skyMuted)
                .fixedSize(horizontal: false, vertical: true)
                .followsSky()
                .padding(.top, 8)

            if state.lockedByAnotherAccount {
                note(String(localized: "This iPhone is locked under another Keyholder account. Its block stays on, whoever is signed in. Sign in with that account to manage it."),
                     color: .skyAllowance)
                    .padding(.top, 10)
            }

            if let block, !block.verified, state.checkInFailed {
                note(String(localized: "Your phone hasn't checked in for a while. \(holderName) sees your block as unverified."),
                     color: .skyAllowance)
                    .padding(.top, 10)
            }

            RequestCards(held: snapshot.held, now: now)
                .padding(.top, 28)

            if let keySwitch = snapshot.mySwitch, let note = switchNote, SwitchNote.isOnTop(note) {
                SwitchNote(keySwitch: keySwitch, note: note, holder: holderName, isLocked: block != nil, now: now)
                    .padding(.top, 12)
            }

            if state.shouldOfferNotifications {
                notificationsPanel
                    .padding(.top, 12)
            }
            if let ending = trialEnding {
                note(ending, color: .skyAllowance)
                    .padding(.top, 12)
            }
            if SceneMotion.offersNote(reduceMotion: reduceMotion, choice: sceneMotion,
                                      dismissed: sceneMotionNoteDismissed) {
                sceneMotionPanel
                    .padding(.top, 12)
            }

            if let block, let endsAt = block.breakGlassEndsAt {
                Group {
                    if block.endsForPlus {
                        plusEndedPanel(endsAt: endsAt)
                    } else {
                        emergencyPanel(endsAt: endsAt)
                    }
                }
                .padding(.top, 12)
            }

            // The open sky in the middle of the page, where the owl's branch is.
            OpenSkyMarker(scene: scene, top: true)
            Spacer(minLength: 28)
            OpenSkyMarker(scene: scene, top: false)

            if block != nil {
                allowanceStatus
                    .followsSky()
            }
            if let keySwitch = snapshot.mySwitch, let note = switchNote, !SwitchNote.isOnTop(note) {
                switchWords(SwitchNote(keySwitch: keySwitch, note: note, holder: holderName, isLocked: block != nil, now: now),
                            isCard: note == .waiting)
                    .padding(.top, wordsOnCards ? 12 : 24)
            }
            actions
                .followsSky()
                .tourAnchor(.homeAction)
                .padding(.top, wordsOnCards || switchWordsShown ? 12 : 24)
            footer
                .padding(.top, 20)
                .padding(.bottom, Self.footerBottomPadding)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private static let footerBottomPadding: CGFloat = 8

    // MARK: Title

    private var title: String {
        if block != nil {
            if focus != nil { return String(localized: "Time to *focus*") }
            return open ? String(localized: "Back in a *moment*") : String(localized: "Phone *down*\nLook *up*")
        }
        return snapshot.keyholder != nil ? String(localized: "Be here *now*") : String(localized: "Nobody holds\nyour key *yet*")
    }

    private var subline: String {
        guard let block else {
            return snapshot.keyholder != nil
                ? String(localized: "\(holderName) is ready to keep your key.")
                : String(localized: "Invite a friend, or enter their code.")
        }
        if let focus {
            // "Focus time until 12:00. Your blocked apps stay shut, and any time you have waits."
            return String(localized: "Focus time until \(focus.end.shortTime). Your blocked apps stay shut, and any time you have waits.")
        }
        if counting {
            // "18 min left until midnight. It only counts while you're in your blocked apps."
            return String(localized: "\(UnlockDuration.format(seconds: SharedStore.creditLeftSeconds)) left until midnight. It only counts while you're in your blocked apps.")
        }
        if unlocked, let until = block.unlockUntil {
            // "24 min left · locks at 15:42".
            let left = Int(max(0, until.timeIntervalSince(now)))
            return String(localized: "\(UnlockDuration.format(seconds: left)) left · locks at \(until.shortTime).")
        }
        return String(localized: "\(holderName) is keeping your key safe.")
    }

    // MARK: Notifications and trial

    /// Asked for where it makes sense: once there is someone to hear from.
    private var notificationsPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(snapshot.held.isEmpty
                 ? String(localized: "Hear when \(holderName) answers")
                 : String(localized: "Hear when someone asks you for time"))
                .font(Theme.sans(15, .semibold))
            Text("Keyholder only notifies you about requests, answers and your block. Nothing else.")
                .font(Theme.small)
                .foregroundStyle(.skyMuted)
                .fixedSize(horizontal: false, vertical: true)
            Button("Turn on notifications") { Task { await state.askForNotifications() } }
                .buttonStyle(SecondaryButtonStyle())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .panel()
    }

    /// Reduce Motion holds the scene still. Once, the choice to let it move in
    /// Keyholder only; Settings keeps the same choice afterwards.
    private var sceneMotionPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("The bear is keeping still for you")
                .font(Theme.sans(15, .semibold))
            Text("Reduce Motion is on, so the bear, the owl and the birds stay put. They can move in Keyholder alone. The rest of your iPhone stays as it is.")
                .font(Theme.small)
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            // Side by side where they fit (not in French on the smallest phones).
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 18) { sceneMotionButtons }
                VStack(alignment: .leading, spacing: 10) { sceneMotionButtons }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .panel()
    }

    @ViewBuilder
    private var sceneMotionButtons: some View {
        Button("Let them move") {
            scene.letMove()
            sceneMotion = .always
        }
        .buttonStyle(SecondaryButtonStyle())
        Button("Keep them still") { sceneMotionNoteDismissed = true }
            .buttonStyle(TextActionStyle(color: Theme.muted))
    }

    /// "Your free trial ends tomorrow…", from two days before the first charge.
    private var trialEnding: String? {
        guard let access = snapshot.access, access.enforced, access.source == .subscription,
              access.status == .trial, let ends = access.expiresAt else { return nil }
        let left = ends.timeIntervalSince(now)
        guard left > 0, left < 2 * 86_400 else { return nil }
        let when = left < 86_400 ? String(localized: "today") : String(localized: "tomorrow")
        if access.willRenew {
            return String(localized: "Your free trial ends \(when). Keyholder Plus starts then; manage it in Settings › Account.")
        }
        if let block {
            return String(localized: "Your free trial ends \(when). Without Keyholder Plus, your lock ends \(block.coolingOffHours) hours later.")
        }
        return String(localized: "Your free trial ends \(when). After that, locking again needs Keyholder Plus.")
    }

    // MARK: Switching keyholders

    /// How the switch to another keyholder is going, if there is one. Not
    /// during an emergency unlock, which ends it, nor on a phone locked for
    /// another account.
    private var switchNote: KeySwitch.Note? {
        guard snapshot.keyholder != nil, !state.lockedByAnotherAccount else { return nil }
        return snapshot.mySwitch?.note(isLocked: block != nil, at: now)
    }

    private var switchWordsShown: Bool { switchNote.map { !SwitchNote.isOnTop($0) } ?? false }

    /// Words alone sit on the sky, or on a card where the branches reach them,
    /// like the other notes. With a button they are always a card.
    @ViewBuilder
    private func switchWords(_ words: SwitchNote, isCard: Bool) -> some View {
        if isCard {
            words
        } else if wordsOnCards {
            words.panel(padding: 14)
        } else {
            words.followsSky()
        }
    }

    // MARK: Emergency unlock running

    private func emergencyPanel(endsAt: Date) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text("Emergency unlock in \(StreakState.format(max(0, endsAt.timeIntervalSince(now))))")
                    .font(Theme.sans(15, .semibold))
                    .monospacedDigit()
                Spacer()
                Button("Cancel") { Task { await state.cancelBreakGlass() } }
                    .buttonStyle(TextActionStyle(weight: .semibold))
                    .disabled(state.busy)
            }
            Text("Your streak resets when it completes. Cancel any time before \(endsAt.shortDateTime) to keep it.")
                .font(Theme.small)
                .foregroundStyle(.skyMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .panel()
    }

    // MARK: Keyholder Plus ended during the lock

    private func plusEndedPanel(endsAt: Date) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text("Lock ends in \(StreakState.format(max(0, endsAt.timeIntervalSince(now))))")
                    .font(Theme.sans(15, .semibold))
                    .monospacedDigit()
                Spacer()
                Button("Renew") { state.sheet = .plus }
                    .buttonStyle(TextActionStyle(weight: .semibold))
                    .disabled(state.busy)
            }
            Text("Your Keyholder Plus has ended. Renew it before \(endsAt.shortDateTime) to keep your lock and your streak.")
                .font(Theme.small)
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .panel()
    }

    // MARK: Allowance

    /// The allowance bar, given time waiting behind it, and any request
    /// waiting. On an everything-except block, a prompt to choose its apps.
    @ViewBuilder
    private var allowanceStatus: some View {
        let today = allowanceToday
        let total = today.total
        let hasApps = today.hasApps
        let hasAllowance = total > 0 && hasApps
        let given = givenTimeBar
        let words = VStack(alignment: .leading, spacing: 10) {
            // The allowance while it lasts (and while it's paused by a moved
            // clock); after it, or without one, the time the keyholder gave.
            if hasAllowance && (today.available || SharedStore.clockLooksMoved || given == nil) {
                // Opens the page where it's changed.
                Button { state.sheet = .allowance } label: {
                    AllowanceBar(total: total, used: today.used,
                                 available: today.available,
                                 clockMoved: SharedStore.clockLooksMoved,
                                 opens: true)
                        .contentShape(Rectangle().inset(by: -10))
                }
                .buttonStyle(.plain)
                .accessibilityHint("Opens your daily allowance")
                .tourAnchor(.allowance)
                if givenTimeWaiting {
                    line(String(localized: "Plus \(UnlockDuration.format(seconds: SharedStore.creditLeftSeconds)) from \(holderName), for when today's allowance is used up."))
                }
            } else if let given {
                GivenTimeBar(left: given.left, total: given.total, holder: holderName)
                    .tourAnchor(.allowance)
                if hasAllowance {
                    line(String(localized: "Today's allowance is used up. It's back at midnight."))
                }
            } else if total > 0 {
                Button {
                    state.sheet = .allowance
                } label: {
                    Text("\(holderName) gave you \(UnlockDuration.format(minutes: total)) a day. Choose its apps ›")
                        .multilineTextAlignment(.leading)
                }
                .buttonStyle(TextActionStyle(color: Theme.allowance, size: 14))
            }
            if let asked = snapshot.myAllowanceRequest {
                line(String(localized: "Asked \(holderName) for \(asked.schedule.summary.lowercasedFirst). Waiting…"))
            }
        }
        if !wordsOnCards {
            words
        } else if total > 0 || given != nil || snapshot.myAllowanceRequest != nil {
            words.panel(padding: 14)
        }
    }

    /// Given time on a block of picked apps, for its bar: seconds left and
    /// the bar's whole. Nil under a minute, and on everything-except blocks,
    /// where given time is a clock shown above.
    private var givenTimeBar: (left: Int, total: Int)? {
        guard let block, !block.isAllExcept else { return nil }
        let left = SharedStore.creditLeftSeconds
        guard left >= 60 else { return nil }
        return (left, max(left, SharedStore.creditBarTotalSeconds))
    }

    /// Today's allowance as Screen Time counts it on this phone.
    private var allowanceToday: (total: Int, used: Int, available: Bool, hasApps: Bool) {
        #if DEBUG
        // App Store screenshots: the simulator has no apps picked.
        if let shot = state.storeShot?.allowance { return (shot.total, shot.used, true, true) }
        #endif
        return (SharedStore.allowanceMinutes, SharedStore.allowanceUsedToday, SharedStore.allowanceAvailableToday,
                !AppChangePlan.isEmpty(MonitorScheduler.allowanceApps()))
    }

    // MARK: Actions

    @ViewBuilder
    private var actions: some View {
        if let block {
            lockedActions(block)
        } else if snapshot.keyholder != nil {
            VStack(alignment: .leading, spacing: 10) {
                if snapshot.streak.isOnGrace, let graceUntil = snapshot.streak.graceUntil {
                    note(String(localized: "Streak paused at \(StreakState.format(snapshot.streak.currentSeconds(at: now))). Lock before \(graceUntil.shortDateTime) to keep it."),
                         color: .skyAllowance)
                } else {
                    note(String(localized: "Once locked, only \(holderName) can give you time."))
                }
                if state.needsPlus && snapshot.access?.hasEnded == true {
                    note(String(localized: "Your Keyholder Plus has ended. Locking again needs it."), color: .skyAllowance)
                }
                Button("Lock my apps") { state.startLocking() }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(state.lockedByAnotherAccount)
            }
        } else {
            VStack(alignment: .leading, spacing: 10) {
                if snapshot.streak.isOnGrace, let graceUntil = snapshot.streak.graceUntil {
                    note(String(localized: "Streak paused at \(StreakState.format(snapshot.streak.currentSeconds(at: now))). Find a keyholder and lock before \(graceUntil.shortDateTime) to keep it."),
                         color: .skyAllowance)
                } else {
                    note(String(localized: "You can't lock until someone can unlock you."))
                }
                Button("Invite someone") { state.sheet = .invite }
                    .buttonStyle(PrimaryButtonStyle())
                Button("Enter a code") { state.sheet = .accept(code: nil) }
                    .buttonStyle(SecondaryButtonStyle(fullWidth: true, onSky: true))
            }
        }
    }

    /// Everything-except, while the clock runs: Lock again. Otherwise use time
    /// saved earlier, or ask for time (or more).
    private func lockedActions(_ block: Block) -> some View {
        let lockAgain = unlocked && block.isAllExcept
        let useSaved = !unlocked && block.isAllExcept && block.credit > 0
        return VStack(alignment: .leading, spacing: 10) {
            if lockAgain {
                Button("Lock again now") { Task { await state.stopCredit() } }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(state.busy)
                // Under the button, clear of the branches: never on a card.
                line(String(localized: "What's left stays yours until midnight."))
                    .followsSky()
            } else if useSaved {
                // Time saved with Lock again. New time starts on its own.
                Button("Use my time · \(UnlockDuration.format(seconds: block.credit))") {
                    Task { await state.useCredit() }
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(state.busy || focus != nil)
            }

            if unlocked {
                EmptyView()
            } else if let pending = snapshot.myPendingRequest {
                note(pending.requestedMinutes.map { String(localized: "Asked \(holderName) for \(UnlockDuration.format(minutes: $0)). Waiting…") }
                     ?? String(localized: "Asked \(holderName). Waiting…"), color: .skyAllowance)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .center)
            } else {
                // Only from the person who holds the key now: it may have moved since.
                if let request = state.latestTimeRequest, request.blockId == block.id,
                   request.holderId == snapshot.keyholder?.profile.id, request.isRefused(onTheDayOf: now) {
                    refusalNote
                }
                if useSaved || counting || givenTimeWaiting {
                    Button { state.sheet = .request } label: {
                        NameLabel(String(localized: "Ask \(holderName) for more"), short: String(localized: "Ask for more time"))
                    }
                        .buttonStyle(SecondaryButtonStyle(fullWidth: true, onSky: true))
                        .disabled(state.busy)
                } else {
                    Button { state.sheet = .request } label: {
                        NameLabel(String(localized: "Ask \(holderName) for a little time"),
                                  short: String(localized: "Ask for a little time"))
                    }
                        .buttonStyle(PrimaryButtonStyle())
                        .disabled(state.busy)
                }
            }

            if state.pendingAppChange != nil, let change = snapshot.myAppChange?.change {
                note(String(localized: "Waiting for \(holderName) to OK your app change: \(change.request)."))
            }
        }
    }

    /// The keyholder's no, above the button to ask again, until midnight or
    /// until something is asked or given. The apps aren't called locked while
    /// there is still time to use in them.
    @ViewBuilder
    private var refusalNote: some View {
        let today = allowanceToday
        let timeLeft = focus == nil && (open || givenTimeWaiting || (today.total > 0 && today.hasApps && today.available))
        let words = VStack(alignment: .leading, spacing: 2) {
            Text("\(holderName) said no this time")
                .font(Theme.sans(14, .semibold))
                .foregroundStyle(.skyText)
            line(timeLeft ? String(localized: "You can ask again.")
                 : String(localized: "Your apps stay locked. You can ask again."))
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
        if wordsOnCards {
            words.panel(padding: 14)
        } else {
            words.followsSky()
        }
    }

    // MARK: Footer

    private var footer: some View {
        HStack(alignment: .bottom, spacing: 0) {
            // The bear, with the rest of the row's width to walk in. The page's
            // own padding and the footer's are what is left below him.
            BearStage(scene: scene, bottomGap: NightPageSpace.bottomPadding + Self.footerBottomPadding)
            VStack(alignment: .trailing, spacing: 0) {
                if !snapshot.held.isEmpty {
                    Button {
                        state.path = [.keys]
                    } label: {
                        HStack(spacing: 6) {
                            SkyPixelArt(.key, scale: 2, tone: .text)
                            Text(snapshot.held.count == 1 ? String(localized: "1 key in your hand") : String(localized: "\(snapshot.held.count) keys in your hand"))
                                .font(Theme.sans(14, .semibold))
                                .foregroundStyle(.skyText)
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                if block != nil || snapshot.streak.bestSeconds > 0 {
                    // How it's going, in one line; the statistics page has the rest.
                    Button { state.path.append(.statistics) } label: {
                        statusLine
                            // Room for a finger, without moving anything.
                            .padding(.vertical, 10)
                            .padding(.leading, 14)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(.vertical, -10)
                    .padding(.leading, -14)
                    .accessibilityHint("Opens your statistics")
                }
                if let block, block.breakGlassEndsAt == nil, !open {
                    // The way out stays in plain sight; the countdown panel replaces it once started.
                    Button {
                        state.sheet = .breakGlass
                    } label: {
                        SkyEmergencyMark(scale: 2)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(state.busy)
                    .padding(.trailing, -8)
                    .accessibilityLabel("Emergency unlock")
                    .tourAnchor(.emergency)
                }
            }
            .followsSky()
            .padding(.bottom, 14)
            .padding(.leading, 12)
            // The words come first; the bear walks in whatever is left.
            .layoutPriority(1)
        }
    }

    /// "Locked 24d 11h", "Open 3h 05m", or the record while not locked.
    @ViewBuilder
    private var statusLine: some View {
        if block != nil {
            let seconds = snapshot.streak.currentSeconds(at: now)
            let label = open ? (snapshot.streak.isPaused(at: now) ? String(localized: "Paused") : String(localized: "Open")) : String(localized: "Locked")
            HStack(spacing: 6) {
                SkyPixelArt(.lock, scale: 1.5)
                Text(label).font(Theme.small).foregroundStyle(.skyMuted)
                Text(StreakState.format(seconds))
                    .font(Theme.sans(13, .semibold))
                    .monospacedDigit()
            }
            .accessibilityElement(children: .combine)
        } else if snapshot.streak.bestSeconds > 0 {
            HStack(spacing: 6) {
                Text("Record").font(Theme.small).foregroundStyle(.skyMuted)
                Text(StreakState.format(max(snapshot.streak.bestSeconds, snapshot.streak.currentSeconds(at: now))))
                    .font(Theme.sans(13, .semibold))
                    .monospacedDigit()
            }
            .accessibilityElement(children: .combine)
        }
    }

    // MARK: Pieces

    /// A line of type on the sky, in the ink of the sky behind it. On a short
    /// screen it sits on a card.
    @ViewBuilder
    private func note(_ text: String, color: SkyInkStyle = .skyMuted) -> some View {
        if wordsOnCards {
            line(text, color: color)
                .panel(padding: 14)
        } else {
            line(text, color: color)
                .followsSky()
        }
    }

    private func line(_ text: String, color: SkyInkStyle = .skyMuted) -> some View {
        Text(text)
            .font(Theme.label)
            .foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
    }
}
