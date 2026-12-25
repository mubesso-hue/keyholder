import SwiftUI
import UIKit

/// How far the sky has moved sideways. The welcome sequence flies through it;
/// everywhere else it stands still, which is what the default describes.
struct SkyTravel {
    /// Points travelled to the right. Stars, clouds and the ground slide left
    /// by a share of this: the nearer they are, the more.
    var x: CGFloat = 0
    /// Points per second. Fast travel pulls the stars out into short streaks.
    var speed: CGFloat = 0
    /// Adds fainter stars, so there is more to fly past.
    var deepField = false
    /// How far the moon has slid left, and the distance after which it is
    /// back where it started. A loop of zero leaves the moon where it is.
    var moonShift: CGFloat = 0
    var moonLoop: CGFloat = 0
}

/// The background of every screen: the sky with pixel stars, a moon under
/// the header icons, a few clouds and a strip of ground along the bottom.
/// Drawn at 2 points per pixel, from the coordinates in the designs. On the
/// signed-in pages it follows the sun (`SkyLook`): a gradient sky, the sun
/// on its way across, and the ground and tree in daylight colours.
struct NightSky: View {
    /// Home only: the tree on the left, standing behind the ground. Its leaves
    /// and the owl in it move, so they are drawn by `HomeScenery` on top.
    var tree = false
    /// The lock steps only: the moon goes up beside their Back button, where
    /// nothing else is, instead of behind the title.
    var moonInCorner = false

    @Environment(\.displayScale) private var displayScale
    @Environment(\.skyLook) private var look

    /// Dots at 55% opacity, in pixels from the top-left.
    private static let dots: [(CGFloat, CGFloat)] = [
        (14, 30), (40, 12), (66, 44), (100, 22), (120, 60), (176, 70), (24, 92), (88, 104), (160, 118),
        (10, 170), (186, 186), (56, 230), (140, 252), (20, 300), (170, 318), (96, 344), (62, 160),
        (118, 196), (34, 210), (176, 230),
    ]
    /// Plus-shaped sparkles, by their top-left pixel.
    private static let sparkles: [(CGFloat, CGFloat)] = [(79, 50), (27, 140), (181, 150), (155, 236), (99, 176)]
    /// Clouds: x, y in pixels and their scale.
    private static let clouds: [(CGFloat, CGFloat, CGFloat)] = [(18, 64, 3), (132, 124, 2), (40, 190, 3), (110, 372, 3)]
    /// Grass tufts: x, width, height in pixels, sitting on the ground.
    private static let tufts: [(CGFloat, CGFloat, CGFloat)] = [
        (0, 6, 2), (14, 4, 3), (40, 8, 2), (70, 3, 4), (96, 10, 2), (130, 4, 3), (158, 6, 2), (184, 11, 4),
    ]

    /// Fainter stars that only show while travelling: across and down as
    /// fractions of the screen, then how near they are. The same every launch.
    private static let deepField: [(CGFloat, CGFloat, CGFloat)] = {
        var seed: UInt64 = 0x5354_4152
        func next() -> CGFloat {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return CGFloat((seed >> 33) % 10_000) / 10_000
        }
        var stars: [(CGFloat, CGFloat, CGFloat)] = []
        for _ in 0..<46 {
            let across = next()
            let down = next()
            let near = 0.1 + next() * 0.42
            stars.append((across, down, near))
        }
        return stars
    }()

    /// Keeps a position on screen by bringing it back in on the other side.
    private static func wrap(_ value: CGFloat, _ span: CGFloat) -> CGFloat {
        guard span > 0 else { return value }
        return value - (value / span).rounded(.down) * span
    }

    /// How long a star's streak is at this speed. Nearer stars streak further.
    private static func streak(_ speed: CGFloat, near: CGFloat) -> CGFloat {
        let steps = (abs(speed) * near / 130).rounded(.down)
        return min(18, steps) * 3
    }

    private static let star = Color(hex: 0xE9E4F7)
    /// The one bright star of a sunset, high on the right.
    private static let eveningStar = Color(hex: 0xFFF6C2)

