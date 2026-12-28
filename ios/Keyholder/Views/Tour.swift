import SwiftUI

/// Things on screen the tour can point at.
enum TourAnchor: String, Hashable {
    /// The main button on the home screen, whatever it currently says.
    case homeAction
    case keysButton
    case settingsButton
    /// "Invite someone · Enter a code" on Keys in your hand.
    case invite
    case yourBlock
    case subscription
    case account
    /// "Change your allowance" on the Daily allowance page.
    case allowancePlan
    // One-time tips, for things that only appear later.
    case requestCard
    case emergency
    case allowance

    /// Tips are shown by themselves, the first time their target appears.
    var isTip: Bool { self == .requestCard || self == .emergency || self == .allowance }
}

struct TourStep: Equatable {
    /// What to highlight. Nil: a bubble in the middle of the screen.
    let anchor: TourAnchor?
    /// The pages that must be open for it.
    let route: [AppState.Route]
    let title: String
    let text: String
    /// Opens the Daily allowance page over the route, and closes it after.
    var opensAllowance = false
}

/// Runs the first-run tour and the one-time tips: which step is showing and
/// where its target is on screen. `TourOverlay` draws it.
@MainActor
final class TourController: ObservableObject {
    @Published private(set) var steps: [TourStep] = []
    @Published private(set) var index = 0
    /// The current target's frame on screen, once known.
    @Published private(set) var targetFrame: CGRect?
    /// The account hasn't seen the first-run tour yet.
    @Published private(set) var firstRunPending = false

    private var userID: UUID?
    /// Where each anchor currently on screen is.
    private var frames: [TourAnchor: CGRect] = [:]
    private var waiting: Task<Void, Never>?
    private var tipCheck: Task<Void, Never>?
    /// The tour opened the Daily allowance page and still has to close it.
    private var openedSheet = false

    var isActive: Bool { !steps.isEmpty }
    var current: TourStep? { steps.indices.contains(index) ? steps[index] : nil }
    var currentAnchor: TourAnchor? { current?.anchor }
    var isLast: Bool { index >= steps.count - 1 }

    // MARK: What has been seen (per account, on this phone)

    private static func seenKey(_ what: String, _ userID: UUID) -> String { "tour.\(what).\(userID.uuidString.lowercased())" }

    private func seen(_ what: String) -> Bool {
        guard let userID else { return true }
        return UserDefaults.standard.bool(forKey: Self.seenKey(what, userID))
    }

    private func markSeen(_ what: String) {
        guard let userID else { return }
        UserDefaults.standard.set(true, forKey: Self.seenKey(what, userID))
    }

    /// Forgets what an account has seen (the account was deleted).
    func forget(userID: UUID?) {
        guard let userID else { return }
        let all = ["firstRun"] + [TourAnchor.requestCard, .emergency, .allowance].map { "tip.\($0.rawValue)" }
        for what in all { UserDefaults.standard.removeObject(forKey: Self.seenKey(what, userID)) }
    }

    // MARK: Starting and stopping

    func snapshotChanged(_ snapshot: Snapshot, userID: UUID) {
        self.userID = userID
        if !isActive { firstRunPending = !seen("firstRun") }
    }

    /// The first-run tour, written for where this person is right now.
    func startFirstRun(snapshot: Snapshot, showSubscription: Bool) {
        guard !isActive else { return }
        firstRunPending = false
        markSeen("firstRun")
        begin(Self.firstRunSteps(snapshot: snapshot, showSubscription: showSubscription))
    }

    /// "Show the tour again", from Settings.
    func replay(snapshot: Snapshot, showSubscription: Bool) {
        stop()
        begin(Self.firstRunSteps(snapshot: snapshot, showSubscription: showSubscription))
    }

