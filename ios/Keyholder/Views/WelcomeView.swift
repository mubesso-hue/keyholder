import SwiftUI

/// The welcome before sign-up: nine short beats that follow the bear across
/// the night sky. Each has one headline and one line, and a small scene that
/// plays by itself. Next at the bottom flies on to the following beat; the
/// dashes above it show how far along you are.
/// Shown once, to someone who hasn't signed in on this phone before.
struct WelcomeView: View {
    /// Called when the person is ready to sign up.
    let onDone: () -> Void
    @StateObject private var stage = WelcomeStage()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            let insets = geo.safeAreaInsets
            let screen = CGSize(width: geo.size.width + insets.leading + insets.trailing,
                                height: geo.size.height + insets.top + insets.bottom)
            ZStack {
                WelcomeSky(stage: stage, bottomInset: insets.bottom)
                VStack(spacing: 0) {
                    header
                    WelcomeSceneArea(stage: stage, screen: screen)
                    words
                    footer
                }
            }
        }
        .background(Theme.night.ignoresSafeArea())
        .font(Theme.body)
        .foregroundStyle(Theme.text)
        .preferredColorScheme(.dark)
        .gesture(swipe)
        .sensoryFeedback(.selection, trigger: stage.beat)
        .sensoryFeedback(.impact(weight: .light), trigger: stage.locks)
        .onAppear { stage.begin(calm: reduceMotion) }
        .onChange(of: reduceMotion) { _, calm in stage.setCalm(calm) }
        .onDisappear { stage.stop() }
    }

    // MARK: Pieces

    private var header: some View {
        HStack {
            Text("keyholder")
                .font(Theme.pixel(18))
                .tracking(0.5)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            Button("Skip") { onDone() }
                .buttonStyle(TextActionStyle(color: Theme.muted, size: 15))
                .frame(minWidth: 44, minHeight: 44, alignment: .trailing)
        }
        .frame(height: 44)
        .padding(.horizontal, 24)
        .padding(.top, 4)
    }

    private var words: some View {
        ZStack(alignment: .bottomLeading) {
            // Every beat's words, unseen: the tallest sets the height, so the
            // stage above stays where it is from one beat to the next.
            ForEach(0..<WelcomeBeat.all.count, id: \.self) { index in
                WelcomeWords(beat: WelcomeBeat.all[index])
                    .hidden()
                    .accessibilityHidden(true)
            }
            WelcomeWords(beat: WelcomeBeat.all[stage.shown])
                .offset(x: stage.slide)
                .opacity(stage.content == .resting ? 1 : 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 24)
        .padding(.top, 8)
        .padding(.bottom, 20)
    }

    private var footer: some View {
        VStack(spacing: 8) {
            WelcomeDashes(count: WelcomeBeat.all.count, beat: stage.beat, filled: stage.filled) { index in
                stage.go(index)
            }
            Button {
                advance()
            } label: {
                HStack(spacing: 8) {
                    Text(stage.isLast ? String(localized: "Get started") : String(localized: "Next"))
                    if stage.cue {
                        PixelArt(.chevronRight, scale: 2, tint: Theme.night)
                            .offset(x: stage.tick ? 4 : 0)
                    }
                }
            }
            .buttonStyle(PrimaryButtonStyle())
            .offset(y: stage.lift)
        }
        .padding(.horizontal, 24)
        // Clear of the ground strip.
        .padding(.bottom, NightSky.groundHeight + 12)
    }

    /// Swipe left for the next beat, right for the one before.
    private var swipe: some Gesture {
        DragGesture(minimumDistance: 24)
            .onEnded { value in
                let across = value.translation.width
                let down = value.translation.height
                guard abs(across) > 56, abs(down) < 44 else { return }
                if across < 0 {
                    advance()
                } else {
                    stage.go(stage.beat - 1)
                }
            }
    }

    private func advance() {
        if stage.isLast {
            onDone()
        } else {
            stage.go(stage.beat + 1)
        }
    }
}

// MARK: - Words and progress

