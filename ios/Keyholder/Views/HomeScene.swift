import SwiftUI

/// The life on the home screen: the bear on the ground, the owl in its tree,
/// and the small birds that cross the sky now and then. One object holds all
/// of it, so they can notice each other. The views tell it where things are
/// on screen, step it forward once per frame, and draw what it describes
/// (see HomeSceneViews.swift).
///
/// How often things happen: something small a few seconds after the screen
/// opens, on most visits, then roughly one event a minute. With Reduce Motion
/// on, everyone holds still, unless the person lets the scene move (SceneMotion).
final class HomeScene: ObservableObject {
    /// True while something is moving. The views redraw every frame then, and
    /// only a few times a second while everyone is just standing about.
    @Published private(set) var lively = false

    /// Seconds between redraws while nothing is moving: often enough for a blink to start on time.
    static let idleInterval = 0.1

    /// Reduce Motion (unless the person lets the scene move): everyone holds
    /// still and nothing is scheduled.
    var still = false {
        didSet { if still && !oldValue { holdStill() } }
    }

    /// The person has just let a still scene move: the bear waves at once,
    /// rather than leaving them to wait for the first event.
    func letMove() {
        still = false
        wave()
    }

    /// Up all night, dozing at dawn, asleep in its tree all day.
    private(set) var owlMood = OwlMood.awake
    /// The tree's inks in the sky's colours.
    private(set) var treeInks: [Character: Color] = [:]
    private var treeColors: [SkyColor] = []

    /// Called by the scenery view before each frame.
    func follow(_ look: SkyLook) {
        owlMood = look.owl
        if look.tree != treeColors {
            treeColors = look.tree
            treeInks = Self.inks(forTree: look.tree)
        }
    }

    // MARK: - Where things are

    /// Where the scenery sits on this screen. Everything behind the page (the
    /// tree, the owl, the birds) is placed in the points of the whole screen.
    struct Layout: Equatable {
        let size: CGSize
        let topInset: CGFloat
        /// The top of the grass.
        let groundTop: CGFloat
        /// Points per pixel for the tree, the owl and the birds: three on most
        /// phones, less where the screen is short, always whole screen pixels.
        let unit: CGFloat
        let displayScale: CGFloat

        init(size: CGSize, topInset: CGFloat, bottomInset: CGFloat, displayScale: CGFloat) {
            self.size = size
            self.topInset = topInset
            self.displayScale = displayScale
            groundTop = size.height - bottomInset - NightGround.height
            let fit = Self.treeFit(pageHeight: groundTop - topInset + NightGround.height)
            let pixels = (min(3, max(2, fit)) * displayScale).rounded(.down)
            unit = max(1, pixels) / displayScale
        }

        /// Points per pixel the tree has room for. It stands 161 pixels tall
        /// and has to end below the title and its line of text, which take
        /// about 247 points under the status bar.
        private static func treeFit(pageHeight: CGFloat) -> CGFloat {
            (pageHeight - NightGround.height - 247) / 161
        }

        /// A screen too short for the tree at its designed size (iPhone SE and
        /// mini): there its branches reach the words above the buttons.
        static func isShort(pageHeight: CGFloat) -> Bool {
            pageHeight > 0 && treeFit(pageHeight: pageHeight) < 3
        }

        /// The top-left corner of one of the tree's cells.
        func cell(_ column: CGFloat, _ row: CGFloat) -> CGPoint {
            CGPoint(x: (column - CGFloat(HomeTree.overhang)) * unit,
                    y: groundTop + (row - CGFloat(HomeTree.groundRow)) * unit)
        }

        /// A point of the 393 × 852 design's sky, spread over this screen's sky.
        func sky(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: x * size.width / 393, y: topInset + (y - 59) * (groundTop - topInset) / 731)
        }

        /// Sizes in the design were worked out with three points per pixel.
        var scale: CGFloat { unit / 3 }

