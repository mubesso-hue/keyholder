import Foundation

/// A colour as the designs give it, 0xRRGGBB. Mixed in plain sRGB, as the
/// mockups were, so a blend between two phases looks like the boards did.
struct SkyColor: Equatable {
    var red: Double
    var green: Double
    var blue: Double
    var alpha: Double

    init(_ hex: UInt32, alpha: Double = 1) {
        red = Double((hex >> 16) & 0xFF) / 255
        green = Double((hex >> 8) & 0xFF) / 255
        blue = Double(hex & 0xFF) / 255
        self.alpha = alpha
    }

    init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    func mixed(with other: SkyColor, _ t: Double) -> SkyColor {
        SkyColor(red: red + (other.red - red) * t, green: green + (other.green - green) * t,
                 blue: blue + (other.blue - blue) * t, alpha: alpha + (other.alpha - alpha) * t)
    }

    /// This colour laid over an opaque background.
    func over(_ background: SkyColor) -> SkyColor {
        SkyColor(red: red * alpha + background.red * (1 - alpha),
                 green: green * alpha + background.green * (1 - alpha),
                 blue: blue * alpha + background.blue * (1 - alpha))
    }

    /// WCAG relative luminance.
    var luminance: Double {
        func linear(_ v: Double) -> Double { v <= 0.039_28 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.212_6 * linear(red) + 0.715_2 * linear(green) + 0.072_2 * linear(blue)
    }

    /// WCAG contrast ratio, 1 to 21.
    static func contrast(_ a: SkyColor, _ b: SkyColor) -> Double {
        let (x, y) = (a.luminance, b.luminance)
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }

    /// Weighted mix of several colours; the weights add up to 1.
    static func blend(_ parts: [(SkyColor, Double)]) -> SkyColor {
        var out = SkyColor(red: 0, green: 0, blue: 0, alpha: 0)
        for (color, weight) in parts {
            out.red += color.red * weight
            out.green += color.green * weight
            out.blue += color.blue * weight
            out.alpha += color.alpha * weight
        }
        return out
    }
}

/// The six skies of a day. Each is a look from the mockups; the sky moves
/// between them as the sun climbs and sinks, never jumping.
enum SkyPhase: Int, CaseIterable {
    case night, dawn, morning, midday, afternoon, sunset
}

/// Type and controls that sit straight on the sky. Inside a dark panel the
/// app's usual night colours apply, whatever the sky is doing.
struct SkyInk: Equatable {
    var text: SkyColor
    var muted: SkyColor
    /// Text actions: lavender at night.
    var accent: SkyColor
    /// "Waiting", "Used up": gold at night.
    var allowance: SkyColor
    /// The main button on the sky, and the words on it.
    var buttonFill: SkyColor
    var buttonText: SkyColor
    /// The allowance blocks, filled and empty.
    var allowanceFull: SkyColor
    var allowanceEmpty: SkyColor
    /// The emergency unlock mark: its body and the "!" on it.
    var emergencyBody: SkyColor
    var emergencyMark: SkyColor

    /// Light type, for a dark sky.
    var isLight: Bool { text.luminance > 0.2 }
}

/// Everything on the sky that changes colour through the day, for one phase.
struct SkyPalette {
    struct Cloud: Equatable {
        var body: SkyColor
        var under: SkyColor
    }

    struct Ground: Equatable {
        var base: SkyColor
        var grass: SkyColor
        var soil: SkyColor
        var deep: SkyColor
        var stones: SkyColor
    }

    struct Sun {
        var core: SkyColor
        var rim: SkyColor
        var ray: SkyColor
    }

    /// Top of the screen (0) down to the ground (1).
    var sky: [(Double, SkyColor)]
    var stars: Double
    var moon: Double
    var eveningStar: Double
    var clouds: [Cloud]
    var ground: Ground
    /// The tree's inks 1–6: bark, bark in shade, lit bark, leaves, leaves in shade, lit leaves.
    var tree: [SkyColor]
    var sun: Sun
    /// The inks this phase offers: one, or a light one and a dark one where
    /// its sky runs from dark to light (sunset, the bottom of dawn).
    var inks: [SkyInk]

