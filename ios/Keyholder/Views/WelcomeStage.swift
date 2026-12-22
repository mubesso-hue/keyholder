import SwiftUI

// The welcome sequence in three parts:
//
//   WelcomeBeat    what each of the nine beats says, and where the bears float
//   WelcomeScript  everything the canvas draws, worked out from the time alone
//   WelcomeStage   moves between beats and plays each scene
//
// Positions are in points on a 390 × 312 stage that `WelcomeView` centres
// between the header and the words, and shrinks to fit a small phone.

// MARK: - The beats

/// The stage the scenes are laid out on.
enum WelcomeStageBox {
    static let width: CGFloat = 390
    static let height: CGFloat = 312
    /// Well beyond either edge of the widest iPhone: where a bear waits out of sight.
    static let farRight: Double = 580
    static let farLeft: Double = -190
}

/// Where a bear floats, and how big it is drawn.
struct WelcomePose {
    let x: Double
    let y: Double
    /// Points per pixel of the drawing.
    let unit: Double
}

/// One beat: a headline, a line, and where the bears are.
struct WelcomeBeat {
    /// Words between asterisks are drawn heavier. Empty on the first beat,
    /// where the bear says the headline itself.
    let title: String
    let line: LocalizedStringKey
    /// Seconds the scene takes to play, after which Next gets its nudge.
    let length: Double
    let bear: WelcomePose
    var friend: WelcomePose? = nil
    /// Who has the key when the beat begins.
    var bearHoldsKey = false
    var friendHoldsKey = false

    private static let pairUp = (WelcomePose(x: 118, y: 52, unit: 4), WelcomePose(x: 272, y: 52, unit: 4))

    static let all: [WelcomeBeat] = [
        // 0 · Welcome
        WelcomeBeat(title: "", line: "Follow the bear. It takes half a minute.", length: 2.6,
                    bear: WelcomePose(x: 195, y: 228, unit: 6), bearHoldsKey: true),
        // 1 · Phone down, look up
        WelcomeBeat(title: String(localized: "Phone *down*\nLook *up*"), line: "Keyholder locks the apps that eat your time.", length: 2.2,
                    bear: WelcomePose(x: 195, y: 172, unit: 6), bearHoldsKey: true),
        // 2 · Limits that don't hold
        WelcomeBeat(title: String(localized: "For when limits\n*don’t hold*"),
                    line: "Set a limit and tapped “Ignore Limit” anyway? This is for you.", length: 3.2,
                    bear: WelcomePose(x: 86, y: 52, unit: 4), bearHoldsKey: true),
        // 3 · A friend holds the key
        WelcomeBeat(title: String(localized: "A friend holds\nthe *key*"), line: "A partner, a sibling, a flatmate. Holding a key is free.",
                    length: 2.4, bear: WelcomePose(x: 100, y: 172, unit: 5),
                    friend: WelcomePose(x: 290, y: 172, unit: 5), bearHoldsKey: true),
        // 4 · You choose what to lock
        WelcomeBeat(title: String(localized: "You choose\nwhat to *lock*"), line: "A few apps, or everything except the ones you need.",
                    length: 2.5, bear: pairUp.0, friend: pairUp.1, friendHoldsKey: true),
        // 5 · They never see which apps
        WelcomeBeat(title: String(localized: "They never see\n*which apps*"), line: "Only how many you lock, and when you ask for time.",
                    length: 2.3, bear: pairUp.0, friend: pairUp.1, friendHoldsKey: true),
        // 6 · Need a moment? Ask
        WelcomeBeat(title: String(localized: "Need a moment?\n*Ask*"), line: "They give you time from their phone, or say no.",
                    length: 3.9, bear: WelcomePose(x: 100, y: 176, unit: 5),
                    friend: WelcomePose(x: 290, y: 176, unit: 5), friendHoldsKey: true),
        // 7 · Always a way out
        WelcomeBeat(title: String(localized: "Always a\n*way out*"),
                    line: "Emergency unlock ends your block without your keyholder, after a wait you choose.",
                    length: 3.5, bear: pairUp.0, friend: pairUp.1, friendHoldsKey: true),
        // 8 · Ready when you are
        WelcomeBeat(title: String(localized: "Ready when\n*you are*"), line: "One tap makes your account. Holding a key is always free.",
                    length: 1.8, bear: WelcomePose(x: 108, y: 212, unit: 5),
                    friend: WelcomePose(x: 282, y: 212, unit: 5), friendHoldsKey: true),
    ]
}