    /// Height of the ground strip above the bottom safe area.
    static let groundHeight: CGFloat = NightGround.height

    /// The ground, all the way to the bottom edge of the screen: a grass line
    /// with tufts, then soil that darkens in pixel steps, with stones and
    /// specks scattered through it. The scatter is the same on every launch.
    private static func drawGround(in context: inout GraphicsContext, size: CGSize, top: CGFloat, stretch: CGFloat,
                                   shift: CGFloat = 0, colors: SkyLook.Ground) {
        let ground = colors.base.color
        let grass = colors.grass.color
        let soil = colors.soil.color
        let deepSoil = colors.deep.color
        let px: CGFloat = 2
        let flat = FillStyle(antialiased: false)
        let height = size.height - top
        let columns = Int((size.width / px).rounded(.up))
        let rows = Int((height / px).rounded(.up))

        // The ground repeats once per screen width, so it can slide for ever.
        // At rest nothing slides and every piece sits where it always has.
        let period = CGFloat(columns) * px
        let slide = wrap(shift, period)
        func add(_ path: inout Path, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) {
            guard slide > 0 else {
                path.addRect(CGRect(x: x, y: y, width: width, height: height))
                return
            }
            let left = wrap(x - slide, period).rounded()
            path.addRect(CGRect(x: left, y: y, width: width, height: height))
            if left + width > period {
                path.addRect(CGRect(x: left - period, y: y, width: width, height: height))
            }
        }

        context.fill(Path(CGRect(x: 0, y: top, width: size.width, height: height)), with: .color(ground), style: flat)

        // Grass: a line along the top, and tufts standing on it.
        var grassPath = Path(CGRect(x: 0, y: top, width: size.width, height: px))
        for (x, width, tall) in tufts {
            add(&grassPath, (x * px * stretch).rounded(), top - tall * px, width * px, tall * px)
        }

        // A small fixed-seed generator, so the ground never changes between draws.
        var seed: UInt64 = 0x4B45_5948
        func next(_ bound: Int) -> Int {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int((seed >> 33) % UInt64(max(1, bound)))
        }

        // Soil gets darker with depth; each boundary wanders up and down a pixel.
        var soilPath = Path()
        var deepPath = Path()
        let soilRow = max(5, rows * 2 / 5)
        let deepRow = max(soilRow + 4, rows * 7 / 10)
        var soilShift = 0
        var deepShift = 0
        var column = 0
        while column < columns {
            let run = 3 + next(6)
            soilShift = min(1, max(-1, soilShift + next(3) - 1))
            deepShift = min(1, max(-1, deepShift + next(3) - 1))
            let x = CGFloat(column) * px
            let soilY = top + CGFloat(soilRow + soilShift) * px
            let deepY = top + CGFloat(deepRow + deepShift) * px
            // The last run stops at the edge, so the pattern meets itself cleanly.
            let runWidth = CGFloat(min(run, columns - column)) * px
            add(&soilPath, x, soilY, runWidth, size.height - soilY)
            add(&deepPath, x, deepY, runWidth, size.height - deepY)
            column += run
        }
        context.fill(soilPath, with: .color(soil), style: flat)
        context.fill(deepPath, with: .color(deepSoil), style: flat)

        // Specks of lighter earth, a few stones, and short blades below the grass line.
        var stones = Path()
        var shade = Path()
        let specks = columns * rows / 60
        for _ in 0..<specks {
            let x = CGFloat(next(columns)) * px
            let row = 2 + next(max(1, rows - 3))
            let y = top + CGFloat(row) * px
            switch next(6) {
            case 0:
                // A stone: two pixels wide with a darker foot.
                add(&stones, x, y, px * 2, px)
                add(&shade, x, y + px, px * 2, px)
            case 1, 2:
                add(&grassPath, x, y, px * CGFloat(1 + next(3)), px)
            default:
                add(&shade, x, y, px * CGFloat(1 + next(2)), px)
            }
        }
        for _ in 0..<(columns / 5) {
            add(&grassPath, CGFloat(next(columns)) * px, top + px, px, px)
        }
        context.fill(shade, with: .color(deepSoil.opacity(0.7)), style: flat)
        context.fill(grassPath, with: .color(grass), style: flat)
        context.fill(stones, with: .color(colors.stones.color), style: flat)
    }

