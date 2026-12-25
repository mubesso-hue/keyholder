import SwiftUI

/// The picture behind a widget: the home page's sky, sun or moon, ground and
/// bear, at the time of day it is. The wide one also has the branch with the
/// owl. Drawn for the 158-point-high widget of most iPhones; on smaller ones
/// everything keeps its distance to its own corner.
struct WidgetScene: View {
    let look: SkyLook
    /// The medium widget, with the owl.
    var wide = false
    /// The streak's small widget has the bear on the right.
    var bearOnRight = false

    @Environment(\.displayScale) private var displayScale

    static let ground: CGFloat = 18

    var body: some View {
        Canvas { context, size in
            Painter(look: look, wide: wide, bearOnRight: bearOnRight, size: size, displayScale: displayScale)
                .paint(in: &context)
        }
        .accessibilityHidden(true)
    }

    private struct Painter {
        let look: SkyLook
        let wide: Bool
        let bearOnRight: Bool
        let size: CGSize
        let displayScale: CGFloat

        private let flat = FillStyle(antialiased: false)
        private var top: CGFloat { snap(size.height - WidgetScene.ground) }
        /// Points gained or lost on the right against the drawing.
        private var stretch: CGFloat { size.width - (wide ? 338 : 158) }

        /// To whole screen pixels, so every drawing pixel is the same size.
        private func snap(_ value: CGFloat) -> CGFloat { (value * displayScale).rounded() / displayScale }

        private func rect(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) -> CGRect {
            CGRect(x: snap(x), y: snap(y), width: snap(width), height: snap(height))
        }

        private func fill(_ path: Path, _ color: Color, in context: inout GraphicsContext) {
            context.fill(path, with: .color(color), style: flat)
        }

        func paint(in context: inout GraphicsContext) {
            context.fill(Path(CGRect(x: 0, y: 0, width: size.width, height: top + 1)),
                         with: .linearGradient(Gradient(colors: look.sky.map(\.color)),
                                               startPoint: .zero, endPoint: CGPoint(x: 0, y: top)))
            paintStars(in: &context)
            paintCloud(in: &context)
            if look.moon > 0.01 {
                PixelArt.draw(.moon, in: &context, at: CGPoint(x: snap(size.width - (wide ? 32 : 34)), y: 14),
                              scale: snap(2.5), tint: .white, opacity: look.moon)
            }
            if let sun = look.sun { paintSun(sun, in: &context) }
            if wide { paintBranch(in: &context) }
            paintGround(in: &context)
            paintBear(in: &context)
        }

        // MARK: Sky

        private static let star = Color(hex: 0xE9E4F7)
        private static let smallDots: [(CGFloat, CGFloat)] = [(112, 20), (138, 62), (100, 112), (146, 88), (84, 104)]
        private static let wideDots: [(CGFloat, CGFloat)] = [(150, 110), (204, 24), (206, 112), (120, 122)]

        private func paintStars(in context: inout GraphicsContext) {
            if look.stars > 0.01 {
                var dots = Path()
                for (x, y) in wide ? Self.wideDots : Self.smallDots { dots.addRect(rect(x + stretch, y, 2, 2)) }
                fill(dots, Self.star.opacity(0.55 * look.stars), in: &context)
                let sparkle = wide ? CGPoint(x: 232 + stretch, y: 16)
                    : (bearOnRight ? CGPoint(x: 26, y: 108) : CGPoint(x: 130 + stretch, y: 100))
                paintSparkle(at: sparkle, Self.star.opacity(look.stars), in: &context)
            }
            if look.eveningStar > 0.01 {
                paintSparkle(at: CGPoint(x: size.width - 32, y: 20), Color(hex: 0xFFF6C2).opacity(look.eveningStar),
                             in: &context)
            }
        }

        /// A plus of 2-point pixels.
        private func paintSparkle(at corner: CGPoint, _ color: Color, in context: inout GraphicsContext) {
            var plus = Path()
            plus.addRect(rect(corner.x + 2, corner.y, 2, 6))
            plus.addRect(rect(corner.x, corner.y + 2, 2, 2))
            plus.addRect(rect(corner.x + 4, corner.y + 2, 2, 2))
            fill(plus, color, in: &context)
        }

        /// The sun is near the horizon: it takes the open sky beside the bear.
        private var sunIsLow: Bool { look.sun.map { $0.height < 0.4 } ?? false }