// MARK: - Motion worked out from the time

/// How a movement speeds up and slows down.
enum WelcomeCurve {
    case linear, inOut, out, accelerate

    /// Maps progress from 0 to 1 onto the curve.
    func apply(_ p: Double) -> Double {
        switch self {
        case .linear: return p
        case .inOut: return p < 0.5 ? 4 * p * p * p : 1 - pow(-2 * p + 2, 3) / 2
        case .out: return 1 - pow(1 - p, 3)
        case .accelerate: return p * p * p
        }
    }
}

/// Repeatable randomness: the same seed and index always give the same number
/// between 0 and 1, so a spark keeps its path from one frame to the next.
enum WelcomeNoise {
    static func unit(_ seed: UInt64, _ index: Int, _ salt: UInt64) -> Double {
        var z: UInt64 = seed &+ 0x9E37_79B9_7F4A_7C15
        z = z &+ UInt64(truncatingIfNeeded: index) &* 0xBF58_476D_1CE4_E5B9
        z = z &+ salt &* 0x94D0_49BB_1331_11EB
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        z = z ^ (z >> 31)
        return Double(z >> 11) / 9_007_199_254_740_992
    }
}

/// One of the two bears: where it is going, and what it is doing.
struct WelcomeActor {
    enum Key { case none, held, until(Date), from(Date) }
    enum Eyes { case open, shut, up }
    enum Arm { case down, out, high }

    /// The friend faces the other way.
    let mirrored: Bool
    /// Offsets the bobbing and blinking, so the two bears are not in step.
    let phase: Double

    var visible = false
    /// Out of sight from this moment on, once it has drifted off the edge.
    var hideAt: Date? = nil

    // A glide from one place and size to another.
    var fromX: Double = 195
    var fromY: Double = 228
    var fromUnit: Double = 6
    var toX: Double = 195
    var toY: Double = 228
    var toUnit: Double = 6
    var moveStart = Date.distantPast
    var moveSeconds: Double = 0
    var moveCurve = WelcomeCurve.inOut

    var key = Key.none
    /// Where the eyes rest when nothing else is happening.
    var gaze = Eyes.open
    var shutAt: Date? = nil
    var shutSeconds: Double = 0.12
    var waveAt: Date? = nil
    var waves = 3
    /// Seconds between repeats of the wave; zero waves once.
    var waveEvery: Double = 0
    var hopAt: Date? = nil
    var hopHeight: Double = 12

    private func progress(at now: Date) -> Double {
        guard moveSeconds > 0 else { return 1 }
        let raw = now.timeIntervalSince(moveStart) / moveSeconds
        return moveCurve.apply(min(1, max(0, raw)))
    }

    func x(at now: Date) -> Double { fromX + (toX - fromX) * progress(at: now) }
    func y(at now: Date) -> Double { fromY + (toY - fromY) * progress(at: now) }
    func unit(at now: Date) -> Double { fromUnit + (toUnit - fromUnit) * progress(at: now) }

    func isVisible(at now: Date) -> Bool {
        guard visible else { return false }
        if let hideAt, now >= hideAt { return false }
        return true
    }

    func holdsKey(at now: Date) -> Bool {
        switch key {
        case .none: return false
        case .held: return true
        case .until(let end): return now < end
        case .from(let start): return now >= start
        }
    }

    /// A wave is two arm frames, swapped every 0.15 seconds.
    func arm(at now: Date) -> Arm {
        guard let waveAt else { return .down }
        var t = now.timeIntervalSince(waveAt)
        guard t >= 0 else { return .down }
        if waveEvery > 0 { t = t.truncatingRemainder(dividingBy: waveEvery) }
        let frame = Int(t / 0.15)
        guard frame < waves * 2 else { return .down }
        return frame % 2 == 0 ? .out : .high
    }

