import SwiftUI

// The home screen's living scene is drawn in three places:
//
//  • the tree's trunk and branches never move, so `NightSky` draws them once,
//    under the ground (`HomeScene.drawWood`);
//  • leaves, the owl and the birds are `HomeScenery`, a layer between the sky
//    and the page, so the page's cards and buttons cover them like they cover
//    the clouds;
//  • the bear is `BearStage`, part of the page's footer, so scrolling past the
//    end of the page still lifts him off the ground. That is when he panics.

/// Leaves, the owl and the small birds, across the whole screen behind the page.
struct HomeScenery: View {
    @ObservedObject var scene: HomeScene

    @EnvironmentObject private var state: AppState
    @Environment(\.displayScale) private var displayScale
    @Environment(\.sceneHoldsStill) private var sceneHoldsStill
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.skyLook) private var look

    /// Reduce Motion (unless the person lets the scene move), or a store
    /// screenshot: the bear at home, the owl on its branch.
    private var holdsStill: Bool {
        #if DEBUG
        if state.storeShot != nil { return true }
        #endif
        return sceneHoldsStill
    }

    var body: some View {
        // Nothing moves while the screen is covered or the app is in the background.
        let paused = sceneHoldsStill || scenePhase != .active || !state.path.isEmpty || state.sheet != nil
        GeometryReader { geo in
            let insets = geo.safeAreaInsets
            let frame = geo.frame(in: .global)
            // The canvas reaches under the status bar and the home indicator, like the sky.
            let origin = CGPoint(x: frame.minX - insets.leading, y: frame.minY - insets.top)
            TimelineView(.animation(minimumInterval: scene.lively ? nil : HomeScene.idleInterval, paused: paused)) { timeline in
                Canvas { context, size in
                    scene.still = holdsStill
                    scene.follow(look)
                    scene.place(HomeScene.Layout(size: size, topInset: insets.top, bottomInset: insets.bottom,
                                                 displayScale: displayScale),
                                origin: origin)
                    scene.advance(to: timeline.date)
                    scene.drawScenery(in: &context)
                }
            }
            .ignoresSafeArea()
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The bear's strip of the home footer: his usual spot at its left end, and
/// the rest of its width to walk in. It takes the place of the still drawing,
/// with the same size and position.
struct BearStage: View {
    @ObservedObject var scene: HomeScene
    /// From the bottom of this strip to the bottom of the page's content.
    var bottomGap: CGFloat

    @EnvironmentObject private var state: AppState
    @Environment(\.displayScale) private var displayScale
    @Environment(\.sceneHoldsStill) private var sceneHoldsStill
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.nightPageHeight) private var pageHeight

    /// Reduce Motion (unless the person lets the scene move), or a store
    /// screenshot: the bear at home, the owl on its branch.
    private var holdsStill: Bool {
        #if DEBUG
        if state.storeShot != nil { return true }
        #endif
        return sceneHoldsStill
    }

    /// Where the strip is right now.
    private struct Spot {
        /// Its top-left corner in the window.
        var corner: CGPoint
        /// How far the page has been pulled down to refresh.
        var pull: CGFloat
        /// How far the page has carried the strip above its resting place.
        var lift: CGFloat
    }

    private func spot(_ geo: GeometryProxy) -> Spot {
        let inPage = geo.frame(in: .named(NightPageSpace.viewport))
        let inContent = geo.frame(in: .named(NightPageSpace.content))
        let inWindow = geo.frame(in: .global)
        // At rest the content starts where the page does; pulled down, it starts lower.
        let pull = max(0, inPage.minY - inContent.minY)
        // At rest (or at the end of a long page) the strip sits `bottomGap` above the page's bottom.
        let lift = pageHeight > 0 ? pageHeight - bottomGap - inPage.maxY : 0
        return Spot(corner: inWindow.origin, pull: pull, lift: lift)
    }

    var body: some View {
        // The same snapping as PixelArt at 3.5 points: a drawing pixel is whole screen pixels.
        let unit = max(1, (3.5 * displayScale).rounded()) / displayScale
        let bear = CGSize(width: CGFloat(BearArt.width) * unit, height: CGFloat(BearArt.height) * unit)
        let paused = sceneHoldsStill || scenePhase != .active || !state.path.isEmpty || state.sheet != nil

        GeometryReader { geo in
            // Read here, so this runs again on every frame of a scroll.
            let resting = spot(geo)
            // Room around him for raised arms, the "!", dust, and the walk off the left edge of the screen.
            let left = max(0, resting.corner.x) + bear.width + 10 * unit
            let top = 12 * unit
            let right = 12 * unit
            let bottom = 2 * unit

            // A tap on him gets a wave.
            Color.clear
                .contentShape(Rectangle())
                .gesture(SpatialTapGesture().onEnded { tap in scene.tap(x: tap.location.x) })

            TimelineView(.animation(minimumInterval: scene.lively ? nil : HomeScene.idleInterval, paused: paused)) { timeline in
                // Read again on every tick, so a lift is noticed even between scroll frames.
                let now = spot(geo)
                Canvas { context, _ in
                    scene.still = holdsStill
                    scene.placeBear(home: CGPoint(x: now.corner.x, y: now.corner.y - now.pull),
                                    room: geo.size.width, unit: unit, lift: now.lift)
                    scene.advance(to: timeline.date)
                    scene.drawBear(in: &context, at: CGPoint(x: left, y: top), displayScale: displayScale)
                }
            }
            .frame(width: left + geo.size.width + right, height: top + bear.height + bottom)
            // Pulled down to refresh, the page slides away under him: he stays standing on the ground.
            .offset(x: -left, y: -top - resting.pull)
            .allowsHitTesting(false)
        }
        .frame(minWidth: bear.width, maxWidth: .infinity)
        .frame(height: bear.height)
        .accessibilityHidden(true)
    }
}

/// An invisible line in the home page. Two of them mark the open sky between
/// the page's top part and its bottom part; the owl only sits on its branch
/// while the branch is inside that stretch.
struct OpenSkyMarker: View {
    let scene: HomeScene
    let top: Bool

    var body: some View {
        Color.clear
            .frame(height: 0)
            .background(
                GeometryReader { geo in
                    let y = geo.frame(in: .global).minY
                    let _ = scene.markOpenSky(top: top, at: y)
                    Color.clear
                }
            )
            .accessibilityHidden(true)
    }
}

// MARK: - Drawing

extension HomeScene {
    private static let flat = FillStyle(antialiased: false)

    /// The trunk and branches, for the night sky to draw before the ground.
    static func drawWood(in context: inout GraphicsContext, layout: Layout, colors: [SkyColor]) {
        HomeTree.shared.wood.draw(in: &context, at: layout.cell(0, 0), unit: layout.unit, recolor: inks(forTree: colors))
    }

    /// The tree's inks "1" to "6" in the sky's colours.
    static func inks(forTree colors: [SkyColor]) -> [Character: Color] {
        var inks: [Character: Color] = [:]
        for (ink, color) in zip("123456", colors) { inks[ink] = color.color }
        return inks
    }

    /// Everything behind the page that can move: leaves, the owl, sparkles, the small birds.
    func drawScenery(in context: inout GraphicsContext) {
        guard let layout = layout else { return }
        let unit = layout.unit
        for (index, clump) in HomeTree.shared.clumps.enumerated() {
            // A rustling clump jumps a cell to the right and back.
            let column = clump.column + (leafSways(index) ? 1 : 0)
            clump.stamp.draw(in: &context, at: layout.cell(CGFloat(column), CGFloat(clump.row)), unit: unit,
                             recolor: treeInks)
        }
        drawOwl(in: &context, layout: layout)
        guard !still else { return }
        drawBits(.sky, in: &context, origin: .zero)
        for bird in birds {
            let stamp = BirdArt.stamp(golden: bird.golden, wings: bird.wings, facingLeft: bird.facingLeft)
            let corner = CGPoint(x: layout.snap(bird.position.x - 4.5 * unit),
                                 y: layout.snap(bird.position.y - 3.5 * unit))
            stamp.draw(in: &context, at: corner, unit: unit)
        }
    }

    private func drawOwl(in context: inout GraphicsContext, layout: Layout) {
        let unit = layout.unit
        let perch = Perch(layout)
        let night = PixelStamp.color("d")

        // With Reduce Motion it just sits there, as long as its seat is clear.
        let sitting = still ? owlHasRoom : (owl.state == .perched || owl.state == .crouch)
        if sitting {
            let ducks = !still && (owl.state == .crouch || owl.crouch > 0)
            let tilt = still ? 0 : owl.tilt
            OwlArt.body.draw(in: &context, at: perch.seat, unit: unit)
            let head = CGPoint(x: perch.seat.x + CGFloat(tilt) * unit, y: perch.seat.y + (ducks ? unit : 0))
            OwlArt.head.draw(in: &context, at: head, unit: unit)
            let asleep = owlMood == .asleep && owl.state == .perched
            if asleep { drawSleep(in: &context, head: head, unit: unit) }
            for eye: CGFloat in [2, 8] {
                if asleep || (!still && owl.blink > 0) {
                    // A closed eye: the gold covered, one dark line across.
                    let lid = CGRect(x: head.x + eye * unit, y: head.y + 4 * unit, width: 3 * unit, height: 3 * unit)
                    context.fill(Path(lid), with: .color(PixelStamp.color("w")), style: Self.flat)
                    let line = CGRect(x: head.x + eye * unit, y: head.y + 5 * unit, width: 3 * unit, height: unit)
                    context.fill(Path(line), with: .color(PixelStamp.color("o")), style: Self.flat)
                } else if owlMood == .sleepy {
                    // Heavy lids: the top of the eye covered, the pupil low.
                    let lid = CGRect(x: head.x + eye * unit, y: head.y + 4 * unit, width: 3 * unit, height: unit)
                    context.fill(Path(lid), with: .color(PixelStamp.color("o")), style: Self.flat)
                    let gazeX = still ? 0 : owl.gazeX
                    let pupil = CGRect(x: head.x + (eye + 1 + CGFloat(gazeX)) * unit, y: head.y + 6 * unit,
                                       width: unit, height: unit)
                    context.fill(Path(pupil), with: .color(night), style: Self.flat)
                } else {
                    let gazeX = still ? 0 : owl.gazeX
                    let gazeY = still ? 0 : owl.gazeY
                    let pupil = CGRect(x: head.x + (eye + 1 + CGFloat(gazeX)) * unit,
                                       y: head.y + CGFloat(5 + gazeY) * unit, width: unit, height: unit)
                    context.fill(Path(pupil), with: .color(night), style: Self.flat)
                }
            }
            return
        }
        guard !still, owl.state != .away else { return }

        // Flying: heavier, slower wingbeats than the small birds; quicker as it comes in to land.
        let beat: CGFloat = owl.state == .landing ? 0.07 : 0.11
        let frames: [OwlArt.Wings] = [.up, .level, .down, .level]
        let wings = frames[Int(owl.flap / beat) % 4]
        let corner = CGPoint(x: layout.snap(owl.position.x - 13.5 * unit),
                             y: layout.snap(owl.position.y - 6.5 * unit))
        OwlArt.flying(wings).draw(in: &context, at: corner, unit: unit)
        for eye: CGFloat in [10, 16] {
            let pupil = CGRect(x: corner.x + eye * unit, y: corner.y + 5 * unit, width: unit, height: unit)
            context.fill(Path(pupil), with: .color(night), style: Self.flat)
        }
    }

    /// Asleep by day: z's rising from the owl's head, one more every second or so.
    private func drawSleep(in context: inout GraphicsContext, head: CGPoint, unit: CGFloat) {
        let z: [(CGFloat, CGFloat, CGFloat)] = [(0, 0, 3), (1, 1, 1), (0, 2, 3)]
        let shown = still ? 2 : 1 + Int(owl.t / 1.2) % 2
        let spots: [(CGFloat, CGFloat, CGFloat)] = [(14, -1, 2 / 3), (17, -6, 1)]
        let ink = PixelStamp.color("o")
        for (x, y, size) in spots.prefix(shown) {
            let pixel = unit * size
            let corner = CGPoint(x: head.x + x * unit, y: head.y + y * unit)
            var path = Path()
            for (zx, zy, w) in z {
                path.addRect(CGRect(x: corner.x + zx * pixel, y: corner.y + zy * pixel, width: w * pixel, height: pixel))
            }
            context.fill(path, with: .color(ink), style: Self.flat)
        }
    }

    /// The bear, with `origin` the top-left corner of his usual spot.
    func drawBear(in context: inout GraphicsContext, at origin: CGPoint, displayScale: CGFloat) {
        let unit = stage.unit
        let pose = bearPose
        let walked = still ? 0 : bear.x
        let x = ((origin.x + walked) * displayScale).rounded() / displayScale + CGFloat(pose.shiftX) * unit
        let y = origin.y + CGFloat(pose.shiftY) * unit
        let body = CGPoint(x: x, y: y)

        BearArt.legs(pose.legs).draw(in: &context, at: body, unit: unit)
        BearArt.torso.draw(in: &context, at: body, unit: unit)
        BearArt.leftArm(pose.leftArm).draw(in: &context, at: CGPoint(x: x, y: y + CGFloat(pose.leftArmY) * unit), unit: unit)
        let hand = CGPoint(x: x, y: y + CGFloat(pose.rightArmY) * unit)
        BearArt.rightArm(pose.rightArm).draw(in: &context, at: hand, unit: unit)
        BearArt.key(pose.rightArm).draw(in: &context, at: hand, unit: unit)

        let head = CGPoint(x: x + CGFloat(pose.headX) * unit, y: y + CGFloat(pose.headY) * unit)
        BearArt.head.draw(in: &context, at: head, unit: unit)
        BearArt.eyes(pose.eyes).draw(in: &context, at: head, unit: unit)
        if pose.mouthOpen { BearArt.openMouth.draw(in: &context, at: head, unit: unit) }

        if pose.bang {
            // The "!" hops over his head.
            let hop = Int(bear.t / 0.14) % 2
            BearArt.bang.draw(in: &context, at: CGPoint(x: x + 11 * unit, y: y - CGFloat(4 + hop) * unit), unit: unit)
        }
        if pose.stars {
            // Two stars circle his head.
            for phase: CGFloat in [0, .pi] {
                let angle = bear.t * 7 + phase
                let across = (10 + cos(angle) * 9).rounded()
                let up = (-4 + sin(angle) * 1.6).rounded()
                BearArt.star.draw(in: &context, at: CGPoint(x: x + across * unit, y: y + up * unit), unit: unit)
            }
        }
        if !still { drawBits(.bear, in: &context, origin: origin) }
    }

    private func drawBits(_ layer: Bit.Layer, in context: inout GraphicsContext, origin: CGPoint) {
        for bit in bits where bit.layer == layer {
            let k = bit.age / bit.life
            let opacity: Double
            if bit.fades {
                opacity = k < 0.34 ? 1 : (k < 0.67 ? 0.6 : 0.3)
            } else {
                opacity = bit.shrinks && k > 0.6 ? 0.55 : 1
            }
            // Dust starts two pixels wide. Everything sits on its own pixel grid.
            let wide = bit.shrinks && k < 0.3
            let rect = CGRect(x: origin.x + (bit.x / bit.size).rounded() * bit.size,
                              y: origin.y + (bit.y / bit.size).rounded() * bit.size,
                              width: wide ? bit.size * 2 : bit.size, height: bit.size)
            context.fill(Path(rect), with: .color(bit.color.opacity(opacity)), style: Self.flat)
        }
    }
}