        /// To the nearest whole screen pixel.
        func snap(_ value: CGFloat) -> CGFloat {
            (value * displayScale).rounded() / displayScale
        }
    }

    /// The owl's seat on its branch.
    struct Perch {
        /// The top-left corner of the sitting owl.
        let seat: CGPoint
        /// The top of the branch under its feet.
        let top: CGFloat
        /// The middle of the owl, across.
        let centre: CGFloat
        /// The middle of the flying owl at the moment it touches down.
        let hover: CGPoint

        init(_ layout: Layout) {
            let tree = HomeTree.shared
            seat = layout.cell(CGFloat(tree.perchColumn), CGFloat(tree.perchRow - 13))
            top = layout.cell(0, CGFloat(tree.perchRow)).y
            centre = seat.x + 6.5 * layout.unit
            hover = CGPoint(x: centre, y: top - 6.5 * layout.unit)
        }
    }

    /// The bear's strip of the page: he lives in the page's footer, not in the scenery.
    struct Stage {
        /// The top-left corner of the bear's usual spot, in the window.
        var home: CGPoint = .zero
        /// The strip's width: his spot, and the room to its right to walk in.
        var room: CGFloat = 0
        /// Points per pixel of the bear.
        var unit: CGFloat = 3.5
        /// How far the page has carried him above the ground.
        var lift: CGFloat = 0
        var known = false
    }

    private(set) var layout: Layout?
    /// The scenery's top-left corner in the window, so the bear (in the page)
    /// and the birds (behind it) can find each other.
    private(set) var sceneryOrigin: CGPoint = .zero
    private(set) var stage = Stage()
    /// The stretch of open sky between the page's top and bottom parts, in the window.
    private var openSkyTop: CGFloat?
    private var openSkyBottom: CGFloat?

    func place(_ layout: Layout, origin: CGPoint) {
        sceneryOrigin = origin
        guard layout != self.layout else { return }
        self.layout = layout
        // Anything in flight was heading for the old screen.
        birds.removeAll()
        bits.removeAll { $0.layer == .sky }
        if owl.state != .perched && owl.state != .away { owl = Owl() }
    }

    func placeBear(home: CGPoint, room: CGFloat, unit: CGFloat, lift: CGFloat) {
        stage = Stage(home: home, room: room, unit: unit, lift: lift, known: true)
        // Don't wait for the next slow tick to notice he has left the ground.
        if lift > 0.5 && !still { want(true) }
    }

    func markOpenSky(top: Bool, at y: CGFloat) {
        guard (top ? openSkyTop : openSkyBottom) != y else { return }
        if top { openSkyTop = y } else { openSkyBottom = y }
        // Moving, the next frame reads it. Held still, nothing redraws by
        // itself, so the owl wouldn't notice it has room again (or lost it).
        if still { redrawSoon() }
    }

    private var redrawPending = false

    /// Called while a view is being drawn, so the redraw waits for the next turn.
    private func redrawSoon() {
        guard !redrawPending else { return }
        redrawPending = true
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.redrawPending = false
            self.objectWillChange.send()
        }
    }

    /// The owl only sits where the page leaves it clear: on a crowded page a
    /// card or a button would cover half of it.
    var owlHasRoom: Bool {
        guard let layout = layout, let top = openSkyTop, let bottom = openSkyBottom else { return true }
        let perch = Perch(layout)
        return perch.seat.y + sceneryOrigin.y - 6 >= top && perch.top + sceneryOrigin.y + 6 <= bottom
    }

    // MARK: - The cast

    struct Bear {
        enum Mode { case idle, walk, air, land, dizzy, wave }
        enum Step {
            case walk(to: CGFloat)
            /// Stops and looks about.
            case pause(CGFloat)
            /// Out of sight for a while.
            case wait(CGFloat)
        }

        /// From his usual spot, in points: positive is to the right.
        var x: CGFloat = 0
        var mode = Mode.idle
        /// Seconds in the current mode, or the current step of a walk.
        var t: CGFloat = 0
        var lift: CGFloat = 0
        /// The highest he got on this flight.
        var peak: CGFloat = 0
        var plan: [Step] = []
        var resumeWalk = false
        var blink: CGFloat = 0
        var blinkIn: CGFloat = 2.2
        var glance: BearArt.Eyes?
        var glanceIn: CGFloat = 6
        var glanceFor: CGFloat = 0
        /// Shifting his weight from foot to foot.
        var shift: CGFloat = 0
        var sweatIn: CGFloat = 0
        var dizzyFor: CGFloat = 0
    }

    /// How the bear is drawn this frame. Offsets are in his own pixels.
    struct BearPose {
        var legs = BearArt.Legs.stand
        var leftArm = BearArt.Arm.down
        var rightArm = BearArt.Arm.down
        var eyes = BearArt.Eyes.open
        var mouthOpen = false
        var bang = false
        var stars = false
        var shiftX = 0
        var shiftY = 0
        var headX = 0
        var headY = 0
        var leftArmY = 0
        var rightArmY = 0
    }

    struct Owl {
        enum State { case perched, crouch, out, back, landing, away }

        var state = State.perched
        var t: CGFloat = 0
        var blink: CGFloat = 0
        var blinkIn: CGFloat = 3
        /// Where the pupils point: -1, 0 or 1 each way.
        var gazeX = 0
        var gazeY = 0
        /// The head leans a pixel left or right.
        var tilt = 0
        var glanceIn: CGFloat = 5
        var glanceFor: CGFloat = 0
        /// The middle of the owl while it flies.
        var position: CGPoint = .zero
        var path: FlightPath?
        var travelled: CGFloat = 0
        var flap: CGFloat = 0
        /// Ducking as it takes off or settles.
        var crouch: CGFloat = 0
        var awayFor: CGFloat = 0
        var startled: CGFloat = 0
    }

    struct Bird {
        var golden: Bool
        var path: FlightPath
        var speed: CGFloat
        var travelled: CGFloat = 0
        var t: CGFloat = 0
        var position = CGPoint(x: -99, y: -99)
        var facingLeft = false
        var wings = BirdArt.Wings.level
        var sparkIn: CGFloat = 0
        var done = false
    }

    /// Dust, sweat and sparkles.
    struct Bit {
        /// Sky bits are placed like the birds; bear bits from the top-left of his usual spot.
        enum Layer { case sky, bear }

        var layer: Layer
        var x: CGFloat
        var y: CGFloat
        var vx: CGFloat
        var vy: CGFloat
        var gravity: CGFloat
        var life: CGFloat
        var size: CGFloat
        var color: Color
        var fades = false
        var shrinks = false
        var age: CGFloat = 0
    }

    private(set) var bear = Bear()
    private(set) var owl = Owl()
    private(set) var birds: [Bird] = []
    private(set) var bits: [Bit] = []
    /// Per clump of leaves: seconds of rustling left, and the wait before it starts.
    private(set) var leafShake = [CGFloat](repeating: 0, count: HomeTree.shared.clumps.count)
    private var leafDelay = [CGFloat](repeating: 0, count: HomeTree.shared.clumps.count)
    private var gustIn: CGFloat = 9

    // MARK: - Time

    private var lastTick: Date?
    /// The next thing to happen: a hello soon after opening, then about one a minute.
    private var nextEventIn = between(1.6, 3.2)
    private var hello = true
    private var lastEvent = Event.bird

    private enum Event { case bird, walk, owl }

    /// Called once per frame by whichever view draws first; a second call for
    /// the same moment does nothing.
    func advance(to date: Date) {
        guard !still else { return }
        guard let last = lastTick else {
            lastTick = date
            return
        }
        let elapsed = date.timeIntervalSince(last)
        guard elapsed > 0 else { return }
        lastTick = date
        if elapsed > 20 { newVisit() }
        // A long gap is the screen having been away, not time to catch up on.
        let dt: CGFloat = elapsed > 0.25 ? 1.0 / 60 : CGFloat(elapsed)
        schedule(dt)
        stepBear(dt)
        stepOwl(dt)
        stepBirds(dt)
        stepLeaves(dt)
        stepBits(dt)
        noteActivity(dt)
    }

    /// Back after a while: everyone is where they belong, and a hello is due.
    private func newVisit() {
        tidy()
        hello = true
        nextEventIn = between(1.6, 3.2)
    }

    private func holdStill() {
        tidy()
        lastTick = nil
        want(false)
    }

    private func tidy() {
        birds.removeAll()
        bits.removeAll()
        bear = Bear()
        owl = Owl()
        for i in leafShake.indices {
            leafShake[i] = 0
            leafDelay[i] = 0
        }
    }

    private func schedule(_ dt: CGFloat) {
        nextEventIn -= dt
        guard nextEventIn <= 0 else { return }
        nextEventIn = between(45, 75)
        if hello {
            hello = false
            // Some visits stay quiet.
            if chance(0.15) { return }
            if chance(0.65) || !startStroll() { sendBird() }
            return
        }
        // Birds may follow birds; a walk or an owl flight doesn't repeat straight away.
        let all: [Event] = [.bird, .bird, .bird, .walk, .walk, .owl]
        let previous = lastEvent
        let options = all.filter { $0 == .bird || $0 != previous }
        let choice = options.randomElement() ?? .bird
        lastEvent = choice
        switch choice {
        case .bird:
            sendBird()
        case .walk:
            if !startStroll() { sendBird() }
        case .owl:
            if !owlLeaves() { sendBird() }
        }
    }

    // Redrawing every frame is only worth it while something moves.
    private var calm: CGFloat = 0
    private var wanted = false
    private var publishing = false

    private func noteActivity(_ dt: CGFloat) {
        var busy = !birds.isEmpty || !bits.isEmpty
        busy = busy || bear.mode != .idle || bear.lift > 0 || bear.shift > 0 || bear.blink > 0
        busy = busy || (owl.state != .perched && owl.state != .away)
        // Its blinks only run down on the branch, so they only count there.
        busy = busy || owl.crouch > 0 || (owl.state == .perched && (owl.blink > 0 || owl.startled > 0))
        busy = busy || leafShake.contains { $0 > 0 }
        if busy { calm = 0 } else { calm += dt }
        want(busy || calm < 0.4)
    }

    /// `lively` is read by the views, so it changes between frames, never during one.
    private func want(_ value: Bool) {
        wanted = value
        guard value != lively, !publishing else { return }
        publishing = true
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.publishing = false
            if self.lively != self.wanted { self.lively = self.wanted }
        }
    }

    // MARK: - The bear

    /// How far off the ground, in points, before he notices, starts to flail, and panics outright.
    private static let wiggle: CGFloat = 3
    private static let flail: CGFloat = 30
    private static let panic: CGFloat = 85
    /// Walking speed, in points a second.
    private static let stroll: CGFloat = 30

    private var bearWidth: CGFloat { CGFloat(BearArt.width) * stage.unit }

    /// The thing in the sky worth looking at: a small bird, or the owl in flight.
    private var watched: CGPoint? {
        if let bird = birds.first { return bird.position }
        switch owl.state {
        case .out, .back, .landing: return owl.position
        default: return nil
        }
    }

    var bearPose: BearPose {
        var pose = BearPose()
        if still { return pose }
        let t = bear.t
        var looksAbout = false

        switch bear.mode {
        case .air:
            pose.eyes = .wide
            if bear.lift < Self.flail {
                // Startled: feet paddle, arms twitch.
                let odd = Int(t / 0.11) % 2 == 1
                pose.legs = odd ? .stepLeft : .stepRight
                pose.leftArm = odd ? .half : .down
                pose.rightArm = pose.leftArm
            } else if bear.lift < Self.panic {
                // Flailing, faster the higher he goes.
                let k = (bear.lift - Self.flail) / (Self.panic - Self.flail)
                let odd = Int(t / (0.13 - 0.04 * k)) % 2 == 1
                pose.legs = odd ? .kickLeft : .kickRight
                pose.leftArm = odd ? .out : .down
                pose.rightArm = odd ? .down : .out
                pose.mouthOpen = true
            } else {
                // Full panic.
                let frame = Int(t / 0.07)
                let odd = frame % 2 == 1
                let legs: [BearArt.Legs] = [.kickLeft, .spread, .kickRight, .dangle]
                pose.legs = legs[frame % 4]
                pose.leftArm = odd ? .high : .out
                pose.rightArm = odd ? .out : .high
                pose.shiftX = [-1, 0, 1, 0][frame % 4]
                pose.mouthOpen = true
                pose.bang = true
            }
        case .land:
            pose.legs = .squash
            pose.headY = 1
            pose.leftArm = .half
            pose.rightArm = .half
            pose.eyes = .shut
        case .dizzy:
            let eyes: [BearArt.Eyes] = [.dizzy0, .dizzy1, .dizzy2, .dizzy3]
            pose.eyes = eyes[Int(t / 0.11) % 4]
            pose.headX = [-1, 0, 1, 0][Int(t / 0.22) % 4]
            pose.stars = true
        case .wave:
            pose.leftArm = Int(t / 0.16) % 2 == 1 ? .high : .out
            pose.eyes = .happy
            // A little hop as he starts.
            pose.shiftY = t < 0.1 ? -2 : (t < 0.18 ? -1 : 0)
        case .walk:
            switch bear.plan.first {
            case .walk(let to)?:
                // A front-facing waddle: he bobs, leans his head the way he is going, and swings his arms.
                let right = to >= bear.x
                let frame = Int(t / 0.15) % 4
                let legs: [BearArt.Legs] = [.stepLeft, .stand, .stepRight, .stand]
                pose.legs = legs[frame]
                pose.shiftY = frame % 2 == 1 ? 0 : -1
                pose.headX = right ? 1 : -1
                pose.eyes = right ? .right : .left
                pose.leftArmY = frame == 0 ? -1 : 0
                pose.rightArmY = frame == 2 ? -1 : 0
            case .pause?:
                let eyes: [BearArt.Eyes] = [.left, .open, .right, .open, .up]
                pose.eyes = eyes[Int(t / 0.55) % 5]
                looksAbout = true
            default:
                break
            }
        case .idle:
            if bear.shift > 0 { pose.legs = bear.shift > 0.18 ? .stepLeft : .stepRight }
            if let glance = bear.glance { pose.eyes = glance }
            looksAbout = true
        }

        // Watching a bird go by.
        if looksAbout, let target = watched {
            let eye = stage.home.x - sceneryOrigin.x + bear.x + bearWidth * 0.4
            let dx = target.x - eye
            pose.eyes = dx < -70 ? .upLeft : (dx > 70 ? .upRight : .up)
        }
        if bear.blink > 0 && (bear.mode == .idle || bear.mode == .walk) { pose.eyes = .shut }
        return pose
    }

    /// A tap on his strip of the page, `x` from its left edge.
    func tap(x: CGFloat) {
        guard x >= bear.x - 8, x <= bear.x + bearWidth + 8 else { return }
        wave()
    }

    func wave() {
        guard !still else { return }
        switch bear.mode {
        case .air, .land, .dizzy, .wave:
            return
        case .idle, .walk:
            bear.resumeWalk = bear.mode == .walk
            bear.mode = .wave
            bear.t = 0
            want(true)
        }
    }

    /// Off for a walk: to the right and back, off the left edge and back, or both.
    @discardableResult
    private func startStroll() -> Bool {
        guard !still, stage.known, bear.mode == .idle, bear.lift <= 0 else { return false }
        // As far right as the strip goes, and out of sight past the left edge of the screen.
        let limit = stage.room - bearWidth
        let offLeft = -(stage.home.x - sceneryOrigin.x) - bearWidth - 14
        let right: [Bear.Step] = [.walk(to: between(max(limit - 34, limit * 0.6), limit)), .pause(between(1.4, 2.6))]
        let left: [Bear.Step] = [.walk(to: offLeft), .wait(between(2.2, 4.5))]
        let home: [Bear.Step] = [.walk(to: 0)]
        let roll = CGFloat.random(in: 0..<1)
        if limit < 24 || (roll >= 0.5 && roll < 0.8) {
            bear.plan = left + home
        } else if roll < 0.5 {
            bear.plan = right + home
        } else {
            bear.plan = right + left + home
        }
        bear.mode = .walk
        bear.t = 0
        return true
    }

    /// Back on his feet. If he was out for a walk, he heads home.
    private func settle() {
        bear.t = 0
        if abs(bear.x) > 1 {
            bear.plan = [.pause(0.5), .walk(to: 0)]
            bear.mode = .walk
        } else {
            bear.plan = []
            bear.mode = .idle
        }
    }

    private func stepBear(_ dt: CGFloat) {
        let unit = stage.unit
        // On the ground the measured lift is only about zero.
        bear.lift = stage.known && stage.lift > 0.5 ? stage.lift : 0
        bear.t += dt

        if bear.lift > Self.wiggle && bear.mode != .air {
            bear.mode = .air
            bear.t = 0
            bear.peak = 0
        }
        if bear.mode == .air {
            bear.peak = max(bear.peak, bear.lift)
            if bear.lift >= Self.panic {
                // Drops of sweat fly off his head.
                bear.sweatIn -= dt
                if bear.sweatIn <= 0 {
                    bear.sweatIn = 0.16
                    let side: CGFloat = Bool.random() ? -1 : 1
                    bits.append(Bit(layer: .bear, x: bear.x + (side < 0 ? 2 : 21) * unit, y: 3 * unit,
                                    vx: side * between(30, 55), vy: -between(35, 60), gravity: 190,
                                    life: 0.38, size: unit, color: PixelStamp.color("x")))
                }
            }
            if bear.lift < 0.6 {
                // Thud. From any real height, dust puffs out from under his feet.
                bear.mode = .land
                bear.t = 0
                if bear.peak > 14 {
                    let feet = CGFloat(BearArt.height) * unit
                    for side: CGFloat in [-1, 1] {
                        for i in 0..<3 {
                            bits.append(Bit(layer: .bear, x: bear.x + (side < 0 ? 0 : 22) * unit,
                                            y: feet - (1.3 + CGFloat(i) * 0.5) * unit,
                                            vx: side * between(40, 105), vy: -between(8, 40), gravity: 70,
                                            life: between(0.34, 0.55), size: unit, color: PixelStamp.color("q"),
                                            shrinks: true))
                        }
                    }
                }
            }
            return
        }

        bear.blinkIn -= dt
        if bear.blinkIn <= 0 {
            bear.blink = 0.13
            bear.blinkIn = between(2.4, 6)
        }
        bear.blink = max(0, bear.blink - dt)

        switch bear.mode {
        case .air:
            break
        case .land:
            if bear.t > 0.15 {
                if bear.peak > 14 {
                    // The higher the drop, the longer he sees stars.
                    bear.mode = .dizzy
                    bear.t = 0
                    bear.dizzyFor = min(1.5, max(0.7, 0.5 + bear.peak / 130))
                } else {
                    settle()
                }
            }
        case .dizzy:
            if bear.t > bear.dizzyFor {
                bear.blink = 0.16
                settle()
            }
        case .wave:
            if bear.t > 1.3 {
                bear.mode = bear.resumeWalk && !bear.plan.isEmpty ? .walk : .idle
                bear.t = 0
            }
        case .walk:
            switch bear.plan.first {
            case .walk(let to)?:
                let direction: CGFloat = to > bear.x ? 1 : (to < bear.x ? -1 : 0)
                bear.x += direction * Self.stroll * dt
                let arrived = direction == 0 || (direction > 0 ? bear.x >= to : bear.x <= to)
                if arrived {
                    bear.x = to
                    bear.plan.removeFirst()
                    bear.t = 0
                }
            case .pause(let left)?:
                if left <= dt {
                    bear.plan.removeFirst()
                    bear.t = 0
                } else {
                    bear.plan[0] = .pause(left - dt)
                }
            case .wait(let left)?:
                if left <= dt {
                    bear.plan.removeFirst()
                    bear.t = 0
                } else {
                    bear.plan[0] = .wait(left - dt)
                }
            case nil:
                break
            }
            if bear.plan.isEmpty {
                bear.mode = .idle
                bear.t = 0
                bear.blink = 0.13
            }
        case .idle:
            // Small signs of life while he stands: a shuffle of the feet, a glance to the side.
            bear.shift = max(0, bear.shift - dt)
            bear.glanceIn -= dt
            if bear.glanceIn <= 0 {
                bear.glanceIn = between(5, 10)
                if chance(0.45) {
                    bear.shift = 0.36
                } else {
                    bear.glance = Bool.random() ? .left : .right
                    bear.glanceFor = between(0.7, 1.3)
                }
            }
            if bear.glance != nil {
                bear.glanceFor -= dt
                if bear.glanceFor <= 0 { bear.glance = nil }
            }
        }
    }

    // MARK: - The owl

    /// The owl lives on its branch. Now and then it flies a loop and leaves; later it comes home.
    @discardableResult
    private func owlLeaves() -> Bool {
        // A sleeping owl stays put; the birds have the sky.
        guard !still, layout != nil, owl.state == .perched, owlMood != .asleep else { return false }
        owl.state = .crouch
        owl.t = 0
        return true
    }

    private func owlReturns(_ layout: Layout) {
        let perch = Perch(layout)
        let s = layout.scale
        var stops: [CGPoint]
        if chance(0.6) {
            stops = [CGPoint(x: layout.size.width + 60, y: layout.sky(0, between(160, 300)).y),
                     layout.sky(between(240, 300), between(180, 260))]
        } else {
            stops = [CGPoint(x: -60, y: layout.sky(0, between(120, 240)).y),
                     layout.sky(between(70, 130), between(190, 270)),
                     layout.sky(between(220, 280), between(250, 330))]
        }
        stops.append(CGPoint(x: perch.centre + 78 * s, y: perch.top - 96 * s))
        stops.append(CGPoint(x: perch.centre + 22 * s, y: perch.top - 62 * s))
        stops.append(CGPoint(x: perch.hover.x, y: perch.hover.y - 26 * s))
        owl.path = FlightPath(through: stops)
        owl.travelled = 0
        owl.position = stops[0]
        owl.state = .back
        owl.t = 0
    }

    /// Clumps of leaves rustle: one limb's, as the owl pushes off it, or all of them in a gust.
    private func shake(_ limb: HomeTree.Limb?, strength: CGFloat = 1) {
        for (index, clump) in HomeTree.shared.clumps.enumerated() {
            guard limb == nil || clump.limb == limb else { continue }
            leafShake[index] = 0.5 * strength
            // A gust travels down the tree; a limb shakes from the trunk outward.
            leafDelay[index] = limb == nil
                ? max(0, CGFloat(clump.row * 3 - 20) / 900) + between(0, 0.12)
                : CGFloat(index) * 0.03
        }
    }

    private func stepOwl(_ dt: CGFloat) {
        guard let layout = layout else { return }
        let perch = Perch(layout)
        let s = layout.scale
        owl.t += dt
        owl.flap += dt

        switch owl.state {
        case .perched:
            if !owlHasRoom {
                // The page has grown over its seat. Fresh from landing (or from
                // opening the screen) it is simply not there; otherwise it flies off.
                if owl.t < 0.5 {
                    owl.state = .away
                    owl.awayFor = between(3, 6)
                } else {
                    owl.state = .crouch
                }
                owl.t = 0
                break
            }
            if owlMood == .asleep {
                // Eyes shut, head still: nothing wakes it but its seat being covered.
                owl.blink = 0
                owl.gazeX = 0
                owl.gazeY = 0
                owl.tilt = 0
                break
            }
            owl.blinkIn -= dt
            if owl.blinkIn <= 0 {
                owl.blink = 0.15
                owl.blinkIn = between(3, 7)
            }
            owl.blink = max(0, owl.blink - dt)

            // It stares at the bear when he floats, and follows a bird going by.
            var target = watched
            let stares = bear.mode == .air
            if stares {
                target = CGPoint(x: stage.home.x - sceneryOrigin.x + bear.x + bearWidth / 2,
                                 y: stage.home.y - sceneryOrigin.y + 20)
            }
            if let target = target {
                let dx = target.x - perch.centre
                let dy = target.y - (perch.seat.y + 16 * s)
                owl.gazeX = dx < -34 ? -1 : (dx > 34 ? 1 : 0)
                owl.gazeY = dy < -28 ? -1 : (dy > 28 ? 1 : 0)
                owl.tilt = stares ? (dx < 0 ? -1 : 1) : 0
                if stares {
                    owl.startled = 0.9
                    owl.blink = 0
                }
                owl.glanceFor = 0.4
            } else {
                if owl.startled > 0 {
                    // Two slow blinks once the fuss is over.
                    owl.startled -= dt
                    if owl.startled > 0.62 || (owl.startled > 0.2 && owl.startled < 0.38) { owl.blink = 0.05 }
                }
                owl.glanceFor -= dt
                if owl.glanceFor <= 0 {
                    owl.gazeX = 0
                    owl.gazeY = 0
                    owl.tilt = 0
                }
                owl.glanceIn -= dt
                if owl.glanceIn <= 0 {
                    owl.glanceIn = between(4.5, 9)
                    owl.gazeX = Bool.random() ? -1 : 1
                    owl.gazeY = chance(0.3) ? 1 : 0
                    owl.tilt = chance(0.35) ? owl.gazeX : 0
                    owl.glanceFor = between(0.9, 1.8)
                }
            }

        case .crouch:
            if owl.t > 0.28 {
                // Up off the branch, a loop over the sky, then out one side.
                var stops: [CGPoint] = [
                    perch.hover,
                    CGPoint(x: perch.centre + 34 * s, y: perch.top - 80 * s),
                    layout.sky(between(250, 310), between(250, 320)),
                    layout.sky(between(200, 260), between(120, 165)),
                    layout.sky(between(80, 130), between(170, 235)),
                ]
                if chance(0.6) {
                    stops.append(layout.sky(between(220, 290), between(300, 370)))
                    stops.append(CGPoint(x: layout.size.width + 60, y: layout.sky(0, between(200, 320)).y))
                } else {
                    stops.append(layout.sky(between(40, 80), between(95, 130)))
                    stops.append(CGPoint(x: -60, y: layout.sky(0, between(60, 150)).y))
                }
                owl.path = FlightPath(through: stops)
                owl.travelled = 0
                owl.position = perch.hover
                owl.state = .out
                owl.t = 0
                shake(.perch)
            }

        case .out, .back:
            guard var path = owl.path else {
                owl = Owl()
                break
            }
            // A little faster on the way down, slower climbing.
            let here = path.sample(owl.travelled)
            owl.travelled += 96 * min(1.35, max(0.7, 1 + here.dive * 0.35)) * dt
            owl.position = path.sample(owl.travelled).point
            owl.path = path
            if owl.travelled >= path.total {
                if owl.state == .out {
                    owl.state = .away
                    owl.awayFor = between(28, 50)
                } else {
                    owl.state = .landing
                }
                owl.t = 0
            }

        case .landing:
            let k = min(1, owl.t / 0.42)
            owl.position = CGPoint(x: perch.hover.x, y: perch.hover.y - 26 * s * (1 - k))
            if k >= 1 {
                owl.state = .perched
                owl.t = 0
                owl.crouch = 0.14
                owl.blinkIn = 0.5
                owl.gazeX = 0
                owl.gazeY = 0
                owl.tilt = 0
                shake(.perch)
            }

        case .away:
            if owl.t > owl.awayFor && owlHasRoom { owlReturns(layout) }
        }
        owl.crouch = max(0, owl.crouch - dt)
    }

    // MARK: - The small birds

    /// A small pale songbird, or one time in six a golden one: a lucky sighting.
    private func sendBird() {
        guard !still, let layout = layout else { return }
        let golden = chance(1.0 / 6)
        birds.append(Bird(golden: golden, path: birdPath(layout), speed: golden ? 132 : 122))
    }

    /// Wandering swoops: in from one side, a few lazy curves, sometimes a loop,
    /// and out another side or over the top. The birds never land.
    private func birdPath(_ layout: Layout) -> FlightPath {
        // Worked out on the 393-point-wide design, then spread over this screen's sky.
        let width: CGFloat = 393
        let direction: CGFloat = Bool.random() ? 1 : -1
        let from: CGFloat = direction > 0 ? -36 : width + 36
        let to: CGFloat = direction > 0 ? width + 36 : -36
        var high = Bool.random()
        var stops: [CGPoint] = [CGPoint(x: from, y: between(140, 440))]
        let swoops = Bool.random() ? 2 : 3
        let loopAt = chance(0.45) ? Int.random(in: 0..<swoops) : -1
        for i in 0..<swoops {
            high.toggle()
            let x = from + (to - from) * CGFloat(i + 1) / CGFloat(swoops + 1) + between(-30, 30)
            let y = high ? between(100, 230) : between(330, 560)
            stops.append(CGPoint(x: x, y: y))
            if i == loopAt {
                let radius = between(30, 48)
                for turn: CGFloat in [0.5, 1, 1.5, 2] {
                    let angle = turn * .pi
                    stops.append(CGPoint(x: x + direction * radius * sin(angle), y: y - radius + radius * cos(angle)))
                }
            }
        }
        if chance(0.25) {
            stops.append(CGPoint(x: from + (to - from) * 0.8 + between(-40, 40), y: -40))
        } else {
            stops.append(CGPoint(x: to, y: between(120, 460)))
        }
        return FlightPath(through: stops.map { layout.sky($0.x, $0.y) })
    }

    private func stepBirds(_ dt: CGFloat) {
        guard !birds.isEmpty else { return }
        let unit = layout?.unit ?? 3
        for i in birds.indices {
            var bird = birds[i]
            bird.t += dt
            // Quicker in a dive, slower on the climb.
            let here = bird.path.sample(bird.travelled)
            bird.travelled += bird.speed * min(1.5, max(0.62, 1 + here.dive * 0.5)) * dt
            let now = bird.path.sample(bird.travelled)
            bird.position = now.point
            if abs(now.heading) > 0.2 { bird.facingLeft = now.heading < 0 }
            // Glide on the way down, beat harder on the way up.
            if now.dive > 0.42 {
                bird.wings = .level
            } else {
                let beat: CGFloat = now.dive < -0.3 ? 0.075 : 0.1
                bird.wings = Int(bird.t / beat) % 2 == 1 ? .up : .down
            }
            if bird.golden {
                // A trail of sparkles.
                bird.sparkIn -= dt
                if bird.sparkIn <= 0 {
                    bird.sparkIn = 0.07
                    let behind: CGFloat = bird.facingLeft ? 12 : -12
                    bits.append(Bit(layer: .sky, x: bird.position.x + behind + between(-3, 3),
                                    y: bird.position.y + between(-4, 5), vx: 0, vy: 9, gravity: 0,
                                    life: 0.55, size: unit, color: PixelStamp.color("y"), fades: true))
                }
            }
            bird.done = bird.travelled >= bird.path.total
            birds[i] = bird
        }
        birds.removeAll { $0.done }
    }

    // MARK: - Leaves, dust, sweat and sparkles

    private func stepLeaves(_ dt: CGFloat) {
        gustIn -= dt
        if gustIn <= 0 {
            gustIn = between(14, 30)
            shake(nil, strength: 0.8)
        }
        for i in leafShake.indices {
            if leafDelay[i] > 0 {
                leafDelay[i] -= dt
            } else {
                leafShake[i] = max(0, leafShake[i] - dt)
            }
        }
    }

    /// Whether a clump is a cell to the right this frame.
    func leafSways(_ index: Int) -> Bool {
        guard !still, leafShake[index] > 0, leafDelay[index] <= 0 else { return false }
        return Int(leafShake[index] / 0.09) % 2 == 1
    }

    private func stepBits(_ dt: CGFloat) {
        guard !bits.isEmpty else { return }
        for i in bits.indices {
            bits[i].age += dt
            bits[i].vy += bits[i].gravity * dt
            bits[i].x += bits[i].vx * dt
            bits[i].y += bits[i].vy * dt
        }
        bits.removeAll { $0.age >= $0.life }
    }
}