    func stop() {
        waiting?.cancel()
        tipCheck?.cancel()
        let wasTour = steps.count > 1
        steps = []
        index = 0
        targetFrame = nil
        let closed = closeSheet(unlessNeededBy: nil)
        guard wasTour else { return }
        if closed {
            // Back to Home once the page has gone, so the two don't move at once.
            Task {
                try? await Task.sleep(nanoseconds: Self.sheetPause)
                AppState.shared.path = []
            }
        } else {
            AppState.shared.path = []
        }
    }

    func next() {
        guard isActive else { return }
        if isLast {
            let wasTip = steps.count == 1 && current?.anchor?.isTip == true
            stop()
            if wasTip { checkTipsSoon() }
        } else {
            show(index + 1)
        }
    }

    private func begin(_ steps: [TourStep]) {
        guard !steps.isEmpty else { return }
        self.steps = steps
        show(0)
    }

    /// Opens the step's page and waits for its target to appear. A target that
    /// never shows up (the page looks different for this person) is skipped.
    private func show(_ newIndex: Int) {
        waiting?.cancel()
        index = newIndex
        guard let step = current else { return stop() }
        if closeSheet(unlessNeededBy: step) {
            // The Daily allowance page goes away first, then the next page opens.
            targetFrame = nil
            waiting = Task { [weak self] in
                try? await Task.sleep(nanoseconds: Self.sheetPause)
                guard let self, !Task.isCancelled, self.current == step else { return }
                self.present(step)
            }
        } else {
            present(step)
        }
    }

    private func present(_ step: TourStep) {
        let app = AppState.shared
        if app.path != step.route { app.path = step.route }
        if step.opensAllowance, app.sheet == nil {
            app.sheet = .allowance
            openedSheet = true
        }
        guard let anchor = step.anchor else {
            targetFrame = nil
            return
        }
        targetFrame = frames[anchor]
        awaitTarget(step)
    }

    /// How long a sheet takes to slide away.
    private static let sheetPause: UInt64 = 450_000_000

    /// Closes the Daily allowance page the tour opened, unless `step` needs it.
    /// True when it was closed just now.
    @discardableResult
    private func closeSheet(unlessNeededBy step: TourStep?) -> Bool {
        guard openedSheet, step?.opensAllowance != true else { return false }
        openedSheet = false
        guard case .allowance? = AppState.shared.sheet else { return false }
        AppState.shared.sheet = nil
        return true
    }

