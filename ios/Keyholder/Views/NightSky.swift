import SwiftUI
import UIKit

/// The background of every screen: a flat night with pixel stars, a moon under
/// the header icons, a few clouds and a strip of ground along the bottom.
/// Drawn at 2 points per pixel, from the coordinates in the designs.
struct NightSky: View {
    /// Home only: the tree on the left, standing behind the ground. Its leaves
    /// and the owl in it move, so they are drawn by `HomeScenery` on top.
    var tree = false

    @Environment(\.displayScale) private var displayScale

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

    private static let star = Color(hex: 0xE9E4F7)
    private static let ground = Color(hex: 0x2C3354)
    private static let grass = Color(hex: 0x353D62)

    private static let soil = Color(hex: 0x272D4B)
    private static let deepSoil = Color(hex: 0x222742)

    /// Height of the ground strip above the bottom safe area.
    static let groundHeight: CGFloat = NightGround.height

    /// The ground, all the way to the bottom edge of the screen: a grass line
    /// with tufts, then soil that darkens in pixel steps, with stones and
    /// specks scattered through it. The scatter is the same on every launch.
    private static func drawGround(in context: inout GraphicsContext, size: CGSize, top: CGFloat, stretch: CGFloat) {
        let px: CGFloat = 2
        let flat = FillStyle(antialiased: false)
        let height = size.height - top
        let columns = Int((size.width / px).rounded(.up))
        let rows = Int((height / px).rounded(.up))

        context.fill(Path(CGRect(x: 0, y: top, width: size.width, height: height)), with: .color(ground), style: flat)

        // Grass: a line along the top, and tufts standing on it.
        var grassPath = Path(CGRect(x: 0, y: top, width: size.width, height: px))
        for (x, width, tall) in tufts {
            grassPath.addRect(CGRect(x: (x * px * stretch).rounded(), y: top - tall * px,
                                     width: width * px, height: tall * px))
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
            soilPath.addRect(CGRect(x: x, y: soilY, width: CGFloat(run) * px, height: size.height - soilY))
            deepPath.addRect(CGRect(x: x, y: deepY, width: CGFloat(run) * px, height: size.height - deepY))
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
                stones.addRect(CGRect(x: x, y: y, width: px * 2, height: px))
                shade.addRect(CGRect(x: x, y: y + px, width: px * 2, height: px))
            case 1, 2:
                grassPath.addRect(CGRect(x: x, y: y, width: px * CGFloat(1 + next(3)), height: px))
            default:
                shade.addRect(CGRect(x: x, y: y, width: px * CGFloat(1 + next(2)), height: px))
            }
        }
        for _ in 0..<(columns / 5) {
            grassPath.addRect(CGRect(x: CGFloat(next(columns)) * px, y: top + px, width: px, height: px))
        }
        context.fill(shade, with: .color(deepSoil.opacity(0.7)), style: flat)
        context.fill(grassPath, with: .color(grass), style: flat)
        context.fill(stones, with: .color(Theme.divider), style: flat)
    }

    var body: some View {
        GeometryReader { geo in
            let topInset = geo.safeAreaInsets.top
            let bottomInset = geo.safeAreaInsets.bottom
            Canvas { context, size in
                let px: CGFloat = 2
                // The designs are 195 pixels wide; wider phones spread the sky out.
                let stretch = max(1, size.width / 390)
                let flat = FillStyle(antialiased: false)

                var dots = Path()
                for (x, y) in Self.dots {
                    dots.addRect(CGRect(x: (x * px * stretch).rounded(), y: y * px, width: px, height: px))
                }
                context.fill(dots, with: .color(Self.star.opacity(0.55)), style: flat)

                for (x, y) in Self.sparkles {
                    PixelArt.draw(.star, in: &context,
                                  at: CGPoint(x: (x * px * stretch).rounded(), y: y * px),
                                  scale: px, tint: Self.star)
                }

                for (x, y, scale) in Self.clouds {
                    PixelArt.draw(.cloud, in: &context,
                                  at: CGPoint(x: (x * px * stretch).rounded(), y: y * px),
                                  scale: scale * px, tint: Theme.muted)
                }

                // The moon keeps its distance from the right edge, under the header icons.
                // The header starts below the status area, which is taller on phones
                // with a Dynamic Island: there the moon moves down with it, instead
                // of touching the key icon. (The designs' 88 is a 47-point status area.)
                PixelArt.draw(.moon, in: &context, at: CGPoint(x: size.width - 90, y: max(88, topInset + 41)),
                              scale: 4, tint: Theme.muted)

                if tree {
                    HomeScene.drawWood(in: &context,
                                       layout: HomeScene.Layout(size: size, topInset: topInset,
                                                                bottomInset: bottomInset, displayScale: displayScale))
                }

                Self.drawGround(in: &context, size: size, top: size.height - bottomInset - Self.groundHeight,
                                stretch: stretch)
            }
            .ignoresSafeArea()
        }
        .background(Theme.night.ignoresSafeArea())
        .accessibilityHidden(true)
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
                    .foregroundStyle(Theme.text)
                    .accessibilityAddTraits(.isHeader)
                if state.isOffline {
                    // Shown instead of an alert: the block and timer keep working offline.
                    Text("Offline")
                        .font(Theme.sans(12, .medium))
                        .foregroundStyle(Theme.muted)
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
                        .foregroundStyle(Theme.muted)
                        .frame(minWidth: 44, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Spacer()
                    if let trailing { trailing }
                }
            }
        }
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
        // The icons are smaller than their 44 pt targets; pull the row out so
        // the gear lines up with the right edge of the content below.
        .padding(.trailing, -8)
    }

    private func iconButton(_ sprite: PixelSprite, label: String, active: Bool,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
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
                    }
                    .scrollIndicators(.hidden)
                    .refreshable { await state.refresh() }
                    // The tour's next target may be further down the page.
                    .onChange(of: tour.currentAnchor) { _, anchor in
                        guard let anchor else { return }
                        Task {
                            // Let a page that was just pushed lay out first.
                            try? await Task.sleep(nanoseconds: 450_000_000)
                            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) {
                                proxy.scrollTo(anchor, anchor: .center)
                            }
                        }
                    }
                }
            }
            .coordinateSpace(name: NightPageSpace.viewport)
        }
        .foregroundStyle(Theme.text)
        .font(Theme.body)
        .tint(Theme.accent)
        .toolbar(.hidden, for: .navigationBar)
        .preferredColorScheme(.dark)
    }
}

/// Swipe from the left edge to go back. iOS turns that gesture off when the
/// navigation bar is hidden, as it is on every main page; this turns it back
/// on whenever there is a page to go back to.
extension UINavigationController: UIGestureRecognizerDelegate {
    override open func viewDidLoad() {
        super.viewDidLoad()
        interactivePopGestureRecognizer?.delegate = self
    }

    public func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        viewControllers.count > 1
    }
}