    func eyes(at now: Date, began: Date) -> Eyes {
        if let shutAt {
            let t = now.timeIntervalSince(shutAt)
            if t >= 0 && t < shutSeconds { return .shut }
        }
        if gaze == .up { return .up }
        // An idle blink every few seconds.
        let t = now.timeIntervalSince(began) + phase
        if t > 3 && t.truncatingRemainder(dividingBy: 3.4) < 0.12 { return .shut }
        return .open
    }

    /// A quick hop: up fast, down a little slower. Negative is up.
    func hop(at now: Date) -> Double {
        guard let hopAt else { return 0 }
        let t = now.timeIntervalSince(hopAt)
        if t < 0 || t > 0.26 { return 0 }
        if t < 0.09 { return -hopHeight * WelcomeCurve.out.apply(t / 0.09) }
        return -hopHeight * (1 - WelcomeCurve.accelerate.apply((t - 0.09) / 0.17))
    }

    /// Floating: up and down in whole pixel steps.
    func bob(at now: Date, began: Date) -> Double {
        let t = now.timeIntervalSince(began)
        return (sin(t * 2.4 + phase) * 1.6).rounded() * 2
    }

    mutating func place(x: Double, y: Double, unit: Double) {
        fromX = x
        fromY = y
        fromUnit = unit
        toX = x
        toY = y
        toUnit = unit
        moveSeconds = 0
    }

    /// Glides from wherever it is now.
    mutating func move(to pose: WelcomePose, at now: Date, over seconds: Double,
                       curve: WelcomeCurve = .inOut, delay: Double = 0) {
        let startX = x(at: now)
        let startY = y(at: now)
        let startUnit = unit(at: now)
        fromX = startX
        fromY = startY
        fromUnit = startUnit
        toX = pose.x
        toY = pose.y
        toUnit = pose.unit
        moveStart = now.addingTimeInterval(delay)
        moveSeconds = seconds
        moveCurve = curve
    }

    mutating func wave(_ count: Int, at time: Date, every: Double = 0) {
        waves = count
        waveAt = time
        waveEvery = every
    }

    mutating func hop(_ height: Double, at time: Date) {
        hopHeight = height
        hopAt = time
    }

    mutating func blink(at time: Date, for seconds: Double = 0.12) {
        shutAt = time
        shutSeconds = seconds
    }

    /// Arm down, eyes ahead: how a bear sets off for the next beat.
    mutating func rest() {
        waveAt = nil
        shutAt = nil
        hopAt = nil
        gaze = .open
    }
}

/// A request for time, in flight: sent at `at`, answered yes or no.
struct WelcomeAsk {
    var at: Date
    var yes: Bool
}

/// A puff of sparks from one point on the stage.
struct WelcomeBurst {
    var at: Date
    var x: Double
    var y: Double
    var count: Int
    var colors: [UInt32]
    var seed: UInt64
}

/// Everything the canvas draws, as a function of the time. Nothing here moves
/// between frames: each frame asks where things are *now*.
struct WelcomeScript {
    /// Points of sky between one beat and the next.
    static let leg: Double = 1000
    static let gold: [UInt32] = [0xFFD84D, 0xFFF6C2, 0xE9E4F7]

    var began = Date()
    /// Reduce Motion: no travel, no floating, scenes shown as stills.
    var calm = false

    // The flight between two beats. The bears leave first; the sky follows a tenth of a second later.
    var legStart = Date.distantPast
    var legSeconds: Double = 0
    var cameraFrom: Double = 0
    var cameraTo: Double = 0
    /// 1 flying right (forward), -1 flying left (back).
    var direction: Double = 1
    /// How far ahead the bears still were when a flight was cut short by the next one.
    var carried: Double = 0
    var legCount: UInt64 = 0