/// A beat's headline and line.
private struct WelcomeWords: View {
    let beat: WelcomeBeat

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !beat.title.isEmpty {
                TitleText(beat.title, size: 54)
            }
            Text(beat.line)
                .font(Theme.sans(17))
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// One dash per beat. Those behind you are full; the current one fills while
/// its scene plays. Tapping a dash flies straight to that beat.
private struct WelcomeDashes: View {
    let count: Int
    let beat: Int
    let filled: Int
    let jump: (Int) -> Void

    var body: some View {
        HStack(spacing: 6) {
            ForEach(0..<count, id: \.self) { index in
                Rectangle()
                    .fill(Theme.divider)
                    .overlay(alignment: .leading) {
                        Rectangle()
                            .fill(Theme.allowance)
                            .scaleEffect(x: index <= filled ? 1 : 0, y: 1, anchor: .leading)
                            // A beat left before its dash had filled is full at once, not still filling.
                            .id(index < beat ? 1 : 0)
                    }
                    .frame(height: 4)
                    .frame(maxWidth: .infinity, minHeight: 24)
                    .contentShape(Rectangle())
                    .onTapGesture { jump(index) }
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Step \(beat + 1) of \(count)")
    }
}

// MARK: - The sky and the stage

/// The night sky, sliding by as the bear flies.
private struct WelcomeSky: View {
    let stage: WelcomeStage
    let bottomInset: CGFloat

    var body: some View {
        TimelineView(.animation) { timeline in
            let travel = stage.script.sky(at: timeline.date)
            Canvas { context, size in
                NightSky.paint(in: &context, size: size, bottomInset: bottomInset, travel: travel)
            }
            .ignoresSafeArea()
        }
        .accessibilityHidden(true)
    }
}

/// The space between the header and the words. The 390 × 312 stage sits in
/// the middle of it, shrunk to fit on a small phone. The bears and anything
/// in flight are drawn on a canvas the size of the whole screen, so they can
/// drift in from beyond the edge.
private struct WelcomeSceneArea: View {
    @ObservedObject var stage: WelcomeStage
    let screen: CGSize

    var body: some View {
        GeometryReader { geo in
            let area = geo.frame(in: .global)
            let fit = min(geo.size.width / WelcomeStageBox.width, geo.size.height / WelcomeStageBox.height)
            let k = max(0.5, min(1, fit))
            let origin = CGPoint(x: area.midX - WelcomeStageBox.width * k / 2,
                                 y: area.midY - WelcomeStageBox.height * k / 2)
            ZStack {
                WelcomeProps(stage: stage)
                    .scaleEffect(k)
                    .offset(x: stage.slide)
                    .opacity(stage.content == .resting ? 1 : 0)
                    .position(x: geo.size.width / 2, y: geo.size.height / 2)
                WelcomeActors(stage: stage, origin: origin, k: k)
                    .frame(width: screen.width, height: screen.height)
                    .position(x: screen.width / 2 - area.minX, y: screen.height / 2 - area.minY)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }
}

/// The bears, what flies between them, and the sparks.
private struct WelcomeActors: View {
    let stage: WelcomeStage
    let origin: CGPoint
    let k: CGFloat

    var body: some View {
        TimelineView(.animation) { timeline in
            let painter = WelcomePainter(script: stage.script, now: timeline.date, origin: origin, k: k)
            Canvas { context, _ in
                painter.paint(in: &context)
            }
        }
    }
}

// MARK: - The parts of a scene you can read or tap

/// Laid out on the stage in its own points, from the top-left corner.
private struct WelcomeProps: View {
    @ObservedObject var stage: WelcomeStage

    private static let tileColors: [UInt32] = [0xF2A3A8, 0x9DB8F2, 0xF3C977, 0xA8DDB5, 0xCBC3F0, 0xFFD3C2]
    private static let tileGlyphs: [PixelSprite] = [
        .glyphHeart, .glyphChat, .glyphPlay, .glyphCamera, .glyphNote, .glyphBag,
    ]

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            switch stage.shown {
            case 0: bubble
            case 2: limits.accessibilityHidden(true)
            case 4: tiles.accessibilityHidden(true)
            case 5: seen.accessibilityHidden(true)
            case 6: askButton.accessibilityHidden(true)
            default: EmptyView()
            }
        }
        .frame(width: WelcomeStageBox.width, height: WelcomeStageBox.height, alignment: .topLeading)
    }

    // MARK: Beat 1: the speech bubble

    private var bubble: some View {
        VStack(spacing: 0) {
            VStack(spacing: -2) {
                Self.typed(WelcomeStage.greeting, stage.typed)
                    .font(Theme.title(40))
                WelcomeHeavyLine(text: "keyholder", shown: stage.typed - WelcomeStage.greeting.count, size: 40)
            }
            .padding(.horizontal, 26)
            .padding(.top, 14)
            .padding(.bottom, 18)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Theme.panel))
            PixelArt(.bubbleTail, scale: 2)
                .offset(y: -1)
        }
        .scaleEffect(stage.bubble ? 1 : 0.01, anchor: .bottom)
        .opacity(stage.bubble ? 1 : 0)
        .frame(width: WelcomeStageBox.width)
        .offset(y: 14)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Welcome to Keyholder")
        .accessibilityAddTraits(.isHeader)
    }

