import SwiftUI

/// Draws one frame of the welcome sequence's moving parts: the two bears,
/// whatever is in flight between them, and the sparks. It only reads the
/// script and the time, so the same moment always draws the same picture.
struct WelcomePainter {
    let script: WelcomeScript
    let now: Date
    /// The stage's top-left corner on the canvas.
    let origin: CGPoint
    /// Canvas points per stage point: 1, or less on a small phone.
    let k: CGFloat

    /// The friend is the same bear in a honey coat.
    private static let honey: [UInt32: UInt32] = [
        0xF6F4EF: 0xF3DDB6, 0xD9D7E6: 0xDDC296, 0xEFE5D6: 0xFBEFD9, 0xFFD3C2: 0xEDB497, 0xBDB9D0: 0xC7AA7C,
    ]
    private static let flat = FillStyle(antialiased: false)

    func paint(in context: inout GraphicsContext) {
        // One screen pixel, in points: drawings snap to it so every pixel is the same size.
        let pixel: CGFloat = 1 / max(1, context.environment.displayScale)

        paintActor(script.friend, recolor: Self.honey, in: &context, pixel: pixel)
        paintActor(script.bear, recolor: [:], in: &context, pixel: pixel)

        let props = script.props(at: now)
        if props.opacity > 0.01 {
            var layer = context
            layer.opacity = props.opacity
            layer.translateBy(x: CGFloat(props.offset) * k, y: 0)
            paintPhone(in: &layer, pixel: pixel)
            paintToss(in: &layer, pixel: pixel)
            if script.scene == 6 { paintAsk(in: &layer) }
            if script.scene == 7 { paintWait(in: &layer, pixel: pixel) }
        }

        paintTrail(of: script.bear, count: 44, salt: 11, in: &context)
        paintTrail(of: script.friend, count: 26, salt: 23, in: &context)
        paintTossSparks(in: &context)
        paintBursts(in: &context)
    }

    // MARK: Places and sizes

    private func spot(_ x: Double, _ y: Double) -> CGPoint {
        CGPoint(x: origin.x + CGFloat(x) * k, y: origin.y + CGFloat(y) * k)
    }

    private func snap(_ value: CGFloat, _ pixel: CGFloat) -> CGFloat {
        (value / pixel).rounded() * pixel
    }

    /// Points per drawing pixel, as a whole number of screen pixels.
    private func unit(_ size: Double, _ pixel: CGFloat) -> CGFloat {
        max(pixel, snap(CGFloat(size) * k, pixel))
    }

    /// Fills a sprite's pixels. `mirrored` flips it left to right; `recolor` swaps colours.
    private static func stamp(_ sprite: PixelSprite, in context: inout GraphicsContext, at corner: CGPoint,
                              unit: CGFloat, mirrored: Bool = false, recolor: [UInt32: UInt32] = [:],
                              tint: Color = Theme.text, opacity: Double = 1) {
        let span = CGFloat(sprite.width)
        for layer in sprite.layers {
            var path = Path()
            for r in layer.rects {
                let left = mirrored ? span - r.maxX : r.minX
                path.addRect(CGRect(x: corner.x + left * unit, y: corner.y + r.minY * unit,
                                    width: r.width * unit, height: r.height * unit))
            }
            var color = tint
            if let hex = layer.color {
                color = Color(hex: recolor[hex] ?? hex)
            }
            context.fill(path, with: .color(color.opacity(opacity)), style: flat)
        }
    }

    // MARK: The bears

    /// Where a bear's middle is at a given moment, on the stage.
    private func place(of actor: WelcomeActor, at time: Date) -> (x: Double, y: Double) {
        // The friend follows a touch behind.
        let share: Double = actor.mirrored ? 0.92 : 1
        let x = actor.x(at: time) + script.lead(at: time) * share
        var y = actor.y(at: time) + actor.hop(at: time)
        if !script.calm { y += actor.bob(at: time, began: script.began) }
        return (x, y)
    }