    // The scene's canvas props slide out and in with the words.
    var scene = 0
    var propsLeave: Date? = nil
    var propsArrive: Date? = nil

    var bear = WelcomeActor(mirrored: false, phase: 0)
    var friend = WelcomeActor(mirrored: true, phase: 1.7)

    var phoneAt: Date? = nil
    var tossAt: Date? = nil
    var ask: WelcomeAsk? = nil
    var waitAt: Date? = nil
    var bursts: [WelcomeBurst] = []

    func camera(at now: Date) -> Double {
        guard legSeconds > 0 else { return cameraTo }
        let p = (now.timeIntervalSince(legStart) - 0.1) / legSeconds
        return cameraFrom + (cameraTo - cameraFrom) * WelcomeCurve.inOut.apply(min(1, max(0, p)))
    }

    /// Points per second, measured over the last frame.
    func speed(at now: Date) -> Double {
        let before = camera(at: now.addingTimeInterval(-1.0 / 60))
        return (camera(at: now) - before) * 60
    }

    /// Between beats the sky never quite stops: it keeps drifting by.
    func drift(at now: Date) -> Double {
        calm ? 0 : max(0, now.timeIntervalSince(began)) * 12
    }

    /// From 0 to 1 over a flight; nil between flights.
    func legProgress(at now: Date) -> Double? {
        guard legSeconds > 0 else { return nil }
        let p = now.timeIntervalSince(legStart) / (legSeconds + 0.1)
        return p >= 0 && p < 1 ? p : nil
    }

    /// How far ahead of their places the bears are: they hold back for a
    /// moment, shoot ahead, and settle as the sky catches up.
    func lead(at now: Date) -> Double {
        let since = max(0, now.timeIntervalSince(legStart))
        var ahead = carried * exp(-since / 0.12)
        if let p = legProgress(at: now) {
            ahead += direction * sin(Double.pi * p) * 78
            if p < 0.14 { ahead -= direction * sin(Double.pi * p / 0.14) * 10 }
        }
        return ahead
    }

    func sky(at now: Date) -> SkyTravel {
        let position = camera(at: now)
        let loop = Self.leg * Double(WelcomeBeat.all.count - 1) * 0.8
        return SkyTravel(x: CGFloat(position + drift(at: now)), speed: CGFloat(speed(at: now)), deepField: true,
                         moonShift: CGFloat(position * 0.8), moonLoop: CGFloat(loop))
    }

    /// Where the canvas props are in their slide, and how visible.
    func props(at now: Date) -> (offset: Double, opacity: Double) {
        if let leave = propsLeave {
            let p = min(1, max(0, now.timeIntervalSince(leave) / 0.28))
            let offset = calm ? 0 : -80 * direction * WelcomeCurve.accelerate.apply(p)
            return (offset, 1 - p)
        }
        if let arrive = propsArrive {
            let p = min(1, max(0, now.timeIntervalSince(arrive) / 0.5))
            let offset = calm ? 0 : 64 * direction * (1 - WelcomeCurve.out.apply(p))
            return (offset, min(1, p / 0.7))
        }
        return (0, 1)
    }

    mutating func burst(at time: Date, x: Double, y: Double, count: Int, colors: [UInt32]) {
        // Old puffs have long since faded.
        let cutoff = time.addingTimeInterval(-3)
        bursts.removeAll { $0.at < cutoff }
        let seed = UInt64(truncatingIfNeeded: bursts.count &+ 1) &* 7919 &+ legCount &* 104_729
        bursts.append(WelcomeBurst(at: time, x: x, y: y, count: count, colors: colors, seed: seed))
    }
}

// MARK: - The stage

/// Moves between beats and plays each scene. The views read the published
/// values; the canvases read `script` afresh on every frame.
@MainActor
final class WelcomeStage: ObservableObject {
    enum Content { case resting, leaving, arriving }
    enum Limit { case resting, falling, above }

