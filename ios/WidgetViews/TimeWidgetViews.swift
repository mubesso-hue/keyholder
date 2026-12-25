import SwiftUI

/// The words for each status, in one place for every size.
struct TimeWords: Equatable {
    /// Beside the lock on the Home Screen: "Allowance", "From Sam", or just "Keyholder".
    let label: String
    let headline: String
    /// Under it, when there is no bar.
    let line: String?
    /// On the Lock Screen: the title and what follows it.
    let title: String
    let detail: String
    /// How much of the bar is left, for time counted by use.
    let share: Double?
    let isOpen: Bool
    /// The same in fewer words, for a long name in a small widget.
    private(set) var shortLabel: String?
    private(set) var shortLine: String?

    init(_ status: LockStatus, holder: String?, at date: Date) {
        let name = holder ?? String(localized: "Your keyholder")
        isOpen = status.isOpen
        switch status {
        case .notLocked:
            label = "Keyholder"
            headline = String(localized: "Not locked")
            line = String(localized: "Lock my apps")
            title = headline
            detail = String(localized: "Tap to lock")
            share = nil
        case .locked:
            label = "Keyholder"
            headline = String(localized: "Locked")
            line = String(localized: "\(name) has your key")
            title = headline
            detail = String(localized: "\(name) has your key")
            shortLine = String(localized: "Your key is safe")
            share = nil
        case .focus(let until):
            label = "Keyholder"
            headline = String(localized: "Focus")
            line = String(localized: "until \(Self.clock(until))")
            title = headline
            detail = String(localized: "until \(Self.clock(until))")
            share = nil
        case .allowance(let left, let whole):
            label = String(localized: "Allowance")
            headline = LockStatus.span(minutes: left)
            line = nil
            title = label
            detail = String(localized: "\(headline) left")
            share = Double(left) / Double(max(1, whole))
        case .given(let left, let whole):
            label = String(localized: "From \(name)")
            shortLabel = name
            headline = LockStatus.span(minutes: left)
            line = nil
            title = label
            detail = String(localized: "\(headline) left")
            share = Double(left) / Double(max(1, whole))
        case .clock(let until):
            label = String(localized: "From \(name)")
            shortLabel = name
            headline = LockStatus.span(minutes: LockStatus.minutesLeft(until: until, at: date))
            line = String(localized: "until \(Self.clock(until))")
            title = label
            detail = String(localized: "\(headline) left")
            share = nil
        }
    }

    /// "17:00", or "5:00 PM" where that's how it's written.
    static func clock(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }

    var lock: PixelSprite { isOpen ? .lockOpen : .lockShut }
}

/// The time widget on the Home Screen, without its sky (`WidgetScene`).
struct TimeWidgetHome: View {
    let status: LockStatus
    let holder: String?
    let date: Date
    let look: SkyLook
    var wide = false
    /// Off when iOS draws the Home Screen in one tint, without the sky.
    var fullColor = true

