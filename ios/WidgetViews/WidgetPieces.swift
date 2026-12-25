import SwiftUI

/// The parts both widgets are made of. The app compiles them too, so the page
/// check can photograph them (`WidgetBoard`).

/// Label, big line and the line or bar under it, at the top left of the sky.
struct WidgetWords<Under: View>: View {
    let label: String
    /// The small lock, on the time widget only.
    var lock: PixelSprite?
    let headline: String
    let ink: SkyInk
    @ViewBuilder var under: Under

    /// Long words ("Not locked") start smaller; anything longer still shrinks to fit.
    private var size: CGFloat { headline.count > 7 ? 31 : 37 }
    /// The serif's line is taller than its letters: this much of it is air.
    private var air: CGFloat { max(0, Theme.uiTitle(size).lineHeight - size) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                if let lock { PixelArt(lock, scale: 1.7, tint: ink.muted.color) }
                Text(label)
                    .font(Theme.sans(13, .medium))
                    .foregroundStyle(ink.muted.color)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            Text(headline)
                .font(Theme.title(size))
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
    let ink: SkyInk

    var body: some View {
        Text(text)
            .font(Theme.sans(13, .medium))
            .foregroundStyle(ink.text.color)
            .lineLimit(1)
            .minimumScaleFactor(0.75)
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