    /// The beat Next and the dashes count from. Changes the moment you tap.
    @Published private(set) var beat = 0
    /// The beat whose words and props are on screen. Catches up mid-flight.
    @Published private(set) var shown = 0
    @Published private(set) var content = Content.resting
    /// Dashes up to and including this one are full.
    @Published private(set) var filled = -1
    /// The scene has played: Next shows its arrow and gives a small hop.
    @Published private(set) var cue = false
    @Published private(set) var lift: CGFloat = 0
    @Published private(set) var tick = false

    // What the scenes show.
    @Published private(set) var bubble = false
    @Published private(set) var typed = 0
    @Published private(set) var limit = Limit.resting
    @Published private(set) var pressed = false
    @Published private(set) var ignored = 0
    @Published private(set) var tiles = 0
    @Published private(set) var locked: Set<Int> = []
    @Published private(set) var hint = false
    @Published private(set) var blank = [false, false, false, false]
    @Published private(set) var squashed = [false, false, false, false]
    @Published private(set) var asking = false
    /// Goes up with every lock that lands, for a tap of haptics.
    @Published private(set) var locks = 0

    var script = WelcomeScript()

    private var tasks: [Task<Void, Never>] = []
    private var limitBusy = false
    private var nextAnswerYes = true
    private var calm: Bool { script.calm }

    /// "Welcome to", typed out in the bubble before "keyholder".
    static let greeting = String(localized: "Welcome to")
    /// Letters in "Welcome to" plus "keyholder".
    static let bubbleLetters = greeting.count + "keyholder".count
    /// The tiles that get a lock, in the order the locks land.
    static let lockedTiles = [0, 2, 3, 5]

    var isLast: Bool { beat == WelcomeBeat.all.count - 1 }

    /// The words and props slide the way you are flying: out behind, in from ahead.
    var slide: CGFloat {
        if calm { return 0 }
        switch content {
        case .resting: return 0
        case .leaving: return CGFloat(-80 * script.direction)
        case .arriving: return CGFloat(64 * script.direction)
        }
    }

    // MARK: Moving between beats

    /// Starts from the first beat, with the bear floating up into view.
    func begin(calm: Bool) {
        stopTasks()
        script = WelcomeScript()
        script.calm = calm
        let now = Date()
        let first = WelcomeBeat.all[0]
        resetScene()
        beat = 0
        shown = 0
        content = .resting
        filled = -1
        cue = false
        lift = 0
        script.scene = 0
        script.bear.visible = true
        script.bear.key = first.bearHoldsKey ? .held : .none
        script.bear.place(x: first.bear.x, y: first.bear.y, unit: first.bear.unit)
        if !calm {
            script.bear.place(x: first.bear.x, y: first.bear.y + 120, unit: first.bear.unit)
            script.bear.move(to: first.bear, at: now, over: 0.8, curve: .out, delay: 0.06)
        }
        play(0)
        #if DEBUG
        // While working on one scene: launch with "-welcomeBeat 4" to fly straight to that beat.
        let opening = UserDefaults.standard.integer(forKey: "welcomeBeat")
        if opening > 0 { go(opening) }
        #endif
    }

    func setCalm(_ calm: Bool) {
        script.calm = calm
    }

    func stop() {
        stopTasks()
    }

    /// Flies to another beat. Works at any moment: a flight or a scene in
    /// progress is simply cut short.
    func go(_ target: Int) {
        let n = min(max(target, 0), WelcomeBeat.all.count - 1)
        guard n != beat else { return }
        stopTasks()

        let now = Date()
        let travels = !calm
        let from = script.camera(at: now)
        let to = Double(n) * WelcomeScript.leg
        let long = abs(to - from) > WelcomeScript.leg * 1.5
        let seconds: Double = travels ? (long ? 1.7 : 1.25) : 0
        // Read where the bears are before the new flight replaces the old one.
        let stillAhead = travels ? script.lead(at: now) : 0
        script.carried = stillAhead
        script.direction = to < from ? -1 : 1
        script.cameraFrom = travels ? from : to
        script.cameraTo = to
        script.legStart = now
        script.legSeconds = seconds
        script.legCount &+= 1
        script.propsLeave = now
        script.propsArrive = nil
        script.bear.rest()
        script.friend.rest()

        var quiet = Transaction()
        quiet.disablesAnimations = true
        withTransaction(quiet) {
            beat = n
            filled = n - 1
            cue = false
            lift = 0
        }
        withAnimation(.easeIn(duration: travels ? 0.28 : 0.15)) {
            content = .leaving
        }

        spawn { [weak self] in
            guard let self else { return }
            // Swap the scene while it is out of sight, then bring it in from ahead.
            try await self.pause(travels ? 0.46 : 0.16)
            self.swap(to: n, moving: travels ? 0.7 : 0)
            try await self.pause(travels ? 0.34 : 0.03)
            withAnimation(.easeOut(duration: travels ? 0.5 : 0.2)) {
                self.content = .resting
            }
            try await self.pause(travels ? max(0, seconds + 0.12 - 0.8) : 0.05)
            self.play(n)
        }
    }