    /// Moves on if the step's target isn't on screen within a moment. Also
    /// used when a target disappears mid-step (its page was closed, its card
    /// went away), so the dim never stays up with nothing to point at.
    private func awaitTarget(_ step: TourStep) {
        waiting?.cancel()
        waiting = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard let self, !Task.isCancelled, self.current == step, self.targetFrame == nil else { return }
            self.next()
        }
    }

    // MARK: Frames, reported by `.tourAnchor(_:)`

    func report(_ anchor: TourAnchor, _ frame: CGRect) {
        guard frame.width > 1, frame.height > 1 else { return }
        frames[anchor] = frame
        if currentAnchor == anchor {
            if let old = targetFrame, abs(old.minX - frame.minX) < 0.5, abs(old.minY - frame.minY) < 0.5,
               abs(old.width - frame.width) < 0.5, abs(old.height - frame.height) < 0.5 { return }
            targetFrame = frame
        } else if anchor.isTip, !isActive {
            checkTipsSoon()
        }
    }

    func gone(_ anchor: TourAnchor) {
        frames[anchor] = nil
        guard currentAnchor == anchor, let step = current else { return }
        targetFrame = nil
        if steps.count == 1 {
            // A tip whose subject is gone has nothing left to say.
            stop()
        } else {
            if AppState.shared.path != step.route { AppState.shared.path = step.route }
            awaitTarget(step)
        }
    }

    // MARK: Tips

    /// Shows the first tip whose target is on the home screen and that this
    /// account hasn't seen. Waits a moment so it doesn't land mid-transition.
    private func checkTipsSoon() {
        tipCheck?.cancel()
        tipCheck = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 900_000_000)
            guard let self, !Task.isCancelled, !self.isActive, !self.firstRunPending else { return }
            let app = AppState.shared
            guard app.sheet == nil, app.path.isEmpty else { return }
            let screen = UIScreen.main.bounds
            for anchor in [TourAnchor.requestCard, .emergency, .allowance] {
                guard let frame = self.frames[anchor], screen.contains(frame),
                      !self.seen("tip.\(anchor.rawValue)"), let step = Self.tip(anchor) else { continue }
                self.markSeen("tip.\(anchor.rawValue)")
                self.begin([step])
                return
            }
        }
    }

    // MARK: The words

    private static func tip(_ anchor: TourAnchor) -> TourStep? {
        switch anchor {
        case .requestCard:
            return TourStep(anchor: anchor, route: [], title: String(localized: "Someone's asking"),
                            text: String(localized: "Answer right here: give what they asked for, pick another amount, or say no. They hear straight away."))
        case .emergency:
            return TourStep(anchor: anchor, route: [], title: String(localized: "The way out"),
                            text: String(localized: "Emergency unlock ends your block without your keyholder, after the wait you chose. It is always here, and nobody can take it away."))
        case .allowance:
            // Picked apps: the allowance covers every blocked app.
            let text = SharedStore.blockMode == .selected
                ? String(localized: "Each square is a slice of your daily allowance. It only runs down while you're in your blocked apps, and it's back tomorrow.")
                : String(localized: "Each square is a slice of your daily allowance. It only runs down while you're in your allowance apps, and it's back tomorrow.")
            return TourStep(anchor: anchor, route: [], title: String(localized: "Today's allowance"), text: text)
        default:
            return nil
        }
    }

    static func firstRunSteps(snapshot: Snapshot, showSubscription: Bool) -> [TourStep] {
        let holder = snapshot.keyholder?.profile.displayName
        let locked = snapshot.block?.isActive == true
        var steps: [TourStep] = []

        if locked, let holder {
            steps.append(TourStep(anchor: .homeAction, route: [], title: String(localized: "Need a moment?"),
                                  text: String(localized: "Ask \(holder) for a little time. They answer from their phone, and your apps open for as long as they give.")))
        } else if let holder {
            steps.append(TourStep(anchor: .homeAction, route: [], title: String(localized: "Lock your apps"),
                                  text: String(localized: "Pick the apps that eat your time. Once they're locked, only \(holder) can give you time back.")))
        } else {
            steps.append(TourStep(anchor: .homeAction, route: [], title: String(localized: "Start here"),
                                  text: String(localized: "You can't lock until someone can unlock you. Invite a person you trust to hold your key, or enter the code they sent you.")))
        }
        steps.append(TourStep(anchor: .keysButton, route: [], title: String(localized: "Keys in your hand"),
                              text: String(localized: "The people whose key you hold. When one of them asks for time, the request appears on this screen for you to answer.")))
        steps.append(TourStep(anchor: .settingsButton, route: [], title: String(localized: "Your settings"),
                              text: String(localized: "The apps and websites you block, focus times, your daily allowance and your account.")))
        steps.append(TourStep(anchor: .invite, route: [.keys], title: String(localized: "Hold a key, or hand yours over"),
                              text: String(localized: "Invite someone, or enter a code they sent you. Holding a key is free and takes a minute.")))
        steps.append(TourStep(anchor: .yourBlock, route: [.settings], title: String(localized: "Your block"),
                              text: String(localized: "Choose your apps here. The list stays on your iPhone: your keyholder sees how many, never which.")))
        let holderName = holder ?? String(localized: "your keyholder")
        if locked, !AppState.shared.lockedByAnotherAccount {
            // The real page, unless a request for more is already waiting there.
            if snapshot.myAllowanceRequest == nil {
                steps.append(TourStep(anchor: .allowancePlan, route: [.settings], title: String(localized: "Change your allowance"),
                                      text: String(localized: "Give weekends their own amount, or each day its own. Less takes effect right away. More is a request to \(holderName), who decides."),
                                      opensAllowance: true))
            }
        } else if !locked {
            // Before a first lock there's nothing to plan yet: say where it will be.
            steps.append(TourStep(anchor: nil, route: [.settings], title: String(localized: "Change your allowance"),
                                  text: String(localized: "Once you're locked, Daily allowance appears here. Give weekends their own amount, or each day its own, and ask \(holderName) for more.")))
        }
        steps.append(TourStep(anchor: .account, route: [.settings], title: String(localized: "Your account"),
                              text: String(localized: "Your name, a copy of your data, signing out, and deleting your account.")))
        if showSubscription {
            steps.append(TourStep(anchor: .subscription, route: [.settings, .account], title: String(localized: "Keyholder Plus"),
                                  text: String(localized: "Locking your own phone is the only thing that needs it. See what you have, restore a purchase, or change and cancel your plan here.")))
        }
        steps.append(TourStep(anchor: nil, route: [], title: String(localized: "That's the tour"),
                              text: String(localized: "You can run it again from Settings. Phone down, look up.")))
        return steps
    }
}