    /// The sky's colour at a height, 0 at the top and 1 at the ground.
    func skyColor(at y: Double) -> SkyColor {
        guard let first = sky.first else { return SkyColor(0x22263F) }
        if y <= first.0 { return first.1 }
        for (a, b) in zip(sky, sky.dropFirst()) where y <= b.0 {
            return a.1.mixed(with: b.1, (y - a.0) / max(0.000_1, b.0 - a.0))
        }
        return sky[sky.count - 1].1
    }
}

extension SkyPalette {
    static func of(_ phase: SkyPhase) -> SkyPalette { all[phase.rawValue] }

    private static func c(_ hex: UInt32, _ alpha: Double = 1) -> SkyColor { SkyColor(hex, alpha: alpha) }
    private static func clouds(_ pairs: [(UInt32, UInt32)]) -> [Cloud] {
        pairs.map { Cloud(body: c($0.0), under: c($0.1)) }
    }

    /// Today's night design, unchanged.
    static let nightInk = SkyInk(text: c(0xE6ECFB), muted: c(0xA6B2D9), accent: c(0xCBC3F0), allowance: c(0xF3C977),
                                 buttonFill: c(0xCBC3F0), buttonText: c(0x22263F),
                                 allowanceFull: c(0xF3C977), allowanceEmpty: c(0x3A4068),
                                 emergencyBody: c(0x9DB8F2), emergencyMark: c(0x22263F))
    /// Dawn's warm glow along the horizon.
    private static let glowInk = SkyInk(text: c(0xF0EEFB), muted: c(0xCFD0EE), accent: c(0xDCD6F7), allowance: c(0xF3C977),
                                        buttonFill: c(0xCBC3F0), buttonText: c(0x22263F),
                                        allowanceFull: c(0xF3C977), allowanceEmpty: c(0x3A4068),
                                        emergencyBody: c(0x9DB8F2), emergencyMark: c(0x22263F))
    /// Dark type for the brightest of the glow, just above the ground.
    private static let glowDarkInk = SkyInk(text: c(0x1C1022), muted: c(0x2A1830), accent: c(0x3B1F45), allowance: c(0x4F2A00),
                                            buttonFill: c(0x3B2A4A), buttonText: c(0xFCEBDD),
                                            allowanceFull: c(0xFFE08A), allowanceEmpty: c(0x24152A, 0.32),
                                            emergencyBody: c(0x3B2A4A), emergencyMark: c(0xF6A867))
    /// Navy type and a navy button on a daytime sky; the panels stay dark.
    private static func dayInk(_ text: UInt32, _ muted: UInt32) -> SkyInk {
        SkyInk(text: c(text), muted: c(muted), accent: c(0x2E2F86), allowance: c(0x4F3200),
               buttonFill: c(0x22263F), buttonText: c(0xE6ECFB),
               allowanceFull: c(0xF3C977), allowanceEmpty: c(0x22263F, 0.28),
               emergencyBody: c(0x2E3459), emergencyMark: c(0xF3C977))
    }
    private static let warmSun = Sun(core: c(0xFF8F4F), rim: c(0xEE5F4C), ray: c(0xFFB27C))