    private func swap(to n: Int, moving: Double) {
        let now = Date()
        let next = WelcomeBeat.all[n]
        resetScene()
        var quiet = Transaction()
        quiet.disablesAnimations = true
        withTransaction(quiet) {
            shown = n
            content = .arriving
        }
        script.scene = n
        script.propsLeave = nil
        script.propsArrive = now.addingTimeInterval(moving > 0 ? 0.34 : 0.03)

        script.bear.visible = true
        script.bear.hideAt = nil
        script.bear.move(to: next.bear, at: now, over: moving)
        script.bear.key = next.bearHoldsKey ? .held : .none
        script.friend.key = next.friendHoldsKey ? .held : .none

        if let pose = next.friend {
            if script.friend.isVisible(at: now) {
                script.friend.move(to: pose, at: now, over: moving)
            } else {
                // Waiting up ahead: it comes into view from the side you are flying towards.
                let ahead = script.direction > 0 ? WelcomeStageBox.farRight : WelcomeStageBox.farLeft
                script.friend.place(x: moving > 0 ? ahead : pose.x, y: pose.y, unit: pose.unit)
                script.friend.visible = true
                script.friend.hideAt = nil
                script.friend.move(to: pose, at: now, over: moving, curve: .out)
            }
        } else if script.friend.isVisible(at: now) {
            // Left behind.
            let behind = script.direction > 0 ? WelcomeStageBox.farLeft : WelcomeStageBox.farRight
            let pose = WelcomePose(x: behind, y: script.friend.y(at: now), unit: script.friend.unit(at: now))
            let seconds: Double = moving > 0 ? 0.6 : 0
            script.friend.move(to: pose, at: now, over: seconds, curve: .accelerate)
            script.friend.hideAt = now.addingTimeInterval(seconds)
        }
    }

    // MARK: Playing a scene

    private func play(_ n: Int) {
        let now = Date()
        let length = WelcomeBeat.all[n].length
        withAnimation(.linear(duration: calm ? 0.01 : length)) {
            filled = n
        }
        spawn { [weak self] in
            guard let self else { return }
            try await self.pause(self.calm ? 0.6 : length)
            try await self.nudge()
        }
        switch n {
        case 0: playWelcome(now)
        case 1: playLiftOff(now)
        case 2: playLimits()
        case 3: playFriend(now)
        case 4: playChoose()
        case 5: playPrivacy(now)
        case 6: playAsk()
        case 7: playSafety()
        case 8: playReady(now)
        default: break
        }
    }

    /// Next has its arrow, which ticks, and every couple of seconds it hops.
    private func nudge() async throws {
        cue = true
        if calm { return }
        var step = 0
        while true {
            if step % 5 == 0 {
                withAnimation(.easeOut(duration: 0.09)) { lift = -4 }
                try await pause(0.1)
                withAnimation(.easeIn(duration: 0.09)) { lift = 0 }
                try await pause(0.1)
                withAnimation(.easeOut(duration: 0.08)) { lift = -2 }
                try await pause(0.09)
                withAnimation(.easeIn(duration: 0.08)) { lift = 0 }
                try await pause(0.06)
            } else {
                try await pause(0.35)
            }
            tick.toggle()
            step += 1
        }
    }