    /// Draws the whole sky. `travel` slides it sideways; left alone, it is the still sky.
    /// `beforeGround` draws anything that stands on the ground (Home's tree).
    static func paint(in context: inout GraphicsContext, size: CGSize, topInset: CGFloat = 0, bottomInset: CGFloat,
                      travel: SkyTravel = SkyTravel(), look: SkyLook = .night, moonInCorner: Bool = false,
                      beforeGround: ((inout GraphicsContext) -> Void)? = nil) {
        let px: CGFloat = 2
        // The designs are 195 pixels wide; wider phones spread the sky out.
        let stretch = max(1, size.width / 390)
        let flat = FillStyle(antialiased: false)
        let width = size.width
        // A streak trails behind a star: to its right when the sky slides left.
        let trailsRight = travel.speed >= 0

        if travel.deepField {
            var faint = Path()
            var faintTails = Path()
            for (across, down, near) in Self.deepField {
                let left = wrap(across * width - travel.x * near, width).rounded()
                let y = (down * size.height / px).rounded() * px
                faint.addRect(CGRect(x: left, y: y, width: px, height: px))
                let length = streak(travel.speed, near: near)
                if length > 0 {
                    faintTails.addRect(CGRect(x: trailsRight ? left + px : left - length, y: y, width: length, height: px))
                }
            }
            context.fill(faint, with: .color(Self.star.opacity(0.3)), style: flat)
            context.fill(faintTails, with: .color(Self.star.opacity(0.12)), style: flat)
        }

        // Stars fade out at dawn and come back after sunset.
        let starlight = look.stars
        var dots = Path()
        var tails = Path()
        let dotStreak = streak(travel.speed, near: 0.3)
        for (x, y) in Self.dots {
            let left = wrap(x * px * stretch - travel.x * 0.3, width).rounded()
            dots.addRect(CGRect(x: left, y: y * px, width: px, height: px))
            if dotStreak > 0 {
                tails.addRect(CGRect(x: trailsRight ? left + px : left - dotStreak, y: y * px, width: dotStreak, height: px))
            }
        }
        if starlight > 0.01 {
            context.fill(dots, with: .color(Self.star.opacity(0.55 * starlight)), style: flat)
        }

        let sparkleStreak = streak(travel.speed, near: 0.62)
        for (x, y) in Self.sparkles where starlight > 0.01 {
            let left = wrap(x * px * stretch - travel.x * 0.62, width).rounded()
            PixelArt.draw(.star, in: &context, at: CGPoint(x: left, y: y * px), scale: px, tint: Self.star,
                          opacity: starlight)
            if sparkleStreak > 0 {
                tails.addRect(CGRect(x: trailsRight ? left + px * 3 : left - sparkleStreak, y: (y + 1) * px,
                                     width: sparkleStreak, height: px))
            }
        }
        context.fill(tails, with: .color(Self.star.opacity(0.22 * starlight)), style: flat)

        if look.eveningStar > 0.01 {
            PixelArt.draw(.star, in: &context, at: CGPoint(x: (width * 0.77 / px).rounded() * px, y: 196),
                          scale: px, tint: Self.eveningStar, opacity: look.eveningStar,
                          recolor: [0xE9E4F7: Self.eveningStar])
        }

        // Clouds: the top two rows in the cloud's colour, the bottom row lit
        // by a low sun (dawn, sunset) or shaded (day). At night they are one colour.
        for (index, (x, y, scale)) in Self.clouds.enumerated() {
            let left = (wrap(x * px * stretch - travel.x * 0.6 + 80, width + 160) - 80).rounded()
            let unit = scale * px
            let colors = look.clouds[index % look.clouds.count]
            var body = Path()
            body.addRect(CGRect(x: left + 2 * unit, y: y * px, width: 4 * unit, height: unit))
            body.addRect(CGRect(x: left + unit, y: y * px + unit, width: 7 * unit, height: unit))
            context.fill(body, with: .color(colors.body.color), style: flat)
            context.fill(Path(CGRect(x: left, y: y * px + 2 * unit, width: 10 * unit, height: unit)),
                         with: .color(colors.under.color), style: flat)
        }

        // The moon keeps its distance from the right edge, under the header icons.
        // The header starts below the status area, which is taller on phones
        // with a Dynamic Island: there the moon moves down with it, instead
        // of touching the key icon. It sits 6 points lower than the designs'
        // 88 (a 47-point status area) so it clears the pill behind the icons.
        var moonLeft = size.width - 90
        if travel.moonLoop > 0 {
            moonLeft = (wrap(moonLeft - travel.moonShift + 60, travel.moonLoop) - 60).rounded()
        }
        let moonTop = moonInCorner ? topInset + 18 : max(88, topInset + 41)
        if moonInCorner { moonLeft = size.width - 48 }
        if look.moon > 0.01 {
            PixelArt.draw(.moon, in: &context, at: CGPoint(x: moonLeft, y: moonTop),
                          scale: 4, tint: Theme.muted, opacity: look.moon)
        }

        let groundTop = size.height - bottomInset - Self.groundHeight
        if let sun = look.sun {
            drawSun(sun, in: &context, width: width, top: max(topInset + 104, groundTop * 0.14), horizon: groundTop)
        }

        beforeGround?(&context)

        Self.drawGround(in: &context, size: size, top: groundTop, stretch: stretch, shift: travel.x,
                        colors: look.ground)
    }