    /// Night, dawn, morning, midday, afternoon, sunset: the boards in "Keyholder sky phases".
    static let all: [SkyPalette] = [
        SkyPalette(
            sky: [(0, c(0x1B1F35)), (0.532, c(0x22263F)), (1, c(0x2E3356))],
            stars: 1, moon: 1, eveningStar: 0,
            clouds: clouds(Array(repeating: (0x343A60, 0x343A60), count: 4)),
            ground: Ground(base: c(0x2C3354), grass: c(0x353D62), soil: c(0x272D4B), deep: c(0x222742), stones: c(0x3A4068)),
            tree: [0x4A3A3D, 0x3A2E35, 0x5E4943, 0x2F5C4C, 0x274A45, 0x3F7658].map { c($0) },
            sun: warmSun, inks: [nightInk]),
        SkyPalette(
            sky: [(0, c(0x262A4C)), (0.496, c(0x2D3055)), (0.684, c(0x383861)), (0.810, c(0x4A406C)),
                  (0.939, c(0x5E4672)), (0.967, c(0xA05E7C)), (0.987, c(0xD98279)), (1, c(0xF4A882))],
            stars: 0.5, moon: 0.55, eveningStar: 0,
            clouds: clouds([(0x30335A, 0x5E4E7C), (0x33345C, 0x6A5384), (0x383862, 0x7A5A88), (0x7A5280, 0xD08482)]),
            ground: Ground(base: c(0x3A3656), grass: c(0x5A4A6C), soil: c(0x322E4A), deep: c(0x2A2740), stones: c(0x4D4466)),
            tree: [0x4A3B4A, 0x3A2F3E, 0x7A5468, 0x34565A, 0x2B474E, 0x5E7068].map { c($0) },
            sun: warmSun, inks: [nightInk, glowInk, glowDarkInk]),
        SkyPalette(
            sky: [(0, c(0x9BCBEA)), (0.647, c(0xAED6EE)), (0.830, c(0xC4E1EF)), (0.953, c(0xDCEBE6)), (1, c(0xF2EACB))],
            stars: 0, moon: 0, eveningStar: 0,
            clouds: clouds(Array(repeating: (0xF8FBFF, 0xDAE9F5), count: 4)),
            ground: Ground(base: c(0x4C8A55), grass: c(0x6DB066), soil: c(0x7A5B45), deep: c(0x614737), stones: c(0xA0968A)),
            tree: [0x765640, 0x5A4131, 0x9A7552, 0x4C9455, 0x3A7748, 0x7CC06A].map { c($0) },
            sun: Sun(core: c(0xFFF3BF), rim: c(0xFFD978), ray: c(0xFFE08A)),
            inks: [dayInk(0x141A33, 0x2B3357)]),
        SkyPalette(
            sky: [(0, c(0x6DB2E6)), (0.716, c(0x84C0EA)), (0.920, c(0xA2D0EE)), (1, c(0xA2D0EE))],
            stars: 0, moon: 0, eveningStar: 0,
            clouds: clouds(Array(repeating: (0xFFFFFF, 0xDCEDF9), count: 4)),
            ground: Ground(base: c(0x4F9248), grass: c(0x72BA5A), soil: c(0x7E5A3C), deep: c(0x644630), stones: c(0xA69A86)),
            tree: [0x7B5536, 0x5E3F28, 0xA0714A, 0x4F9A48, 0x3C7D3E, 0x84C95E].map { c($0) },
            sun: Sun(core: c(0xFFF6C8), rim: c(0xFFD24D), ray: c(0xFFE27A)),
            inks: [dayInk(0x121731, 0x252D51)]),
        SkyPalette(
            sky: [(0, c(0x7DB0D8)), (0.658, c(0x98C0DA)), (0.852, c(0xB9CDD3)), (0.963, c(0xDCD3B8)), (1, c(0xEDDDB0))],
            stars: 0, moon: 0, eveningStar: 0,
            clouds: clouds(Array(repeating: (0xFCF8EE, 0xE6DAC2), count: 4)),
            ground: Ground(base: c(0x5C9142), grass: c(0x84BB50), soil: c(0x87603A), deep: c(0x6B4B2D), stones: c(0xAE9C7E)),
            tree: [0x82573A, 0x634028, 0xAE7A48, 0x5C9A42, 0x487E37, 0x97C657].map { c($0) },
            sun: Sun(core: c(0xFFE9A8), rim: c(0xFFBF45), ray: c(0xFFD06A)),
            inks: [dayInk(0x191A2E, 0x30324F)]),
        SkyPalette(
            sky: [(0, c(0x3B3568)), (0.313, c(0x57407A)), (0.463, c(0x7E4A86)), (0.594, c(0xAE5684)), (0.701, c(0xD86A7A)),
                  (0.809, c(0xEE8A6E)), (0.901, c(0xF6A867)), (0.970, c(0xFBCB78)), (1, c(0xFFE39A))],
            stars: 0, moon: 0, eveningStar: 1,
            clouds: clouds([(0x58437A, 0xE88A7E), (0x764B84, 0xF59A7A), (0xA55888, 0xFFB27C), (0xF2A070, 0xFFE3A0)]),
            ground: Ground(base: c(0x4B3452), grass: c(0x8A5466), soil: c(0x3B2944), deep: c(0x302238), stones: c(0x62465C)),
            tree: [0x5A3A40, 0x42282F, 0xB0684E, 0x42573F, 0x344535, 0x9C8A4C].map { c($0) },
            sun: warmSun,
            inks: [
                SkyInk(text: c(0xFFF8FC), muted: c(0xF1E4F6), accent: c(0xF6E8FB), allowance: c(0xFFE08A),
                       buttonFill: c(0xF6E8FB), buttonText: c(0x3B2A4A),
                       allowanceFull: c(0xFFE08A), allowanceEmpty: c(0xFFFFFF, 0.22),
                       emergencyBody: c(0xF6E8FB), emergencyMark: c(0x3B2A4A)),
                glowDarkInk,
            ]),
    ]
}

// MARK: - The sky right now

/// How the owl spends the phase: up all night, dozing at dawn, asleep by day.
enum OwlMood: Equatable {
    case awake, sleepy, asleep
}

/// The sky at one moment: the phases mixed by how near the sun is to each.
/// Colours that fill (sky, clouds, ground, tree) blend smoothly. Type on the
/// sky never blends: each piece of text takes whichever ink reads best on the
/// stretch of sky behind it, so text is never a muddy grey on a muddy sky, and a
/// label scrolled from the top of a sunset to its bright bottom turns dark.
struct SkyLook: Equatable {
    /// Where the sun is drawn, if it is up. Positions are shares of the open sky.
    struct SunSpot: Equatable {
        /// 0 at the left edge, 1 at the right.
        var across: Double
        /// 0 with its middle on the horizon, 1 at its highest.
        var height: Double
        /// In drawing pixels.
        var radius: Int
        var rays: Bool
        /// The flat bands across a low sun at sunset.
        var stripes: Bool
        var core: SkyColor
        var rim: SkyColor
        var ray: SkyColor
    }

