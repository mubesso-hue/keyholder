import SwiftUI

/// The background of every screen: a flat night with pixel stars, a moon under
/// the header icons, a few clouds and a strip of ground along the bottom.
/// Drawn at 2 points per pixel, from the coordinates in the designs.
struct NightSky: View {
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

    /// Height of the ground strip above the bottom safe area.
    static let groundHeight: CGFloat = 28

    var body: some View {
        GeometryReader { geo in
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
                PixelArt.draw(.moon, in: &context, at: CGPoint(x: size.width - 90, y: 88), scale: 4, tint: Theme.muted)

                let groundTop = size.height - bottomInset - Self.groundHeight
                context.fill(Path(CGRect(x: 0, y: groundTop, width: size.width, height: size.height - groundTop)),
                             with: .color(Self.ground), style: flat)
                var tufts = Path()
                for (x, width, height) in Self.tufts {
                    tufts.addRect(CGRect(x: (x * px * stretch).rounded(), y: groundTop - height * px,
                                         width: width * px, height: height * px))
                }
                context.fill(tufts, with: .color(Self.grass), style: flat)
            }
            .ignoresSafeArea()
        }
        .background(Theme.night.ignoresSafeArea())
        .accessibilityHidden(true)
    }
}

/// The header on every main page: wordmark, key icon (keys in your hand) and
/// gear icon (settings), with an optional Back row underneath.
struct AppHeader: View {
    @EnvironmentObject private var state: AppState
    var showsBack = false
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
                iconButton(.key, label: "Keys in your hand", active: state.path.last == .keys) {
                    if state.path.last != .keys { state.path = [.keys] }
                }
                iconButton(.gear, label: "Settings", active: state.path.last == .settings) {
                    if state.path.last != .settings { state.path = [.settings] }
                }
            }
            .frame(height: 44)
            .padding(.trailing, -12)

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

/// A full page over the night sky: header, then content that scrolls when it
/// has to and otherwise fills the screen (so things can sit at the bottom).
struct NightPage<Content: View>: View {
    @EnvironmentObject private var state: AppState
    var showsBack = true
    var trailing: AnyView?
    @ViewBuilder var content: Content

    init(showsBack: Bool = true, trailing: AnyView? = nil, @ViewBuilder content: () -> Content) {
        self.showsBack = showsBack
        self.trailing = trailing
        self.content = content()
    }

    var body: some View {
        ZStack {
            NightSky()
            GeometryReader { geo in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        AppHeader(showsBack: showsBack, trailing: trailing)
                        content
                    }
                    .padding(.horizontal, 24)
                    .padding(.top, 4)
                    .padding(.bottom, 16)
                    .frame(minHeight: geo.size.height, alignment: .top)
                }
                .scrollIndicators(.hidden)
                .refreshable { await state.refresh() }
            }
        }
        .foregroundStyle(Theme.text)
        .font(Theme.body)
        .tint(Theme.accent)
        .toolbar(.hidden, for: .navigationBar)
        .preferredColorScheme(.dark)
    }
}