// MARK: - Marking targets

private struct TourAnchorModifier: ViewModifier {
    @EnvironmentObject private var tour: TourController
    let anchor: TourAnchor

    func body(content: Content) -> some View {
        content
            .id(anchor)
            .background(
                GeometryReader { geo in
                    let frame = geo.frame(in: .global)
                    Color.clear
                        .onAppear { tour.report(anchor, frame) }
                        .onChange(of: frame) { _, new in tour.report(anchor, new) }
                        .onChange(of: tour.currentAnchor) { _, _ in tour.report(anchor, geo.frame(in: .global)) }
                        .onDisappear { tour.gone(anchor) }
                }
            )
    }
}

extension View {
    /// Lets the tour point at this view.
    func tourAnchor(_ anchor: TourAnchor) -> some View {
        modifier(TourAnchorModifier(anchor: anchor))
    }
}

// MARK: - The overlay

/// Darkens the page, leaves the current target lit, and explains it in a bubble.
struct TourOverlay: View {
    @EnvironmentObject private var tour: TourController
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AccessibilityFocusState private var bubbleFocused: Bool
    /// The overlay on the Daily allowance page, for the step that opens it.
    /// Home's own overlay only dims behind the page meanwhile.
    var onAllowancePage = false

    private static let dim = Color(hex: 0x10122A).opacity(0.78)