    typealias Cloud = SkyPalette.Cloud
    typealias Ground = SkyPalette.Ground

    /// How much of each phase is in the mix, by `SkyPhase.rawValue`. They add up to 1.
    var weights: [Double]
    /// The sky from the top of the screen (first) to the ground (last), evenly spaced.
    var sky: [SkyColor]
    var stars: Double
    var moon: Double
    var eveningStar: Double
    var clouds: [Cloud]
    var ground: Ground
    var tree: [SkyColor]
    var sun: SunSpot?
    /// The inks on offer, from the phases in the mix, heaviest phase first.
    var candidates: [SkyInk]
    var owl: OwlMood

    /// The phase with the most weight.
    var phase: SkyPhase {
        let best = weights.indices.max(by: { weights[$0] < weights[$1] }) ?? 0
        return SkyPhase(rawValue: best) ?? .night
    }

    /// The ink for something that runs from `top` to `bottom` on the screen,
    /// as shares of the sky: 0 at the top of the screen, 1 at the ground.
    func ink(top: Double, bottom: Double) -> SkyInk {
        let low = min(1, max(0, min(top, bottom)))
        let high = min(1, max(low, max(top, bottom)))
        let steps = max(1, Int(((high - low) / 0.01).rounded(.up)))
        let behind = (0...steps).map { skyColor(at: low + (high - low) * Double($0) / Double(steps)) }
        return Self.bestInk(candidates, on: behind)
    }

    /// Dark status bar text: the top of the sky is light.
    var isLightAtTop: Bool { !ink(top: 0, bottom: 0.06).isLight }

    /// The sky's colour at a height, 0 at the top and 1 at the ground.
    func skyColor(at y: Double) -> SkyColor {
        let position = min(1, max(0, y)) * Double(sky.count - 1)
        let index = min(sky.count - 2, Int(position))
        return sky[index].mixed(with: sky[index + 1], position - Double(index))
    }