    private func paintActor(_ actor: WelcomeActor, recolor: [UInt32: UInt32], in context: inout GraphicsContext,
                            pixel: CGFloat) {
        guard actor.isVisible(at: now) else { return }
        let u = unit(actor.unit(at: now), pixel)
        let middle = place(of: actor, at: now)
        let centre = spot(middle.x, middle.y)
        // The body's middle is 17 pixels across and 10.5 down the padded drawing.
        let corner = CGPoint(x: snap(centre.x - 17 * u, pixel), y: snap(centre.y - 10.5 * u, pixel))

        var arm = PixelSprite.bearArmDown
        switch actor.arm(at: now) {
        case .down: arm = PixelSprite.bearArmDown
        case .out: arm = PixelSprite.bearArmOut
        case .high: arm = PixelSprite.bearArmHigh
        }
        var eyes = PixelSprite.bearEyesOpen
        switch actor.eyes(at: now, began: script.began) {
        case .open: eyes = PixelSprite.bearEyesOpen
        case .shut: eyes = PixelSprite.bearEyesShut
        case .up: eyes = PixelSprite.bearEyesUp
        }

        Self.stamp(PixelSprite.bearBody, in: &context, at: corner, unit: u, mirrored: actor.mirrored, recolor: recolor)
        Self.stamp(arm, in: &context, at: corner, unit: u, mirrored: actor.mirrored, recolor: recolor)
        Self.stamp(eyes, in: &context, at: corner, unit: u, mirrored: actor.mirrored, recolor: recolor)
        if actor.holdsKey(at: now) {
            Self.stamp(PixelSprite.bearKey, in: &context, at: corner, unit: u, mirrored: actor.mirrored)
        }
    }

    // MARK: Beat 2: the phone that is let go

    private func paintPhone(in context: inout GraphicsContext, pixel: CGFloat) {
        guard let start = script.phoneAt else { return }
        let t = now.timeIntervalSince(start)
        guard t >= 0, t < 1.85 else { return }
        // It pops into the bear's paw in four steps, glows, then goes dark and drops.
        let step = min(4, Int(t / 0.05) + 1)
        let grown: Double = 0.4 + 0.15 * Double(step)
        let fall = min(1, max(0, (t - 0.55) / 1.3))
        let eased = WelcomeCurve.accelerate.apply(fall)
        let u = unit(4 * grown, pixel)
        let centre = spot(110 - 16 * eased, 202 + 190 * eased)

        var layer = context
        layer.opacity = context.opacity * (1 - fall)
        layer.translateBy(x: centre.x, y: centre.y)
        layer.rotate(by: .degrees(-20 * eased))
        let sprite = t < 0.55 ? PixelSprite.phoneLit : PixelSprite.phoneDark
        Self.stamp(sprite, in: &layer, at: CGPoint(x: -4.5 * u, y: -6.5 * u), unit: u)
    }

    // MARK: Beat 4: the key changes hands

    /// The key's path: up and over from your bear's hand to the friend's.
    private func tossPlace(_ t: Double) -> (x: Double, y: Double) {
        let p = min(1, max(0, t / 0.9))
        if p < 0.5 {
            let rise = WelcomeCurve.out.apply(p / 0.5)
            return (172 + 23 * rise, 176 - 104 * rise)
        }
        let drop = WelcomeCurve.accelerate.apply((p - 0.5) / 0.5)
        return (195 + 23 * drop, 72 + 104 * drop)
    }

    private func paintToss(in context: inout GraphicsContext, pixel: CGFloat) {
        guard let start = script.tossAt else { return }
        let t = now.timeIntervalSince(start)
        guard t >= 0, t < 0.9 else { return }
        let place = tossPlace(t)
        let centre = spot(place.x, place.y)
        let u = unit(4, pixel)
        // It turns in quarter steps, so every pixel stays square.
        let quarter = Int(t / 0.9 * 4)

        var layer = context
        layer.translateBy(x: centre.x, y: centre.y)
        layer.rotate(by: .degrees(Double(quarter) * 90))
        Self.stamp(PixelSprite.key, in: &layer, at: CGPoint(x: -4 * u, y: -4 * u), unit: u,
                   tint: Color(hex: 0xFFD84D))
    }

    private func paintTossSparks(in context: inout GraphicsContext) {
        guard let start = script.tossAt else { return }
        let t = now.timeIntervalSince(start)
        guard t >= 0, t < 1.7 else { return }
        for i in 1..<17 {
            let born = Double(i) * 0.052
            let age = t - born
            let life = 0.32 + 0.36 * WelcomeNoise.unit(77, i, 1)
            if age < 0 || age > life { continue }
            let from = tossPlace(born)
            spark(fromX: from.x, fromY: from.y, age: age, life: life, seed: 77, index: i,
                  colour: WelcomeScript.gold[i % 3], in: &context)
        }
    }