        private func paintCloud(in context: inout GraphicsContext) {
            // A cloud in the open sky beside the bear, and none while the
            // sun rises or sets there.
            let twilight = look.weights[SkyPhase.dawn.rawValue] + look.weights[SkyPhase.sunset.rawValue]
            guard !wide, !sunIsLow, twilight < 0.5, let colors = look.clouds.first else { return }
            let unit: CGFloat = 2
            let x: CGFloat = bearOnRight ? 16 : 108 + stretch
            let y = top - 36
            var body = Path()
            body.addRect(rect(x + 2 * unit, y, 4 * unit, unit))
            body.addRect(rect(x + unit, y + unit, 7 * unit, unit))
            fill(body, colors.body.color, in: &context)
            fill(Path(rect(x, y + 2 * unit, 10 * unit, unit)), colors.under.color, in: &context)
        }

        /// High, the sun has the top right corner, like the moon. Low, it
        /// comes down beside the bear and sinks behind the ground, so it is
        /// never behind the words.
        private func paintSun(_ sun: SkyLook.SunSpot, in context: inout GraphicsContext) {
            let art = SunArt.shared(radius: 8, rays: false, stripes: sun.stripes)
            let middle: CGPoint
            if sunIsLow {
                let x: CGFloat = wide ? size.width * 0.56 : (bearOnRight ? 38 : size.width - 40)
                middle = CGPoint(x: x, y: top - CGFloat(sun.height / 0.4) * 28)
            } else {
                middle = CGPoint(x: size.width - (wide ? 25 : 27), y: 23)
            }
            let unit = snap(1)
            let place = CGAffineTransform(a: unit, b: 0, c: 0, d: unit,
                                          tx: snap(middle.x - 8 * unit), ty: snap(middle.y - 8 * unit))
            fill(art.rim.applying(place), sun.rim.color, in: &context)
            fill(art.core.applying(place), sun.core.color, in: &context)
        }

        // MARK: Ground

        private func paintGround(in context: inout GraphicsContext) {
            var chance = Chance(seed: 11)
            let colors = look.ground
            fill(Path(CGRect(x: 0, y: top, width: size.width, height: size.height - top)), colors.base.color, in: &context)
            var soil = Path()
            for x in stride(from: CGFloat(0), to: size.width, by: 10) {
                let y = top + 12 + CGFloat(chance.next(2)) * 2
                soil.addRect(CGRect(x: x, y: y, width: 10, height: size.height - y))
            }
            fill(soil, colors.soil.color, in: &context)
            var stones = Path()
            var blades = Path()
            var deep = Path()
            for _ in 0..<Int(size.width / 5) {
                let x = CGFloat(chance.next(Int(size.width / 2))) * 2
                let y = top + 4 + CGFloat(chance.next(Int(WidgetScene.ground / 2) - 2)) * 2
                let speck = CGRect(x: x, y: y, width: CGFloat(2 * (1 + chance.next(2))), height: 2)
                switch chance.next(4) {
                case 0: stones.addRect(speck)
                case 1: blades.addRect(speck)
                default: deep.addRect(speck)
                }
            }
            fill(deep, colors.deep.color, in: &context)
            fill(stones, colors.stones.color, in: &context)
            // The grass line, and the tufts standing on it.
            blades.addRect(CGRect(x: 0, y: top, width: size.width, height: 2))
            let tufts: [(CGFloat, CGFloat, CGFloat)] = [(0, 6, 2), (34, 4, 3), (70, 8, 2), (112, 3, 4), (150, 10, 2),
                                                        (196, 4, 3), (240, 6, 2), (290, 11, 4)]
            for (x, width, tall) in tufts where x < size.width {
                blades.addRect(CGRect(x: x, y: top - tall * 2 + 2, width: width * 2, height: tall * 2))
            }
            fill(blades, colors.grass.color, in: &context)
        }

        private func paintBear(in context: inout GraphicsContext) {
            let art = PixelSprite.bear
            // A size down where there is less room under the words.
            let unit = snap(size.height < 150 ? 1.5 : 2)
            let width = CGFloat(art.width) * unit
            let x = bearOnRight ? size.width - 10 - width : 14
            PixelArt.draw(art, in: &context, at: CGPoint(x: snap(x), y: top + 2 - CGFloat(art.height) * unit),
                          scale: unit, tint: .white)
        }

