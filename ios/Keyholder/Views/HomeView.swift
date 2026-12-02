import SwiftUI

/// Main screen. Full-bleed landscape, one big Lock, everything else steps back.
struct HomeView: View {
    @EnvironmentObject private var state: AppState
    @State private var renameTarget: Profile?
    /// Keys opened from the home screen, by key id.
    @State private var path: [UUID] = []

    var body: some View {
        NavigationStack(path: $path) {
            ZStack {
                LandscapeBackground()

                ScrollView {
                    VStack(spacing: 0) {
                        header

                        if let snapshot = state.snapshot {
                            HeroView(snapshot: snapshot, compact: !snapshot.held.isEmpty)
                                .frame(maxWidth: .infinity)
                                .padding(.top, 18)

                            // The plan ended while a lock is running. Said once, plainly.
                            if snapshot.entitlement?.hasLapsed == true, snapshot.block?.isActive == true {
                                PlanEndedCard(holder: snapshot.keyholder?.profile.displayName ?? "your keyholder")
                                    .padding(.top, 22)
                            }

                            if !snapshot.held.isEmpty {
                                VStack(alignment: .leading, spacing: 10) {
                                    TrackedLabel(text: "KEYS YOU HOLD")
                                    ForEach(snapshot.held) { held in
                                        HeldKeyRow(held: held,
                                                   onRename: { renameTarget = held.profile },
                                                   onOpen: { path = [held.id] })
                                    }
                                }
                                .padding(.top, 22)
                            }

                            if let card = snapshot.pactCta {
                                PactCardView(friend: card.friend.displayName)
                                    .padding(.top, 22)
                            }

                            // With no keyholder the hero already shows Invite / Enter a code.
                            if snapshot.keyholder != nil {
                                footerLinks
                                    .padding(.top, 28)
                            }

                            Spacer().frame(height: 24)
                        } else {
                            ProgressView().tint(.white).padding(.top, 120)
                        }
                    }
                    .padding(.horizontal, 24)
                }
                .scrollIndicators(.hidden)
            }
            .navigationTitle("Keys")
            .toolbar(.hidden, for: .navigationBar)
            .refreshable { await state.refresh() }
            .renameAlert($renameTarget)
            .paywall(.home)
            .navigationDestination(for: UUID.self) { keyID in
                KeyDetailView(keyID: keyID)
            }
            .sheet(item: $state.sheet) { sheet in
                switch sheet {
                case .lock: LockFlowView()
                case .request: RequestUnlockSheet()
                case .breakGlass: BreakGlassView()
                case .invite: InviteView()
                case .settings: SettingsView()
                case .accept(let code): AcceptInviteView(initialCode: code ?? "")
                case .decide(let held): DecideRequestSheet(held: held)
                case .editApps:
                    let editor = state.appEditorStart()
                    EditAppsView(mode: editor.mode, current: editor.current, start: editor.start)
                case .allowance:
                    AllowanceSheet()
                }
            }
        }
        .preferredColorScheme(.dark)
        .onChange(of: state.openKey) { _, keyID in
            guard let keyID else { return }
            state.sheet = nil
            path = [keyID]
            state.openKey = nil
        }
    }

    private var header: some View {
        HStack {
            Text("Keyholder")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Theme.white60)
            if state.isOffline {
                // Shown instead of an alert: the block and timer keep working offline.
                Text("Offline")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.white40)
                    .padding(.leading, 6)
            }
            Spacer()
            Button { state.sheet = .settings } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 21, weight: .light))
                    .foregroundStyle(Theme.white60)
            }
            .accessibilityLabel("Settings")
        }
        .padding(.top, 10)
    }

    private var footerLinks: some View {
        HStack(spacing: 10) {
            Button("Invite someone") { state.sheet = .invite }
            Text("·")
            Button("Enter a code") { state.sheet = .accept(code: nil) }
        }
        .font(.system(size: 13, weight: .medium))
        .foregroundStyle(Theme.white40)
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Plan and pact cards

/// Shown while a lock is running and the plan behind it has ended. The lock is
/// untouched; this only says what changes. No timer, nothing to hurry.
struct PlanEndedCard: View {
    @EnvironmentObject private var state: AppState
    let holder: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Your plan has ended")
                .font(.system(size: 16, weight: .semibold))
            Text("This lock stays on until \(holder) lifts it. You can't start a new lock or block more until you pick a plan.")
                .font(Theme.helper)
                .foregroundStyle(Theme.white60)
                .fixedSize(horizontal: false, vertical: true)
            Button("See plans") { state.paywall = .home }
                .buttonStyle(GlassPillStyle(compact: true))
                .padding(.top, 4)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glass(cornerRadius: 20)
    }
}