    var body: some View {
        let words = TimeWords(status, holder: holder, at: date)
        let ink = look.widgetInk
        WidgetWords(label: words.label, shortLabel: words.shortLabel, labelInset: wide ? 0 : 24,
                    lock: words.lock, headline: words.headline, ink: ink) {
            if let share = words.share {
                WidgetBar(share: share, color: barColor, empty: fullColor ? look.widgetBarEmpty : .white.opacity(0.25))
                    .frame(maxWidth: 126)
                    .padding(.top, 9)
            } else if let line = words.line {
                WidgetLine(text: line, short: words.shortLine, ink: ink)
            }
        }
        // Clear of the owl's branch, which starts right of the middle.
        .frame(maxWidth: wide ? 210 : .infinity, alignment: .leading)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.horizontal, 16)
        .padding(.top, 15)
        .accessibilityElement(children: .combine)
        .overlay(alignment: .bottomTrailing) {
            if wide && canAsk { askButton }
        }
    }

    /// Gold for the allowance, mint for time the keyholder gave, as on the home page.
    private var barColor: Color {
        if case .given = status { return Theme.given }
        return Theme.allowance
    }

    /// As on the home page: not while a clock already runs, nor without a lock.
    private var canAsk: Bool {
        switch status {
        case .locked, .focus, .allowance, .given: return true
        case .notLocked, .clock: return false
        }
    }

    private var askButton: some View {
        let ink = look.widgetButtonInk
        return Link(destination: WidgetLink.ask) {
            WidgetFit(text: String(localized: "Ask \(holder ?? String(localized: "your keyholder"))"),
                      short: String(localized: "Ask for time"), size: 14, weight: .semibold)
                .foregroundStyle(fullColor ? ink.buttonText.color : .white)
                .padding(.horizontal, 14)
                .frame(height: 36)
                .background(RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(fullColor ? ink.buttonFill.color : .white.opacity(0.18)))
        }
        .frame(maxWidth: 170, alignment: .trailing)
        .padding(.trailing, 14)
        .padding(.bottom, 13)
    }
}

/// On the Lock Screen, under the clock. One colour: iOS tints it.
struct TimeWidgetRectangle: View {
    let status: LockStatus
    let holder: String?
    let date: Date

    var body: some View {
        let words = TimeWords(status, holder: holder, at: date)
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 6) {
                PixelArt(words.lock, scale: 2, tint: .white)
                Text(words.title)
                    .font(WidgetFont.sans(16, .bold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            WidgetFit(text: words.detail, short: words.shortLine, size: 14)
                .opacity(0.85)
            if let share = words.share {
                WidgetBar(share: share, color: .white, empty: .white.opacity(0.3))
                    .padding(.top, 5)
            }
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// The round one on the Lock Screen: a ring that empties with the time.
struct TimeWidgetCircle: View {
    let status: LockStatus
    let holder: String?
    let date: Date

    var body: some View {
        let words = TimeWords(status, holder: holder, at: date)
        ZStack {
            Circle().inset(by: 3).stroke(.white.opacity(0.28), lineWidth: 5)
            if let share = words.share {
                Circle().inset(by: 3)
                    .trim(from: 0, to: min(1, max(0, share)))
                    .stroke(.white, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            middle(words)
                .padding(9)
        }
        .foregroundStyle(.white)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "\(words.title), \(words.detail)"))
    }

    @ViewBuilder
    private func middle(_ words: TimeWords) -> some View {
        switch status {
        case .notLocked, .locked:
            PixelArt(words.lock, scale: 3, tint: .white)
        case .focus(let until):
            Text(TimeWords.clock(until))
                .font(WidgetFont.sans(15, .bold))
                .lineLimit(1)
                .minimumScaleFactor(0.5)
        case .allowance(let left, _), .given(let left, _):
            minutes(left)
        case .clock(let until):
            minutes(LockStatus.minutesLeft(until: until, at: date))
        }
    }

    private func minutes(_ left: Int) -> some View {
        VStack(spacing: -2) {
            Text(verbatim: "\(left)")
                .font(WidgetFont.sans(19, .bold))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(verbatim: "min")
                .font(WidgetFont.sans(10, .semibold))
        }
    }
}

extension PixelSprite {
    /// The drawing as a picture, for the line above the Lock Screen's clock,
    /// which takes only text and images.
    func image(scale: CGFloat) -> UIImage {
        let size = CGSize(width: CGFloat(width) * scale, height: CGFloat(height) * scale)
        return UIGraphicsImageRenderer(size: size).image { context in
            UIColor.white.setFill()
            for rect in layers.flatMap(\.rects) {
                context.fill(CGRect(x: rect.minX * scale, y: rect.minY * scale,
                                    width: rect.width * scale, height: rect.height * scale))
            }
        }
        .withRenderingMode(.alwaysTemplate)
    }
}