    /// The sun, 3 points to a pixel, on its arc from the left (sunrise) to
    /// the right (sunset). Low, it is bigger and sinks behind the ground,
    /// which is drawn after it; at sunset flat bands cross its lower half.
    private static func drawSun(_ sun: SkyLook.SunSpot, in context: inout GraphicsContext, width: CGFloat,
                                top: CGFloat, horizon: CGFloat) {
        let unit: CGFloat = 3
        let art = SunArt.shared(radius: sun.radius, rays: sun.rays, stripes: sun.stripes)
        let size = CGFloat(sun.radius * 2) * unit
        let centreY = horizon - CGFloat(sun.height) * (horizon - top - size / 2)
        let origin = CGPoint(x: ((CGFloat(sun.across) * width - size / 2) / unit).rounded() * unit,
                             y: ((centreY - size / 2) / unit).rounded() * unit)
        let place = CGAffineTransform(a: unit, b: 0, c: 0, d: unit, tx: origin.x, ty: origin.y)
        let flat = FillStyle(antialiased: false)
        context.fill(art.rim.applying(place), with: .color(sun.rim.color), style: flat)
        context.fill(art.core.applying(place), with: .color(sun.core.color), style: flat)
        if sun.rays {
            context.fill(art.rays.applying(place), with: .color(sun.ray.color), style: flat)
        }
    }

    var body: some View {
        GeometryReader { geo in
            let topInset = geo.safeAreaInsets.top
            let bottomInset = geo.safeAreaInsets.bottom
            Canvas { context, size in
                // The one gradient in the design: the sky, from the top of the screen to the ground.
                let groundTop = size.height - bottomInset - Self.groundHeight
                context.fill(Path(CGRect(x: 0, y: 0, width: size.width, height: groundTop + 1)),
                             with: .linearGradient(Gradient(colors: look.sky.map(\.color)),
                                                   startPoint: .zero, endPoint: CGPoint(x: 0, y: groundTop)))
                Self.paint(in: &context, size: size, topInset: topInset, bottomInset: bottomInset,
                           look: look, moonInCorner: moonInCorner) { context in
                    guard tree else { return }
                    HomeScene.drawWood(in: &context,
                                       layout: HomeScene.Layout(size: size, topInset: topInset,
                                                                bottomInset: bottomInset, displayScale: displayScale),
                                       colors: look.tree)
                }
            }
            .ignoresSafeArea()
        }
        .background((look.sky.first?.color ?? Theme.night).ignoresSafeArea())
        .accessibilityHidden(true)
    }
}

/// The sun's pixels for one size: a round core with a one-pixel rim, eight
/// short rays when it is high, flat gaps across its lower half when it sets.
struct SunArt {
    let core: Path
    let rim: Path
    let rays: Path