    static let night = SkyLook(weights: [1, 0, 0, 0, 0, 0], sun: nil)
    static let midday = held(at: .midday)

    /// One time of day, held: that phase's sky alone, with the sun where it
    /// would be then on a long spring day (peak 60°, up for about 12.7 hours).
    static func held(at phase: SkyPhase) -> SkyLook {
        var weights = [Double](repeating: 0, count: SkyPhase.allCases.count)
        weights[phase.rawValue] = 1
        let sun: SunClock.Position?
        switch phase {
        case .night: sun = nil
        // Just under the horizon: only its glow.
        case .dawn: sun = SunClock.Position(altitude: -3, hourAngle: -98, peak: 60, halfDay: 95)
        case .morning: sun = SunClock.Position(altitude: 16, hourAngle: -66, peak: 60, halfDay: 95)
        case .midday: sun = SunClock.Position(altitude: 60, hourAngle: 0, peak: 60, halfDay: 95)
        case .afternoon: sun = SunClock.Position(altitude: 24, hourAngle: 56, peak: 60, halfDay: 95)
        // Touching the horizon.
        case .sunset: sun = SunClock.Position(altitude: 0.5, hourAngle: 94, peak: 60, halfDay: 95)
        }
        return SkyLook(weights: weights, sun: sun)
    }
}

extension SkyLook {
    /// The sky for a sun position.
    init(sun: SunClock.Position) {
        self.init(weights: Self.weights(for: sun), sun: sun)
    }

    /// The mix of phases for a sun position.
    ///
    /// Rising, the sky goes night → dawn (sun 2° below) → morning (6° up) →
    /// midday (seven tenths of today's peak). Setting, midday → afternoon
    /// (9° up) → sunset (on the horizon) → night (9° below). Winter days and
    /// the far north scale with the day's own peak, so a short day still
    /// reaches its own midday, and a polar night only ever brightens to dawn.
    static func weights(for sun: SunClock.Position) -> [Double] {
        let middayAt = max(sun.peak * 0.7, 1.5)
        let rising: [(Double, SkyPhase)] = [(-11, .night), (-2, .dawn), (min(6, middayAt * 0.5), .morning),
                                            (middayAt, .midday)]
        let setting: [(Double, SkyPhase)] = [(-9, .night), (0, .sunset), (min(9, middayAt * 0.6), .afternoon),
                                             (middayAt, .midday)]
        let up = along(rising, sun.altitude)
        let down = along(setting, sun.altitude)

        // Morning and afternoon looks hand over around noon and midnight, so a
        // sun that never sets (or never rises) still moves without a jump.
        let h = sun.hourAngle
        let risingShare: Double
        switch h {
        case ..<(-165): risingShare = 0.5 + (h + 180) / 30
        case ..<(-15): risingShare = 1
        case ..<15: risingShare = 0.5 - h / 30
        case ..<165: risingShare = 0
        default: risingShare = (h - 165) / 30
        }
        return zip(up, down).map { $0 * risingShare + $1 * (1 - risingShare) }
    }

    /// Weights along one side of the day: between the two keyframes either side
    /// of `altitude`, eased so each phase lingers and the in-between passes quickly.
    private static func along(_ keys: [(Double, SkyPhase)], _ altitude: Double) -> [Double] {
        var weights = [Double](repeating: 0, count: SkyPhase.allCases.count)
        guard let first = keys.first, let last = keys.last else { return weights }
        if altitude <= first.0 {
            weights[first.1.rawValue] = 1
            return weights
        }
        if altitude >= last.0 {
            weights[last.1.rawValue] = 1
            return weights
        }
        for (a, b) in zip(keys, keys.dropFirst()) where altitude <= b.0 {
            let t = (altitude - a.0) / max(0.001, b.0 - a.0)
            let eased = t * t * (3 - 2 * t)
            weights[a.1.rawValue] += 1 - eased
            weights[b.1.rawValue] += eased
            break
        }
        return weights
    }