    /// The bear waves, and its speech bubble types itself out.
    private func playWelcome(_ now: Date) {
        if calm {
            bubble = true
            typed = WelcomeStage.bubbleLetters
            return
        }
        script.bear.wave(3, at: now.addingTimeInterval(0.35), every: 5.4)
        spawn { [weak self] in
            guard let self else { return }
            try await self.pause(0.5)
            withAnimation(.easeOut(duration: 0.22)) { self.bubble = true }
            try await self.pause(0.3)
            for count in 1...WelcomeStage.bubbleLetters {
                self.typed = count
                try await self.pause(0.042)
            }
        }
    }

    /// The bear looks up and lets go of its phone.
    private func playLiftOff(_ now: Date) {
        script.bear.gaze = .up
        if calm { return }
        script.phoneAt = now.addingTimeInterval(0.1)
    }

    /// A time limit keeps coming back and keeps getting dismissed.
    private func playLimits() {
        if calm { return }
        spawn { [weak self] in
            guard let self else { return }
            try await self.pause(1.5)
            while true {
                self.ignoreLimit()
                try await self.pause(3.0)
            }
        }
    }

    /// The card's "Ignore Limit" button: the card drops away, and a new one arrives.
    func ignoreLimit() {
        guard shown == 2, !limitBusy else { return }
        if calm {
            ignored += 1
            return
        }
        limitBusy = true
        pressed = true
        script.bear.blink(at: Date().addingTimeInterval(0.13))
        spawn { [weak self] in
            guard let self else { return }
            try await self.pause(0.13)
            withAnimation(.easeIn(duration: 0.42)) { self.limit = .falling }
            self.ignored += 1
            try await self.pause(0.82)
            var quiet = Transaction()
            quiet.disablesAnimations = true
            withTransaction(quiet) {
                self.pressed = false
                self.limit = .above
            }
            try await self.pause(0.03)
            withAnimation(.easeOut(duration: 0.28)) { self.limit = .resting }
            self.limitBusy = false
        }
    }

    /// The key leaves your bear, flies across, and lands with the friend.
    private func playFriend(_ now: Date) {
        if calm {
            script.bear.key = .none
            script.friend.key = .held
            return
        }
        let toss = now.addingTimeInterval(0.55)
        let landed = toss.addingTimeInterval(0.9)
        script.tossAt = toss
        script.bear.key = .until(toss)
        script.friend.key = .from(landed)
        script.friend.hop(14, at: landed)
        script.burst(at: landed, x: 218, y: 182, count: 14, colors: WelcomeScript.gold)
        script.bear.wave(2, at: landed.addingTimeInterval(0.26))
    }

    /// Six tiles pop in, then a lock drops onto four of them.
    private func playChoose() {
        if calm {
            tiles = 6
            locked = Set(WelcomeStage.lockedTiles)
            hint = true
            return
        }
        spawn { [weak self] in
            guard let self else { return }
            for count in 1...6 {
                withAnimation(.easeOut(duration: 0.2)) { self.tiles = count }
                try await self.pause(0.07)
            }
            try await self.pause(0.38)
            for tile in WelcomeStage.lockedTiles {
                var next = self.locked
                next.insert(tile)
                withAnimation(.easeOut(duration: 0.18)) { self.locked = next }
                self.locks += 1
                try await self.pause(0.28)
            }
            try await self.pause(0.2)
            withAnimation(.easeOut(duration: 0.25)) { self.hint = true }
        }
    }

    /// Tapping a tile locks or unlocks it.
    func toggleTile(_ tile: Int) {
        guard shown == 4, tile < tiles else { return }
        var next = locked
        let locking = !next.contains(tile)
        if locking {
            next.insert(tile)
        } else {
            next.remove(tile)
        }
        withAnimation(calm ? nil : .easeOut(duration: 0.18)) { locked = next }
        locks += 1
        if locking && !calm {
            let x = 91 + Double(tile % 3) * 74 + 50
            let y = 120 + Double(tile / 3) * 74 + 50
            script.burst(at: Date(), x: x, y: y, count: 6, colors: [0xE6ECFB, 0xCBC3F0])
        }
    }