    private static var made: [Int: SunArt] = [:]

    static func shared(radius: Int, rays: Bool, stripes: Bool) -> SunArt {
        let key = radius * 4 + (rays ? 2 : 0) + (stripes ? 1 : 0)
        if let art = made[key] { return art }
        let art = SunArt(radius: radius, rays: rays, stripes: stripes)
        made[key] = art
        return art
    }

    init(radius r: Int, rays: Bool, stripes: Bool) {
        var core = Path()
        var rim = Path()
        let size = r * 2
        let radius = Double(r)
        for j in 0..<size {
            for i in 0..<size {
                let dx = Double(i) + 0.5 - radius
                let dy = Double(j) + 0.5 - radius
                let d = (dx * dx + dy * dy).squareRoot()
                guard d <= radius - 0.15 else { continue }
                if stripes && j > r && (j - r) % 3 == 1 && j < size - 1 { continue }
                let pixel = CGRect(x: i, y: j, width: 1, height: 1)
                if d > radius - 1.2 { rim.addRect(pixel) } else { core.addRect(pixel) }
            }
        }
        var beams = Path()
        if rays {
            let o = r - 1
            for k in 1...2 {
                for (x, y) in [(o, -1 - k), (o + 1, -1 - k), (o, size + k), (o + 1, size + k),
                               (-1 - k, o), (-1 - k, o + 1), (size + k, o), (size + k, o + 1)] {
                    beams.addRect(CGRect(x: x, y: y, width: 1, height: 1))
                }
            }
            let diagonal = Int((Double(r) * 0.78).rounded())
            for (sx, sy) in [(-1, -1), (1, -1), (-1, 1), (1, 1)] {
                let cx = r + sx * (diagonal + 1) - (sx > 0 ? 1 : 0)
                let cy = r + sy * (diagonal + 1) - (sy > 0 ? 1 : 0)
                beams.addRect(CGRect(x: cx, y: cy, width: 1, height: 1))
                beams.addRect(CGRect(x: cx + sx, y: cy + sy, width: 1, height: 1))
            }
        }
        self.core = core
        self.rim = rim
        self.rays = beams
    }
}

/// The header on every main page: the wordmark, with an optional Back row
/// underneath. On the home screen the key and gear icons sit at its right end.
struct AppHeader: View {
    @EnvironmentObject private var state: AppState
    var showsBack = false
    /// Home only: Keys in your hand and Settings, opposite the wordmark.
    var showsNav = false
    /// Extra control at the right end of the Back row, such as the profile's ⋯ menu.
    var trailing: AnyView?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                Text("keyholder")
                    .font(Theme.pixel(18))
                    .tracking(0.5)
                    .foregroundStyle(.skyText)
                    .accessibilityAddTraits(.isHeader)
                if state.isOffline {
                    // Shown instead of an alert: the block and timer keep working offline.
                    Text("Offline")
                        .font(Theme.sans(12, .medium))
                        .foregroundStyle(.skyMuted)
                        .padding(.leading, 8)
                }
                Spacer()
                if showsNav { HeaderNav() }
            }
            .frame(height: 44)

            if showsBack {
                HStack {
                    Button {
                        if !state.path.isEmpty { state.path.removeLast() }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "chevron.left").font(.system(size: 13, weight: .semibold))
                            Text("Back").font(Theme.label)
                        }
                        .foregroundStyle(.skyMuted)
                        .frame(minWidth: 44, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Spacer()
                    if let trailing { trailing }
                }
            }
        }
        .followsSky()
    }
}

/// Keys in your hand and Settings, side by side at the right end of the home
/// header. They are part of the page, so nothing can end up underneath them.
/// (They used to float at the right edge halfway down the screen, where they
/// covered the request cards.)
struct HeaderNav: View {
    @EnvironmentObject private var state: AppState