// MARK: - Flight paths

/// A smooth curve through a few points, walked at a chosen speed.
struct FlightPath {
    private var points: [CGPoint] = []
    /// Distance along the curve to each point.
    private var lengths: [CGFloat] = []
    private var cursor = 0

    var total: CGFloat { lengths.last ?? 0 }

    /// A Catmull-Rom spline through `stops`, cut into steps of about `step` points.
    init(through stops: [CGPoint], step: CGFloat = 5) {
        guard let first = stops.first, let last = stops.last else { return }
        let p = [first] + stops + [last]
        if p.count >= 4 {
            for i in 1..<(p.count - 2) {
                let p0 = p[i - 1]
                let p1 = p[i]
                let p2 = p[i + 1]
                let p3 = p[i + 2]
                let pieces = max(2, Int((hypot(p2.x - p1.x, p2.y - p1.y) / step).rounded(.up)))
                for j in 0..<pieces {
                    let t = CGFloat(j) / CGFloat(pieces)
                    points.append(CGPoint(x: Self.curve(p0.x, p1.x, p2.x, p3.x, t),
                                          y: Self.curve(p0.y, p1.y, p2.y, p3.y, t)))
                }
            }
        }
        points.append(last)
        var length: CGFloat = 0
        lengths.append(0)
        for i in 1..<max(1, points.count) {
            length += hypot(points[i].x - points[i - 1].x, points[i].y - points[i - 1].y)
            lengths.append(length)
        }
    }