/// For a keyholder who has approved a request: one invitation to lock their
/// own apps too. Shown until it is tapped or dismissed, then never again.
struct PactCardView: View {
    @EnvironmentObject private var state: AppState
    let friend: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                Text("Want a pact?")
                    .font(.system(size: 16, weight: .semibold))
                Spacer()
                Button {
                    Task { await state.pactCardDismissed() }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.white40)
                        .padding(6)
                }
                .accessibilityLabel("Dismiss")
            }
            Text("Lock your own apps and \(friend) holds your key.")
                .font(Theme.helper)
                .foregroundStyle(Theme.white60)
                .fixedSize(horizontal: false, vertical: true)
            Button("Invite \(friend)") { Task { await state.pactCardTapped() } }
                .buttonStyle(GlassPillStyle(compact: true))
                .padding(.top, 4)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glass(cornerRadius: 20)
        .task { await state.pactCardShown() }
    }
}

// MARK: - Hero

struct HeroView: View {
    @EnvironmentObject private var state: AppState
    let snapshot: Snapshot
    var compact = false

    private var holderName: String { snapshot.keyholder?.profile.displayName ?? "your keyholder" }

    var body: some View {
        VStack(spacing: 0) {
            if let block = snapshot.block, block.isActive {
                locked(block)
            } else if snapshot.keyholder != nil {
                readyToLock
            } else {
                noKeyholder
            }
        }
        .multilineTextAlignment(.center)
    }

    // Locked ------------------------------------------------------------------

    @ViewBuilder
    private func locked(_ block: Block) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let now = context.date.addingTimeInterval(state.clockOffset)
            let unlocked = block.isTemporarilyUnlocked(at: now)
            // Picked apps: open while Screen Time counts the given time.
            let counting = !unlocked && !block.isAllExcept && SharedStore.isOpenForGivenTime
            let open = unlocked || counting
            let paused = snapshot.streak.isPaused(at: now)
            let seconds = snapshot.streak.currentSeconds(at: now)