    /// The first `count` letters in the text colour, the rest unseen but
    /// still taking up their room, so nothing shifts as the words appear.
    fileprivate static func typed(_ text: String, _ count: Int) -> Text {
        let cut = min(max(count, 0), text.count)
        let seen = String(text.prefix(cut))
        let unseen = String(text.dropFirst(cut))
        return Text(seen).foregroundColor(Theme.text) + Text(unseen).foregroundColor(.clear)
    }

    // MARK: Beat 3: a limit that doesn't hold

    private var limits: some View {
        ZStack(alignment: .topLeading) {
            limitCard
                .rotationEffect(.degrees(stage.limit == .falling ? 9 : 0))
                .offset(x: 56, y: 112 + limitDrop)
                .opacity(stage.limit == .resting ? 1 : 0)
            HStack(spacing: 6) {
                Text("Limits ignored")
                    .font(Theme.sans(14))
                    .foregroundStyle(Theme.muted)
                Text(verbatim: "\(stage.ignored)")
                    .font(Theme.pixel(18))
                    .foregroundStyle(Theme.allowance)
            }
            .frame(width: WelcomeStageBox.width)
            .offset(y: 280)
            .opacity(stage.ignored > 0 ? 1 : 0)
        }
    }

    private var limitDrop: CGFloat {
        switch stage.limit {
        case .resting: return 0
        case .falling: return 190
        case .above: return -70
        }
    }