    var body: some View {
        HStack(spacing: 4) {
            iconButton(.key, label: "Keys in your hand", active: state.path.last == .keys) {
                if state.path.last != .keys { state.path = [.keys] }
            }
            .tourAnchor(.keysButton)
            iconButton(.gear, label: "Settings", active: state.path.last == .settings) {
                if state.path.last != .settings { state.path = [.settings] }
            }
            .tourAnchor(.settingsButton)
        }
        // One pill behind both icons, so they read as buttons against the
        // sky. It sits 2 points inside the 44 pt targets: 88 by 40.
        .background { Capsule().fill(Theme.panel).padding(2) }
        // The icons are smaller than their 44 pt targets; pull the row out so
        // the gear lines up with the right edge of the content below.
        .padding(.trailing, -8)
    }

    private func iconButton(_ sprite: PixelSprite, label: LocalizedStringKey, active: Bool,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            // The pill is a night panel whatever the sky, so the icons keep
            // their night colours: light on dark, by day too.
            PixelArt(sprite, scale: 2.5, tint: active ? Theme.text : Theme.muted)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// The strip of grass along the bottom of every night page.
enum NightGround {
    static let height: CGFloat = 28
}

/// Names and measurements a page's content can use to tell where it is: the
/// home screen's bear needs to know when the page has carried him off the ground.
enum NightPageSpace {
    /// The part of the screen a page scrolls in.
    static let viewport = "nightPage.viewport"
    /// The scrolling content itself.
    static let content = "nightPage.content"
    /// Padding under the content, above the bottom of the page.
    static let bottomPadding: CGFloat = 16
}

private struct NightPageHeightKey: EnvironmentKey {
    static let defaultValue: CGFloat = 0
}

extension EnvironmentValues {
    /// The height of the part of the screen a `NightPage` scrolls in; 0 outside one.
    var nightPageHeight: CGFloat {
        get { self[NightPageHeightKey.self] }
        set { self[NightPageHeightKey.self] = newValue }
    }
}

/// A full page over the night sky: header, then content that scrolls when it
/// has to and otherwise fills the screen (so things can sit at the bottom).
struct NightPage<Content: View>: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var tour: TourController
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.skyLook) private var look
    var showsBack = true
    var trailing: AnyView?
    /// Home only: the tree, the owl and the birds, between the sky and the page.
    var scene: HomeScene?
    @ViewBuilder var content: Content

    init(showsBack: Bool = true, trailing: AnyView? = nil, scene: HomeScene? = nil,
         @ViewBuilder content: () -> Content) {
        self.showsBack = showsBack
        self.trailing = trailing
        self.scene = scene
        self.content = content()
    }

    var body: some View {
        ZStack {
            NightSky(tree: scene != nil)
            if let scene = scene {
                HomeScenery(scene: scene)
            }
            GeometryReader { geo in
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            AppHeader(showsBack: showsBack, showsNav: !showsBack, trailing: trailing)
                            content
                        }
                        .padding(.horizontal, 24)
                        .padding(.top, 4)
                        .padding(.bottom, NightPageSpace.bottomPadding)
                        .frame(minHeight: geo.size.height, alignment: .top)
                        .coordinateSpace(name: NightPageSpace.content)
                        .environment(\.nightPageHeight, geo.size.height)
                        // The ground starts this far above the bottom of the safe area.
                        .environment(\.skyGround, geo.frame(in: .global).maxY - NightGround.height)
                    }
                    .scrollIndicators(.hidden)
                    .refreshable { await state.refresh() }
                    // The tour's next target may be further down the page.
                    .onChange(of: tour.currentAnchor) { _, anchor in
                        guard let anchor else { return }
                        Task {
                            // Let a page that was just pushed lay out first.
                            try? await Task.sleep(nanoseconds: 450_000_000)
                            // In the middle, unless that leaves no room for the bubble
                            // under it (about 230 points): then near the top.
                            let tall = (tour.targetFrame?.height ?? 0) > geo.size.height - 460
                            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) {
                                proxy.scrollTo(anchor, anchor: tall ? UnitPoint(x: 0.5, y: 0.08) : .center)
                            }
                        }
                    }
                }
            }
            .coordinateSpace(name: NightPageSpace.viewport)
        }
        // Anything not placed with `followsSky()` reads as if near the top.
        .environment(\.skyInk, look.ink(top: 0.08, bottom: 0.3))
        .foregroundStyle(.skyText)
        .font(Theme.body)
        .tint(Theme.accent)
        .toolbar(.hidden, for: .navigationBar)
        // Controls keep their night look; the status bar follows the sky (`HomeView`).
        .environment(\.colorScheme, .dark)
    }
}