            VStack(spacing: 0) {
                VStack(spacing: 0) {
                    headline(open ? "Back in a moment." : "Phone down.\nLook up.")
                    subline(counting ? countingLine
                            : unlocked ? usingLine(block, now: now)
                            : "\(holderName) holds the key.")
                }

                if !block.verified {
                    TrackedLabel(text: "UNVERIFIED · PHONE QUIET", color: Theme.orangeLight).padding(.top, 8)
                }

                SessionRing(seconds: seconds,
                            label: open ? (paused ? "PAUSED" : "OPEN") : "LOCKED",
                            labelIsOrange: !open,
                            dim: open,
                            size: compact ? 160 : 200)
                    .padding(.top, compact ? 22 : (block.isBreakingGlass ? 22 : 34))
                    .padding(.bottom, compact ? 16 : (block.isBreakingGlass ? 14 : 26))

                if let endsAt = block.breakGlassEndsAt {
                    breakGlassPanel(endsAt: endsAt, now: now)
                        .padding(.top, 4)
                }

                allowanceStatus
                    .padding(.bottom, 4)

                actions(block, unlocked: unlocked, counting: counting)
                    .padding(.top, 18)

                RecordStat(seconds: max(snapshot.streak.bestSeconds, seconds))
                    .padding(.top, block.isBreakingGlass ? 18 : 26)
            }
        }
    }

    private func breakGlassPanel(endsAt: Date, now: Date) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Break Glass ends in \(StreakState.format(max(0, endsAt.timeIntervalSince(now))))")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                Spacer()
                Button("Cancel") { Task { await state.cancelBreakGlass() } }
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.orangeLight)
                    .disabled(state.busy)
            }
            Text("Your streak resets when it completes. Cancel any time before \(endsAt.shortDateTime) to keep it.")
                .font(.system(size: 12))
                .foregroundStyle(Theme.white60)
                .multilineTextAlignment(.leading)
        }
        .padding(.vertical, 14)
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glass()
    }

    /// "24 min left · locks at 15:42".
    private func usingLine(_ block: Block, now: Date) -> String {
        guard let until = block.unlockUntil else { return "" }
        let left = Int(max(0, until.timeIntervalSince(now)))
        return "\(UnlockDuration.format(seconds: left)) left · locks at \(until.shortTime)."
    }

    /// "18 min left. It only counts while you're in your blocked apps."
    private var countingLine: String {
        "\(UnlockDuration.format(seconds: SharedStore.creditLeftSeconds)) left. It only counts while you're in your blocked apps."
    }

    /// Everything-except, while the clock runs: Lock again. Otherwise ask for
    /// time (or more), use time saved earlier, and Break Glass in plain sight.
    /// Change apps sits underneath as a link.
    private func actions(_ block: Block, unlocked: Bool, counting: Bool) -> some View {
        VStack(spacing: 10) {
            if unlocked && block.isAllExcept {
                Button("Lock again now") { Task { await state.stopCredit() } }
                    .buttonStyle(GlassPillStyle(fullWidth: true))
                    .disabled(state.busy)
                Text("What's left stays yours for later.")
                    .font(Theme.helper)
                    .foregroundStyle(Theme.white60)
                    .legibleOnPhoto()
            } else if !unlocked && block.isAllExcept && block.credit > 0 {
                // Time saved with Lock again. New time starts on its own.
                Button("Use my time · \(UnlockDuration.format(seconds: block.credit))") {
                    Task { await state.useCredit() }
                }
                .buttonStyle(OrangePillStyle())
                .disabled(state.busy)
            }

            if unlocked {
                EmptyView()
            } else if let pending = snapshot.myPendingRequest {
                Text(pending.requestedMinutes.map { "Asked \(holderName) for \(UnlockDuration.format(minutes: $0)). Waiting…" } ?? "Asked \(holderName). Waiting…")
                    .font(.system(size: 15))
                    .foregroundStyle(Theme.white60)
                    .padding(.vertical, 12)
                    .legibleOnPhoto()
            } else {
                Button(counting || block.credit > 0 ? "Ask \(holderName) for more" : "Ask \(holderName) for time") { state.sheet = .request }
                    .buttonStyle(GlassPillStyle(fullWidth: true))
                    .disabled(state.busy)
            }

            // While Break Glass runs, the panel above shows the countdown and Cancel instead.
            if block.breakGlassEndsAt == nil && !unlocked && !counting {
                Button("Break Glass") { state.sheet = .breakGlass }
                    .buttonStyle(BreakGlassPillStyle(fullWidth: true))
                    .disabled(state.busy)
            }

            HStack(spacing: 10) {
                Button("Change apps") { state.sheet = .editApps }
                Text("·")
                Button("Allowance") { state.sheet = .allowance }
            }
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(Theme.white60)
            .padding(.top, 6)
            .legibleOnPhoto()

            if state.pendingAppChange != nil, let change = snapshot.myAppChange?.change {
                Text("Waiting for \(holderName) to OK your app change: \(change.request).")
                    .font(Theme.helper)
                    .foregroundStyle(Theme.white60)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 2)
                    .legibleOnPhoto()
            }
        }
        .frame(maxWidth: 300)
    }

    /// The allowance bar, a prompt to choose its apps, and any request waiting.
    @ViewBuilder
    private var allowanceStatus: some View {
        let total = SharedStore.allowanceMinutes
        let hasApps = !(SharedStore.allowanceSelection.map(AppChangePlan.isEmpty) ?? true)
        VStack(spacing: 10) {
            if total > 0 && hasApps {
                AllowanceBar(total: total, used: SharedStore.allowanceUsedToday,
                             available: SharedStore.allowanceAvailableToday)
            } else if total > 0 {
                Button {
                    state.sheet = .allowance
                } label: {
                    Text("\(holderName) gave you \(UnlockDuration.format(minutes: total)) a day. Choose its apps")
                        .font(Theme.helper)
                        .foregroundStyle(Theme.orangeLight)
                        .multilineTextAlignment(.center)
                        .legibleOnPhoto()
                }
            }
            if let asked = snapshot.myAllowanceRequest {
                Text("Asked \(holderName) for \(UnlockDuration.format(minutes: asked.minutes)) a day. Waiting…")
                    .font(Theme.helper)
                    .foregroundStyle(Theme.white60)
                    .legibleOnPhoto()
            }
        }
        .frame(maxWidth: 300)
    }

    // Ready to lock -----------------------------------------------------------

    @ViewBuilder
    private var readyToLock: some View {
        VStack(spacing: 0) {
            headline("Be here now.")
            subline("\(holderName) holds your key.")
        }

        LockButton(size: compact ? 132 : 176) { state.sheet = .lock }
            .padding(.top, compact ? 22 : 34)
            .padding(.bottom, compact ? 16 : 26)

        if snapshot.streak.isOnGrace, let graceUntil = snapshot.streak.graceUntil {
            helper("Streak paused at \(StreakState.format(snapshot.streak.currentSeconds())). Lock before \(graceUntil.shortDateTime) to keep it.", warn: true)
        } else {
            helper("Once locked, only \(holderName) can give you time.")
        }

        RecordStat(seconds: max(snapshot.streak.bestSeconds, snapshot.streak.currentSeconds()))
            .padding(.top, compact ? 16 : 26)
    }

    // No keyholder ------------------------------------------------------------

    @ViewBuilder
    private var noKeyholder: some View {
        VStack(spacing: 0) {
            headline("Nobody holds your key yet.")
            subline("Invite a friend, or enter their code.")
        }

        LockButton(enabled: false, size: compact ? 132 : 176) {}
            .padding(.top, compact ? 22 : 34)
            .padding(.bottom, compact ? 16 : 26)

        if snapshot.streak.isOnGrace, let graceUntil = snapshot.streak.graceUntil {
            helper("Streak paused at \(StreakState.format(snapshot.streak.currentSeconds())). Find a keyholder and lock before \(graceUntil.shortDateTime) to keep it.", warn: true)
        } else {
            helper("You cannot lock until someone can unlock you.")
        }

        HStack(spacing: 10) {
            Button("Invite someone") { state.sheet = .invite }
            Button("Enter a code") { state.sheet = .accept(code: nil) }
        }
        .buttonStyle(GlassPillStyle())
        .padding(.top, 18)

        RecordStat(seconds: snapshot.streak.bestSeconds)
            .padding(.top, compact ? 16 : 26)
    }

    // Pieces -------------------------------------------------------------------

    private func headline(_ text: String) -> some View {
        Text(text)
            .font(Theme.headline(compact ? 36 : 46))
            .tracking(-1)
            .foregroundStyle(.white)
            .fixedSize(horizontal: false, vertical: true)
            .legibleOnPhoto()
    }

    private func subline(_ text: String) -> some View {
        Text(text)
            .font(Theme.sub)
            .foregroundStyle(Theme.white60)
            .padding(.top, 12)
            .legibleOnPhoto()
    }

    private func helper(_ text: String, warn: Bool = false) -> some View {
        Text(text)
            .font(Theme.helper)
            .foregroundStyle(warn ? Theme.orangeLight : Theme.white60)
            .fixedSize(horizontal: false, vertical: true)
            .legibleOnPhoto()
    }
}

