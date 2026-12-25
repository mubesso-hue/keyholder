import SwiftUI

/// The parts both widgets are made of. The app compiles them too, so the page
/// check can photograph them (`WidgetBoard`).

/// The app's fonts, growing less with the iPhone's text size: a widget can't
/// scroll, and the bear stands right under the words.
enum WidgetFont {
    static func sans(_ size: CGFloat, _ weight: Font.Weight) -> Font { Theme.sans(size, weight, limit: 1.12) }
    static func title(_ size: CGFloat) -> Font { Theme.title(size, limit: 1.03) }
    static func uiTitle(_ size: CGFloat) -> UIFont { Theme.uiTitle(size, limit: 1.03) }
}

/// One line, never cut: a touch smaller when it's long, then other words that
/// say the same in fewer.
struct WidgetFit: View {
    let text: String
    var short: String?
    let size: CGFloat
    var weight: Font.Weight = .medium

    var body: some View {
        if let short {
            ViewThatFits(in: .horizontal) {
                Text(text).font(WidgetFont.sans(size, weight)).lineLimit(1)
                Text(text).font(WidgetFont.sans(size * 0.88, weight)).lineLimit(1)
                Text(short).font(WidgetFont.sans(size, weight)).lineLimit(1).minimumScaleFactor(0.6)
            }
        } else {
            Text(text).font(WidgetFont.sans(size, weight)).lineLimit(1).minimumScaleFactor(0.75)
        }
    }
}

/// Label, big line and the line or bar under it, at the top left of the sky.
struct WidgetWords<Under: View>: View {
    let label: String
    var shortLabel: String?
    /// Room kept on the label's right for the moon and the sun.
    var labelInset: CGFloat = 0
    /// The small lock, on the time widget only.
    var lock: PixelSprite?
    let headline: String
    let ink: SkyInk
    @ViewBuilder var under: Under

    /// Long words ("Not locked") start smaller; anything longer still shrinks to fit.
    private var size: CGFloat { headline.count > 7 ? 31 : 37 }
    /// The serif's line is taller than its letters: this much of it is air.
    private var air: CGFloat { max(0, WidgetFont.uiTitle(size).lineHeight - size) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                if let lock { PixelArt(lock, scale: 1.7, tint: ink.muted.color) }
                WidgetFit(text: label, short: shortLabel, size: 13)
                    .foregroundStyle(ink.muted.color)
            }
            .padding(.trailing, labelInset)
            Text(headline)
                .font(WidgetFont.title(size))
                .foregroundStyle(ink.text.color)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .padding(.vertical, -air / 2)
                .padding(.top, 5)
            under
        }
    }
}

/// The line under the big one: "until 17:00".
struct WidgetLine: View {
    let text: String
    var short: String?
    let ink: SkyInk

    var body: some View {
        WidgetFit(text: text, short: short, size: 13)
            .foregroundStyle(ink.text.color)
            .padding(.top, 5)
    }
}

/// Time left in six parts, like the bar on the home page.
struct WidgetBar: View {
    /// 0 to 1.
    let share: Double
    let color: Color
    let empty: Color
    var height: CGFloat = 7

    var body: some View {
        Canvas { context, size in
            let gap: CGFloat = 3
            let width = (size.width - gap * 5) / 6
            for part in 0..<6 {
                let x = CGFloat(part) * (width + gap)
                context.fill(Path(CGRect(x: x, y: 0, width: width, height: size.height)), with: .color(empty))
                let full = min(1, max(0, share * 6 - Double(part)))
                guard full > 0 else { continue }
                context.fill(Path(CGRect(x: x, y: 0, width: width * CGFloat(full), height: size.height)),
                             with: .color(color))
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

extension SkyLook {
    /// The colours for a widget's words, which take the upper two thirds of its sky.
    var widgetInk: SkyInk { ink(top: 0.1, bottom: 0.65) }
    /// The colours for the button at its bottom right.
    var widgetButtonInk: SkyInk { ink(top: 0.78, bottom: 1) }
    /// The empty parts of a widget's bar: at night a shade lighter than the
    /// app's, as there is no panel behind them.
    var widgetBarEmpty: Color {
        let empty = widgetInk.allowanceEmpty
        return empty == SkyPalette.nightInk.allowanceEmpty ? Color(hex: 0x4B5380) : empty.color
    }
}