    /// Mixes the palettes. `sun` places the sun and sizes it; nil keeps it out of the sky.
    init(weights raw: [Double], sun: SunClock.Position?) {
        let total = max(0.000_001, raw.reduce(0, +))
        let weights = raw.map { $0 / total }
        let parts = Array(zip(SkyPalette.all, weights)).filter { $0.1 > 0.000_1 }
        func mix(_ pick: (SkyPalette) -> SkyColor) -> SkyColor { SkyColor.blend(parts.map { (pick($0.0), $0.1) }) }
        func amount(_ pick: (SkyPalette) -> Double) -> Double { parts.reduce(0) { $0 + pick($1.0) * $1.1 } }

        let sky = (0...16).map { i in mix { $0.skyColor(at: Double(i) / 16) } }
        let clouds = (0..<4).map { i in Cloud(body: mix { $0.clouds[i].body }, under: mix { $0.clouds[i].under }) }
        let ground = Ground(base: mix { $0.ground.base }, grass: mix { $0.ground.grass }, soil: mix { $0.ground.soil },
                            deep: mix { $0.ground.deep }, stones: mix { $0.ground.stones })
        let tree = (0..<6).map { i in mix { $0.tree[i] } }

        let candidates = parts.sorted { $0.1 > $1.1 }.flatMap(\.0.inks)

        var spot: SunSpot?
        if let sun, sun.altitude > -1.5 {
            let warm = weights[SkyPhase.sunset.rawValue] + weights[SkyPhase.dawn.rawValue]
                + weights[SkyPhase.night.rawValue]
            spot = SunSpot(across: 0.3 + 0.5 * sun.dayProgress,
                           height: min(1, max(0, sun.altitude / max(1, sun.peak))),
                           radius: Int((10 - 3 * min(1, max(0, sun.altitude / 30))).rounded()),
                           rays: sun.altitude > 8 && warm < 0.5,
                           stripes: sun.altitude < 4 && warm >= 0.5,
                           core: mix { $0.sun.core }, rim: mix { $0.sun.rim }, ray: mix { $0.sun.ray })
        }

        let day = weights[SkyPhase.morning.rawValue] + weights[SkyPhase.midday.rawValue]
            + weights[SkyPhase.afternoon.rawValue]
        let dawn = weights[SkyPhase.dawn.rawValue]
        let owl: OwlMood = day >= 0.5 ? .asleep
            : (dawn > 0.3 && dawn >= weights[SkyPhase.night.rawValue] ? .sleepy : .awake)

        self.init(weights: weights, sky: sky, stars: amount { $0.stars }, moon: amount { $0.moon },
                  eveningStar: amount { $0.eveningStar }, clouds: clouds, ground: ground, tree: tree, sun: spot,
                  candidates: candidates, owl: owl)
    }

    /// The lowest contrast a colour gets anywhere over a stretch of sky.
    static func worstContrast(_ color: SkyColor, on sky: [SkyColor]) -> Double {
        sky.map { SkyColor.contrast(color.over($0), $0) }.min() ?? 1
    }

    /// The ink whose text reads best, and the other tones from it where they
    /// still reach 4.5:1. Where one doesn't, the same tone from another ink
    /// of the same lightness stands in, and failing that the text colour.
    static func bestInk(_ inks: [SkyInk], on sky: [SkyColor]) -> SkyInk {
        var chosen = inks[0]
        var bestScore = worstContrast(chosen.text, on: sky)
        for ink in inks.dropFirst() {
            let score = worstContrast(ink.text, on: sky)
            // The heavier phase wins unless another reads clearly better.
            if score > bestScore + 0.25 {
                chosen = ink
                bestScore = score
            }
        }
        let family = inks.filter { $0.isLight == chosen.isLight }
        func tone(_ pick: (SkyInk) -> SkyColor) -> SkyColor {
            if worstContrast(pick(chosen), on: sky) >= 4.5 { return pick(chosen) }
            return family.map(pick).first { worstContrast($0, on: sky) >= 4.5 } ?? chosen.text
        }
        var out = chosen
        out.muted = tone(\.muted)
        out.accent = tone(\.accent)
        out.allowance = tone(\.allowance)
        return out
    }
}