    /// On the keyholder's side the tiles turn blank, one after another.
    private func playPrivacy(_ now: Date) {
        if calm {
            blank = [true, true, true, true]
            return
        }
        script.friend.hop(10, at: now.addingTimeInterval(1.9))
        spawn { [weak self] in
            guard let self else { return }
            try await self.pause(0.65)
            for slot in 0..<4 {
                withAnimation(.easeIn(duration: 0.1)) { self.squashed[slot] = true }
                try await self.pause(0.11)
                self.blank[slot] = true
                withAnimation(.easeOut(duration: 0.1)) { self.squashed[slot] = false }
                try await self.pause(0.15)
            }
        }
    }

    /// A request goes over and an answer comes back, again and again.
    private func playAsk() {
        if calm { return }
        spawn { [weak self] in
            guard let self else { return }
            try await self.pause(0.45)
            while true {
                self.ask()
                try await self.pause(6.4)
            }
        }
    }

    /// The "Ask for 15 min" button. The answers alternate: time, then "Not now".
    func ask() {
        guard shown == 6, !asking else { return }
        let now = Date()
        let yes = nextAnswerYes
        nextAnswerYes.toggle()
        if calm {
            // A still: the answer is simply there.
            script.ask = WelcomeAsk(at: now.addingTimeInterval(-3), yes: yes)
            return
        }
        asking = true
        script.ask = WelcomeAsk(at: now, yes: yes)
        script.friend.hop(10, at: now.addingTimeInterval(1.09))
        if yes {
            script.bear.hop(14, at: now.addingTimeInterval(2.56))
            script.burst(at: now.addingTimeInterval(2.56), x: 100, y: 138, count: 12, colors: WelcomeScript.gold)
        } else {
            script.bear.blink(at: now.addingTimeInterval(2.56), for: 0.52)
        }
        spawn { [weak self] in
            guard let self else { return }
            try await self.pause(3.9)
            self.asking = false
        }
    }

    /// A wait drains away, then turns to "Unlocked". Then it starts again.
    private func playSafety() {
        if calm {
            // A still: the wait is over.
            script.waitAt = Date().addingTimeInterval(-4)
            return
        }
        spawn { [weak self] in
            guard let self else { return }
            while true {
                let now = Date()
                let done = now.addingTimeInterval(3.0)
                self.script.waitAt = now
                self.script.bear.hop(8, at: done)
                self.script.burst(at: done, x: 195, y: 160, count: 12, colors: [0x9DB8F2, 0xE6ECFB])
                try await self.pause(5.6)
            }
        }
    }

    /// Both bears wave.
    private func playReady(_ now: Date) {
        if calm { return }
        script.bear.wave(3, at: now.addingTimeInterval(0.15), every: 4.6)
        script.friend.wave(3, at: now.addingTimeInterval(0.43), every: 4.6)
    }

    // MARK: Housekeeping

    private func resetScene() {
        var quiet = Transaction()
        quiet.disablesAnimations = true
        withTransaction(quiet) {
            bubble = false
            typed = 0
            limit = .resting
            pressed = false
            ignored = 0
            tiles = 0
            locked = []
            hint = false
            blank = [false, false, false, false]
            squashed = [false, false, false, false]
            asking = false
        }
        limitBusy = false
        nextAnswerYes = true
        script.phoneAt = nil
        script.tossAt = nil
        script.ask = nil
        script.waitAt = nil
        script.bursts = []
    }

    private func spawn(_ work: @escaping @MainActor () async throws -> Void) {
        let task = Task { @MainActor in
            do {
                try await work()
            } catch {
                // Cancelled: the beat changed, or the welcome was closed.
            }
        }
        tasks.append(task)
    }

    private func pause(_ seconds: Double) async throws {
        try await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000))
    }

    private func stopTasks() {
        for task in tasks { task.cancel() }
        tasks.removeAll()
    }
}