    // MARK: Beat 7: asking for time

    private func paintAsk(in context: inout GraphicsContext) {
        // Three allowance blocks under your bear. Fifteen minutes fills them.
        var lit = 0
        if let ask = script.ask {
            let t = now.timeIntervalSince(ask.at)
            if ask.yes && t >= 2.56 { lit = min(3, Int((t - 2.56) / 0.11) + 1) }
            paintChips(ask, t, in: &context)
        }
        for i in 0..<3 {
            let corner = spot(75 + Double(i) * 18, 242)
            let block = CGRect(x: corner.x.rounded(), y: corner.y.rounded(), width: 14 * k, height: 14 * k)
            context.fill(Path(block), with: .color(i < lit ? Theme.allowance : Theme.divider), style: Self.flat)
        }
    }

    /// The request rises over your bear and flies across; the answer flies back.
    private func paintChips(_ ask: WelcomeAsk, _ t: Double, in context: inout GraphicsContext) {
        let bearX: Double = 100
        let friendX: Double = 290
        let height: Double = 90
        if t >= 0 && t < 1.45 {
            let shown = min(1, t / 0.16)
            let flown = min(1, max(0, (t - 0.42) / 0.65))
            let place = arc(from: bearX, to: friendX, y: height, flown)
            chip(Text("15 min?"), at: spot(place.x, place.y + 8 * (1 - shown)), fill: Theme.panel, ink: Theme.text,
                 opacity: shown, in: &context)
        }
        if t >= 1.45 && t < 3.9 {
            let shown = min(1, (t - 1.45) / 0.16)
            let flown = min(1, max(0, (t - 1.9) / 0.65))
            let place = arc(from: friendX, to: bearX, y: height, flown)
            let centre = spot(place.x, place.y + 8 * (1 - shown))
            if ask.yes {
                chip(Text("+15 min"), at: centre, fill: Theme.allowance, ink: Theme.night, opacity: shown, in: &context)
            } else {
                chip(Text("Not now"), at: centre, fill: Theme.divider, ink: Theme.text, opacity: shown, in: &context)
            }
        }
    }

    /// A hop through the air from one side to the other.
    private func arc(from: Double, to: Double, y: Double, _ p: Double) -> (x: Double, y: Double) {
        let half = (to - from) / 2
        if p < 0.5 {
            let rise = WelcomeCurve.out.apply(p / 0.5)
            return (from + half * rise, y - 46 * rise)
        }
        let drop = WelcomeCurve.accelerate.apply((p - 0.5) / 0.5)
        return (from + half * (1 + drop), y - 46 * (1 - drop))
    }

    private func chip(_ words: Text, at centre: CGPoint, fill: Color, ink: Color, opacity: Double,
                      in context: inout GraphicsContext) {
        let label = context.resolve(words.font(Theme.sans(15, .semibold)).foregroundColor(ink))
        let size = label.measure(in: CGSize(width: 240, height: 60))
        let box = CGRect(x: centre.x - size.width / 2 - 12, y: centre.y - size.height / 2 - 7,
                         width: size.width + 24, height: size.height + 14)
        var layer = context
        layer.opacity = context.opacity * opacity
        layer.fill(Path(roundedRect: box, cornerRadius: 10, style: .continuous), with: .color(fill))
        layer.draw(label, at: centre, anchor: .center)
    }

    // MARK: Beat 8: the emergency unlock

    private func paintWait(in context: inout GraphicsContext, pixel: CGFloat) {
        var t: Double = 0
        if let start = script.waitAt { t = now.timeIntervalSince(start) }
        let unlocked = t >= 3.0
        // Eight blocks of waiting, gone one by one from the right.
        var left = 8
        if t >= 0.5 { left = max(0, 7 - Int((t - 0.5) / 0.3)) }
        // The beacon blinks until the wait is over.
        let dimmed = !unlocked && !script.calm && t.truncatingRemainder(dividingBy: 1) >= 0.5

        let u = unit(8, pixel)
        let centre = spot(195, 158)
        let corner = CGPoint(x: snap(centre.x - 4.5 * u, pixel), y: snap(centre.y - 4 * u, pixel))
        Self.stamp(PixelSprite.emergency, in: &context, at: corner, unit: u, opacity: dimmed ? 0.5 : 1)

        for i in 0..<8 {
            let at = spot(125 + Double(i) * 18, 204)
            let block = CGRect(x: at.x.rounded(), y: at.y.rounded(), width: 14 * k, height: 14 * k)
            context.fill(Path(block), with: .color(i < left ? Theme.emergency : Theme.divider), style: Self.flat)
        }

        let words = unlocked ? Text("Unlocked") : Text("Waiting")
        let ink = unlocked ? Theme.success : Theme.muted
        let label = context.resolve(words.font(Theme.pixel(14)).tracking(0.5).foregroundColor(ink))
        context.draw(label, at: spot(195, 242), anchor: .center)
    }