    private static func curve(_ a: CGFloat, _ b: CGFloat, _ c: CGFloat, _ d: CGFloat, _ t: CGFloat) -> CGFloat {
        let t2 = t * t
        let t3 = t2 * t
        let linear: CGFloat = (c - a) * t
        let square: CGFloat = (2 * a - 5 * b + 4 * c - d) * t2
        let cubic: CGFloat = (3 * b - a - 3 * c + d) * t3
        return 0.5 * (2 * b + linear + square + cubic)
    }

    /// Where the curve is after `distance` points, how steeply it is heading
    /// down there (negative is climbing) and how much to the right (negative is left).
    mutating func sample(_ distance: CGFloat) -> (point: CGPoint, dive: CGFloat, heading: CGFloat) {
        guard points.count > 1 else { return (points.first ?? .zero, 0, 0) }
        let s = min(max(distance, 0), total)
        var i = min(cursor, lengths.count - 2)
        while i < lengths.count - 2 && lengths[i + 1] < s { i += 1 }
        while i > 0 && lengths[i] > s { i -= 1 }
        cursor = i
        let a = points[i]
        let b = points[i + 1]
        let span = lengths[i + 1] - lengths[i]
        let piece = span > 0 ? span : 1
        let t = (s - lengths[i]) / piece
        let point = CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
        return (point, (b.y - a.y) / piece, (b.x - a.x) / piece)
    }
}

// MARK: - Chance

private func between(_ low: CGFloat, _ high: CGFloat) -> CGFloat {
    low < high ? CGFloat.random(in: low...high) : low
}

private func chance(_ probability: CGFloat) -> Bool {
    CGFloat.random(in: 0..<1) < probability
}