    var body: some View {
        if tour.current?.opensAllowance == true && !onAllowancePage {
            Self.dim
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture {}
                .accessibilityHidden(true)
                .transition(.opacity)
        } else if let step = tour.current, step.opensAllowance == onAllowancePage {
            GeometryReader { geo in
                let origin = geo.frame(in: .global).origin
                let hole = step.anchor == nil ? nil : tour.targetFrame.map {
                    $0.offsetBy(dx: -origin.x, dy: -origin.y).insetBy(dx: -8, dy: -8)
                }
                ZStack(alignment: .topLeading) {
                    Path { path in
                        path.addRect(CGRect(origin: .zero, size: geo.size))
                        if let hole { path.addRoundedRect(in: hole, cornerSize: CGSize(width: 14, height: 14)) }
                    }
                    .fill(Self.dim, style: FillStyle(eoFill: true))
                    // Swallows taps: the page underneath waits until the tour is done.
                    // With no bubble up (the target hasn't been found), a tap ends
                    // the tour rather than leaving the screen dimmed.
                    .contentShape(Rectangle())
                    .onTapGesture {
                        if step.anchor != nil && hole == nil { tour.stop() }
                    }
                    .accessibilityHidden(true)

                    // Shown once the target is found, or straight away with no target.
                    if step.anchor == nil || hole != nil {
                        bubble(step, hole: hole, in: geo.size)
                    }
                }
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: hole)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: tour.index)
            }
            .ignoresSafeArea()
            .transition(.opacity)
            .onChange(of: tour.index) { _, _ in bubbleFocused = true }
            .onAppear { bubbleFocused = true }
        }
    }

    private func bubble(_ step: TourStep, hole: CGRect?, in size: CGSize) -> some View {
        let margin: CGFloat = 20
        let width = min(size.width - margin * 2, 360)
        // Below a target in the top half, above one in the bottom half.
        let below = hole.map { $0.midY < size.height / 2 } ?? true
        let pointerX = min(max((hole?.midX ?? size.width / 2) - margin, 24), width - 24)

        return VStack(alignment: .leading, spacing: 0) {
            if hole != nil, below { pointer(up: true).offset(x: pointerX - 9) }
            VStack(alignment: .leading, spacing: 8) {
                Text(step.title)
                    .font(Theme.sans(17, .semibold))
                    .foregroundStyle(.skyText)
                Text(step.text)
                    .font(Theme.body)
                    .foregroundStyle(.skyMuted)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 12) {
                    if tour.steps.count > 1 {
                        HStack(spacing: 4) {
                            ForEach(tour.steps.indices, id: \.self) { i in
                                Rectangle()
                                    .fill(i == tour.index ? Theme.allowance : Theme.divider)
                                    .frame(width: 6, height: 6)
                            }
                        }
                        .accessibilityHidden(true)
                    }
                    Spacer(minLength: 8)
                    if !tour.isLast {
                        Button("Skip") { tour.stop() }
                            .buttonStyle(TextActionStyle(color: Theme.muted, size: 14, weight: .regular))
                            .frame(minWidth: 44, minHeight: 40)
                    }
                    Button(tour.steps.count == 1 ? String(localized: "Got it")
                           : (tour.isLast ? String(localized: "Done") : String(localized: "Next"))) { tour.next() }
                        .buttonStyle(PrimaryButtonStyle(fullWidth: false, compact: true))
                }
                .padding(.top, 6)
            }
            .padding(16)
            .frame(width: width, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.panel))
            if hole != nil, !below { pointer(up: false).offset(x: pointerX - 9) }
        }
        .frame(width: width, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityLabel(tour.steps.count > 1 ? String(localized: "Tour, step \(tour.index + 1) of \(tour.steps.count)")
                                                  : String(localized: "Tip"))
        .accessibilityFocused($bubbleFocused)
        .modifier(BubblePlacement(hole: hole, below: below, margin: margin,
                                  // The Daily allowance page is a sheet, already clear of the status bar.
                                  top: onAllowancePage ? 12 : 54, container: size))
    }

    /// Three pixel rows that step into a point.
    private func pointer(up: Bool) -> some View {
        let rows: [CGFloat] = up ? [6, 12, 18] : [18, 12, 6]
        return VStack(spacing: 0) {
            ForEach(rows, id: \.self) { w in
                Rectangle().fill(Theme.panel).frame(width: w, height: 3)
            }
        }
        .frame(width: 18)
        .accessibilityHidden(true)
    }
}

/// Puts the bubble under or over the target, kept on screen; centred when
/// there is no target.
private struct BubblePlacement: ViewModifier {
    let hole: CGRect?
    let below: Bool
    let margin: CGFloat
    /// The highest it may go.
    let top: CGFloat
    let container: CGSize
    @State private var height: CGFloat = 0

    func body(content: Content) -> some View {
        let y: CGFloat = {
            guard let hole else { return max(margin, (container.height - height) / 2) }
            let wanted = below ? hole.maxY + 6 : hole.minY - 6 - height
            return min(max(wanted, top), max(top, container.height - height - 34))
        }()
        content
            .background(GeometryReader { geo in
                Color.clear
                    .onAppear { height = geo.size.height }
                    .onChange(of: geo.size.height) { _, new in height = new }
            })
            .offset(x: margin, y: y)
            // Until its height is measured it would jump: hide that one frame.
            .opacity(height == 0 ? 0 : 1)
    }
}