/// Swipe from the left edge to go back. iOS turns that gesture off when the
/// navigation bar is hidden, as it is on every main page; this turns it back
/// on whenever there is a page to go back to. `BackSwipe` adds the same from
/// anywhere else on the page.
extension UINavigationController: UIGestureRecognizerDelegate {
    override open func viewDidLoad() {
        super.viewDidLoad()
        interactivePopGestureRecognizer?.delegate = self
        BackSwipe.add(to: self)
    }

    public func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        viewControllers.count > 1
    }
}

/// Swipe right from anywhere on a page to go back a page. The edge keeps its
/// own swipe, which follows the finger: this one waits for it to pass on the
/// touch. Then a clear swipe to the right goes back once it has travelled far
/// enough, or on a quick flick. A finger
/// away from the edge is usually scrolling, so the swipe has to head right
/// and stay close to level; scrolling up and down never goes back.
/// (iOS 26 has a swipe like this of its own, but not with the navigation bar
/// hidden, and it can't be turned back on the way the edge one can.)
final class BackSwipe: NSObject, UIGestureRecognizerDelegate {
    /// How far a swipe travels before it goes back.
    static let distance: CGFloat = 56
    /// The speed of a flick that goes back sooner.
    static let flickSpeed: CGFloat = 700

    private weak var navigation: UINavigationController?
    private var wentBack = false
    private static var key: UInt8 = 0

    static func add(to navigation: UINavigationController) {
        let swipe = BackSwipe()
        swipe.navigation = navigation
        let pan = UIPanGestureRecognizer(target: swipe, action: #selector(handle(_:)))
        pan.delegate = swipe
        pan.maximumNumberOfTouches = 1
        // A touch at the edge is the edge swipe's; this one gets the rest.
        if let edge = navigation.interactivePopGestureRecognizer { pan.require(toFail: edge) }
        navigation.view.addGestureRecognizer(pan)
        // A gesture doesn't keep its target or delegate: the controller keeps it.
        objc_setAssociatedObject(navigation, &key, swipe, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
    }

    /// Heading right, within `slope` of level (0.6 is about 30 degrees).
    static func headsRight(_ move: CGPoint, slope: CGFloat) -> Bool {
        move.x > 0 && abs(move.y) <= move.x * slope
    }

    /// Whether a swipe so far is clear enough to go back.
    static func goesBack(translation: CGPoint, velocity: CGPoint, ended: Bool) -> Bool {
        if translation.x >= distance && headsRight(translation, slope: 0.6) { return true }
        return ended && translation.x >= 16 && velocity.x >= flickSpeed && headsRight(velocity, slope: 0.6)
    }

    private var canGoBack: Bool {
        guard let navigation else { return false }
        return navigation.viewControllers.count > 1 && navigation.transitionCoordinator == nil
            && navigation.presentedViewController == nil
    }

    @objc private func handle(_ pan: UIPanGestureRecognizer) {
        guard let view = pan.view else { return }
        switch pan.state {
        case .began:
            wentBack = false
        case .changed, .ended:
            guard !wentBack, canGoBack,
                  Self.goesBack(translation: pan.translation(in: view), velocity: pan.velocity(in: view),
                                ended: pan.state == .ended) else { return }
            wentBack = true
            navigation?.popViewController(animated: true)
        default:
            break
        }
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard canGoBack, let pan = gestureRecognizer as? UIPanGestureRecognizer, let view = pan.view else { return false }
        return Self.headsRight(pan.velocity(in: view), slope: 1)
    }

    /// Switches and sliders keep their own drags.
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        !(touch.view is UISwitch || touch.view is UISlider)
    }

    /// The page may scroll a little while the swipe goes on: only a swipe
    /// that stays close to level goes back.
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        other.view is UIScrollView
    }
}