// MARK: - Someone whose key I hold

struct HeldKeyRow: View {
    @EnvironmentObject private var state: AppState
    let held: HeldKey
    var onRename: () -> Void = {}
    /// Opens the key detail page. Buttons on the card keep their own actions.
    var onOpen: () -> Void = {}

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let now = context.date.addingTimeInterval(state.clockOffset)
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline) {
                    Text(held.profile.displayName)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white)
                    Spacer()
                    status(now: now)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.white40)
                        .padding(.leading, 4)
                        .accessibilityHidden(true)
                }

                if let block = held.block, block.isActive {
                    let seconds = held.streak?.currentSeconds(at: now) ?? 0
                    HStack(alignment: .firstTextBaseline) {
                        Text(StreakState.clock(seconds))
                            .font(.system(size: 24, weight: .light))
                            .monospacedDigit()
                            .foregroundStyle(.white)
                        Spacer()
                        TrackedLabel(text: "RECORD \(StreakState.format(max(held.streak?.bestSeconds ?? 0, seconds)))")
                    }
                    .padding(.top, 8)

                    Text(metaLine(block, now: now))
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.white60)
                        .padding(.top, 4)

                    if let ask = held.pendingAllowance {
                        Text("Wants \(UnlockDuration.format(minutes: ask.minutes)) a day of allowance")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.top, 10)
                        HStack(spacing: 6) {
                            Button("Approve") { Task { await state.decideAllowance(requestID: ask.id, approve: true) } }
                            Button("No") { Task { await state.decideAllowance(requestID: ask.id, approve: false) } }
                        }
                        .buttonStyle(GlassPillStyle(compact: true))
                        .disabled(state.busy)
                        .padding(.top, 10)
                    }

                    if let change = held.pendingAppChange {
                        Text("Wants to \(change.change?.request ?? "change their apps")")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.top, 10)
                        HStack(spacing: 6) {
                            Button("Approve") { Task { await state.decideAppChange(requestID: change.id, approve: true) } }
                            Button("No") { Task { await state.decideAppChange(requestID: change.id, approve: false) } }
                        }
                        .buttonStyle(GlassPillStyle(compact: true))
                        .disabled(state.busy)
                        .padding(.top, 10)
                    }

                    if let request = held.pendingRequest {
                        Text(request.requestedMinutes.map { "Asking for \(UnlockDuration.format(minutes: $0))" } ?? "Asking for time")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.top, 10)
                        HStack(spacing: 6) {
                            Button("15 min") { Task { await state.decide(request, decision: .approvedTimed, duration: .minutes(15)) } }
                            Button("1 hour") { Task { await state.decide(request, decision: .approvedTimed, duration: .minutes(60)) } }
                            Button("More…") { state.sheet = .decide(held) }
                            Button("No") { Task { await state.decide(request, decision: .denied) } }
                        }
                        .buttonStyle(GlassPillStyle(compact: true))
                        .disabled(state.busy)
                        .padding(.top, 10)
                    } else {
                        Button("Give time…") { state.sheet = .decide(held) }
                            .buttonStyle(GlassPillStyle(compact: true))
                            .disabled(state.busy)
                            .padding(.top, 10)
                    }
                } else if let streak = held.streak, streak.bestSeconds > 0 {
                    Text("Record \(StreakState.format(streak.bestSeconds))")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.white60)
                        .padding(.top, 4)
                }
            }
            .padding(.vertical, 14)
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glass()
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .onTapGesture { onOpen() }
            .accessibilityAction(named: "Open details") { onOpen() }
            .contextMenu {
                Button { onOpen() } label: { Label("Open", systemImage: "chevron.right") }
                Button { onRename() } label: { Label("Rename…", systemImage: "pencil") }
            }
        }
    }

    @ViewBuilder
    private func status(now: Date) -> some View {
        if let block = held.block, block.isActive {
            if block.isTemporarilyUnlocked(at: now), let until = block.unlockUntil {
                Text("Using time · until \(until.shortTime)")
                    .font(.system(size: 12)).foregroundStyle(Theme.white60)
            } else if !block.isAllExcept && block.credit > 0 {
                Text("Apps open · \(UnlockDuration.format(seconds: block.credit)) left")
                    .font(.system(size: 12)).foregroundStyle(Theme.white60)
            } else {
                HStack(spacing: 6) {
                    Circle().fill(Theme.orangeGradient).frame(width: 6, height: 6)
                    Text(block.verified ? "Locked" : "Locked · quiet")
                        .font(.system(size: 12)).foregroundStyle(Theme.white60)
                }
            }
        } else {
            Text("Not locked").font(.system(size: 12)).foregroundStyle(Theme.white60)
        }
    }

    private func metaLine(_ block: Block, now: Date) -> String {
        var parts = [block.summary, "\(held.requestsThisWeek) requests this week"]
        if block.isAllExcept && block.credit >= 60 {
            parts.append("\(UnlockDuration.format(seconds: block.credit)) saved")
        }
        if let endsAt = block.breakGlassEndsAt {
            parts.append("Broke the glass, ends in \(StreakState.format(max(0, endsAt.timeIntervalSince(now))))")
        }
        return parts.joined(separator: " · ")
    }
}