    private var limitCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                PixelArt(.hourglass, scale: 2, tint: Theme.muted)
                Text("Time limit")
                    .font(Theme.sans(13, .medium))
                    .foregroundStyle(Theme.muted)
            }
            Text("You’ve reached your limit for today.")
                .font(Theme.sans(16, .semibold))
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Text("OK")
                    .font(Theme.sans(14, .medium))
                    .foregroundStyle(Theme.muted)
                    .frame(maxWidth: .infinity, minHeight: 40)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.night))
                Button {
                    stage.ignoreLimit()
                } label: {
                    Text("Ignore Limit")
                        .font(Theme.sans(14, .medium))
                        .foregroundStyle(stage.pressed ? Theme.night : Theme.accent)
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(stage.pressed ? Theme.accent : Theme.night))
                }
                .buttonStyle(.plain)
                .modifier(WelcomeTapCue(radius: 10, active: !stage.pressed))
            }
        }
        .padding(16)
        .frame(width: 278, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Theme.panel))
    }

    // MARK: Beat 5: choosing what to lock

    private var tiles: some View {
        ZStack(alignment: .topLeading) {
            ForEach(0..<6, id: \.self) { index in
                tile(index)
                    .offset(x: 91 + CGFloat(index % 3) * 74, y: 120 + CGFloat(index / 3) * 74)
            }
            Text("Tap a tile to lock or unlock it")
                .font(Theme.sans(14))
                .foregroundStyle(Theme.muted)
                .frame(width: WelcomeStageBox.width)
                .offset(y: 272)
                .opacity(stage.hint ? 1 : 0)
        }
    }

    private func tile(_ index: Int) -> some View {
        let isLocked = stage.locked.contains(index)
        let isShown = index < stage.tiles
        let color = Color(hex: Self.tileColors[index])
        return Button {
            stage.toggleTile(index)
        } label: {
            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Theme.panel)
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(color.opacity(isLocked ? 0.3 : 1))
                PixelArt(Self.tileGlyphs[index], scale: 4)
                    .opacity(isLocked ? 0.4 : 1)
            }
            .frame(width: 60, height: 60)
            .overlay(alignment: .bottomTrailing) {
                if isLocked {
                    WelcomeLockBadge()
                        .offset(x: 7, y: 7)
                        .transition(.asymmetric(insertion: .offset(y: -14).combined(with: .opacity),
                                                removal: .opacity))
                }
            }
        }
        .buttonStyle(.plain)
        .scaleEffect(isShown ? 1 : 0.4)
        .opacity(isShown ? 1 : 0)
    }

    // MARK: Beat 6: what the keyholder sees

    private var seen: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("What your keyholder sees")
                .font(Theme.sans(13, .medium))
                .foregroundStyle(Theme.muted)
            HStack(spacing: 10) {
                ForEach(0..<4, id: \.self) { slot in
                    mini(slot)
                }
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(verbatim: "4")
                    .font(Theme.pixel(20))
                    .foregroundStyle(Theme.allowance)
                Text("apps locked")
                    .font(Theme.sans(15))
            }
        }
        .padding(16)
        .frame(width: 278, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Theme.panel))
        .offset(x: 56, y: 120)
    }

    /// One of the locked tiles: its app at first, then a blank with a lock.
    private func mini(_ slot: Int) -> some View {
        let tile = WelcomeStage.lockedTiles[slot]
        let isBlank = stage.blank[slot]
        let color = isBlank ? Theme.night : Color(hex: Self.tileColors[tile])
        return ZStack {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(color)
            if isBlank {
                PixelArt(.lock, scale: 3, tint: Theme.muted)
            } else {
                PixelArt(Self.tileGlyphs[tile], scale: 3)
            }
        }
        .frame(width: 44, height: 44)
        .scaleEffect(x: stage.squashed[slot] ? 0.02 : 1, y: 1)
    }

    // MARK: Beat 7: asking for time

    private var askButton: some View {
        Button("Ask for 15 min") { stage.ask() }
            .buttonStyle(SecondaryButtonStyle(onSky: true))
            .disabled(stage.asking)
            .modifier(WelcomeTapCue(radius: 12, active: !stage.asking))
            .frame(width: WelcomeStageBox.width)
            .offset(y: 264)
    }
}

/// "keyholder" in the bubble, drawn heavy like the stressed words in a
/// title: the same letters nine times a hair apart.
private struct WelcomeHeavyLine: View {
    let text: String
    let shown: Int
    let size: CGFloat

    private static let directions: [(CGFloat, CGFloat)] = [
        (0, 0), (1, 0), (-1, 0), (0, 1), (0, -1), (0.7, 0.7), (-0.7, 0.7), (0.7, -0.7), (-0.7, -0.7),
    ]

    var body: some View {
        let spread = size * 0.022
        ZStack {
            ForEach(0..<Self.directions.count, id: \.self) { index in
                WelcomeProps.typed(text, shown)
                    .font(Theme.title(size))
                    .tracking(size * 0.04)
                    .offset(x: Self.directions[index].0 * spread, y: Self.directions[index].1 * spread)
            }
        }
    }
}

/// The small lock in the corner of a locked tile.
private struct WelcomeLockBadge: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 9, style: .continuous)
            .fill(Theme.night)
            .frame(width: 29, height: 29)
            .overlay(PixelArt(.lock, scale: 3, tint: Theme.text))
    }
}

/// A soft blinking outline on the things you can tap in a scene.
private struct WelcomeTapCue: ViewModifier {
    let radius: CGFloat
    var active = true
    @State private var lit = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .overlay(
                RoundedRectangle(cornerRadius: radius + 3, style: .continuous)
                    .stroke(Theme.allowance, lineWidth: 2)
                    .padding(-3)
                    .opacity(active && (lit || reduceMotion) ? 1 : 0)
                    .allowsHitTesting(false)
            )
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeInOut(duration: 0.6).repeatForever(autoreverses: true)) {
                    lit = true
                }
            }
    }
}