    // MARK: Sparks

    /// One spark: thrown out from a point, pulled down a little, fading at the end.
    private func spark(fromX: Double, fromY: Double, age: Double, life: Double, seed: UInt64, index: Int,
                       colour: UInt32, in context: inout GraphicsContext) {
        let angle = WelcomeNoise.unit(seed, index, 2) * 2 * Double.pi
        let pace = 30 + 110 * WelcomeNoise.unit(seed, index, 3)
        let x = fromX + cos(angle) * pace * age
        let y = fromY + (sin(angle) * pace - 30) * age + 85 * age * age
        let big = WelcomeNoise.unit(seed, index, 4) < 0.3
        dot(x, y, size: big ? 4 : 2, colour: colour, opacity: min(1, (life - age) / 0.24), in: &context)
    }

    private func dot(_ x: Double, _ y: Double, size: CGFloat, colour: UInt32, opacity: Double,
                     in context: inout GraphicsContext) {
        let p = spot(x, y)
        let square = CGRect(x: (p.x / 2).rounded() * 2, y: (p.y / 2).rounded() * 2, width: size, height: size)
        context.fill(Path(square), with: .color(Color(hex: colour).opacity(max(0, opacity))), style: Self.flat)
    }

    private func paintBursts(in context: inout GraphicsContext) {
        for burst in script.bursts {
            let age = now.timeIntervalSince(burst.at)
            if age < 0 || age > 0.7 || burst.colors.isEmpty { continue }
            for i in 0..<burst.count {
                let life = 0.32 + 0.36 * WelcomeNoise.unit(burst.seed, i, 1)
                if age > life { continue }
                spark(fromX: burst.x, fromY: burst.y, age: age, life: life, seed: burst.seed, index: i,
                      colour: burst.colors[i % burst.colors.count], in: &context)
            }
        }
    }

    /// Sparks shed behind a bear while it flies between two beats.
    private func paintTrail(of actor: WelcomeActor, count: Int, salt: UInt64, in context: inout GraphicsContext) {
        guard !script.calm, script.legSeconds > 0, actor.visible else { return }
        let span = script.legSeconds + 0.1
        let since = now.timeIntervalSince(script.legStart)
        guard since >= 0, since < span + 0.7 else { return }
        let seed = script.legCount &* 7919 &+ salt
        let behind = -script.direction

        for i in 0..<count {
            let birth = (0.06 + 0.8 * WelcomeNoise.unit(seed, i, 1)) * span
            let age = since - birth
            let life = 0.34 + 0.32 * WelcomeNoise.unit(seed, i, 2)
            if age < 0 || age > life { continue }
            let born = script.legStart.addingTimeInterval(birth)
            guard actor.isVisible(at: born) else { continue }

            let size = actor.unit(at: born)
            let from = place(of: actor, at: born)
            let spreadX = (WelcomeNoise.unit(seed, i, 3) - 0.5) * size * 5
            let spreadY = (WelcomeNoise.unit(seed, i, 4) - 0.5) * size * 10
            let startX = from.x + behind * size * 13 + spreadX
            let startY = from.y + spreadY
            let pace = 70 + 130 * WelcomeNoise.unit(seed, i, 5)
            let driftX = (WelcomeNoise.unit(seed, i, 6) - 0.5) * 30
            let driftY = (WelcomeNoise.unit(seed, i, 7) - 0.5) * 30
            let x = startX + (behind * pace + driftX) * age
            let y = startY + driftY * age
            let big = WelcomeNoise.unit(seed, i, 8) < 0.25
            dot(x, y, size: big ? 4 : 2, colour: WelcomeScript.gold[i % 3], opacity: min(1, (life - age) / 0.24),
                in: &context)
        }
    }
}