        // MARK: The owl's branch

        private func paintBranch(in context: inout GraphicsContext) {
            let unit: CGFloat = 2
            let edge = size.width
            let y0: CGFloat = 58
            let ink = look.tree.map(\.color)
            guard ink.count == 6 else { return }
            var lit = Path()
            var bark = Path()
            var shade = Path()
            for i in 0..<46 {
                let y = y0 + CGFloat((Double(i * i) / 190).rounded()) * unit
                let x = edge - CGFloat(i + 1) * unit
                lit.addRect(CGRect(x: x, y: y, width: unit, height: unit))
                bark.addRect(CGRect(x: x, y: y + unit, width: unit, height: 2 * unit))
                shade.addRect(CGRect(x: x, y: y + 3 * unit, width: unit, height: unit))
            }
            fill(lit, ink[2], in: &context)
            fill(bark, ink[0], in: &context)
            fill(shade, ink[1], in: &context)

            var chance = Chance(seed: 7)
            var leaves = [Path(), Path(), Path()]
            let clumps: [(CGFloat, CGFloat, Int, Int)] = [(92, 22, 8, 4), (6, -10, 9, 5), (16, 16, 6, 3)]
            for (left, down, rx, ry) in clumps {
                for j in -ry...ry {
                    for i in -rx...rx {
                        let across = Double(i) / Double(rx)
                        let along = Double(j) / Double(ry)
                        let distance = across * across + along * along
                        guard distance < 0.72 || (distance < 1.1 && chance.next(3) > 0) else { continue }
                        // Lit on top, in shade underneath.
                        let tone = Double(j) < -Double(ry) * 0.25 ? 2 : (Double(j) > Double(ry) * 0.35 ? 1 : 0)
                        leaves[tone].addRect(CGRect(x: edge - left + CGFloat(i) * unit, y: y0 + down + CGFloat(j) * unit,
                                                    width: unit, height: unit))
                    }
                }
            }
            for tone in 0..<3 { fill(leaves[tone], ink[3 + tone], in: &context) }
            paintOwl(at: CGPoint(x: edge - 66, y: y0 - 22), unit: unit, in: &context)
        }

        /// As in its tree at home: awake at night, heavy-lidded at dawn, asleep by day.
        private func paintOwl(at seat: CGPoint, unit: CGFloat, in context: inout GraphicsContext) {
            OwlArt.body.draw(in: &context, at: seat, unit: unit)
            OwlArt.head.draw(in: &context, at: seat, unit: unit)
            func cell(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) -> Path {
                Path(CGRect(x: seat.x + x * unit, y: seat.y + y * unit, width: width * unit, height: height * unit))
            }
            for eye: CGFloat in [2, 8] {
                switch look.owl {
                case .asleep:
                    fill(cell(eye, 4, 3, 3), PixelStamp.color("w"), in: &context)
                    fill(cell(eye, 5, 3, 1), PixelStamp.color("o"), in: &context)
                case .sleepy:
                    fill(cell(eye, 4, 3, 1), PixelStamp.color("o"), in: &context)
                    fill(cell(eye + 1, 6, 1, 1), PixelStamp.color("d"), in: &context)
                case .awake:
                    fill(cell(eye + 1, 5, 1, 1), PixelStamp.color("d"), in: &context)
                }
            }
        }
    }

    /// Small fixed-seed numbers: the scatter is the same in every drawing.
    private struct Chance {
        var seed: UInt64

        mutating func next(_ bound: Int) -> Int {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int((seed >> 33) % UInt64(max(1, bound)))
        }
    }
}

extension PixelSprite {
    /// The small lock beside the words, shut and open, with a gap for its keyhole.
    static let lockShut = PixelSprite(width: 7, height: 7, layers: [
        .init(nil, "M2 0h3v1h-3zM1 1h1v2h-1zM5 1h1v2h-1zM0 3h3v4h-3zM4 3h3v4h-3zM3 3h1v1h-1zM3 6h1v1h-1z"),
    ])
    static let lockOpen = PixelSprite(width: 10, height: 7, layers: [
        .init(nil, "M6 0h3v1h-3zM5 1h1v2h-1zM9 1h1v2h-1zM0 3h3v4h-3zM4 3h3v4h-3zM3 3h1v1h-1zM3 6h1v1h-1z"),
    ])
}
