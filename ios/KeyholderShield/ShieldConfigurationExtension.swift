import ManagedSettings
import ManagedSettingsUI
import UIKit

/// The page shown over a locked app. iOS draws it: one icon, a title, a
/// subtitle and two buttons are all it takes. The wording lives in `ShieldPage`.
final class ShieldConfigurationExtension: ShieldConfigurationDataSource {

    private func configuration() -> ShieldConfiguration {
        let holder = SharedStore.holderName ?? String(localized: "your keyholder")
        var emergency: String?
        if let until = SharedStore.breakGlassEndsAt {
            let formatter = DateFormatter()
            formatter.dateStyle = .short
            formatter.timeStyle = .short
            emergency = formatter.string(from: until)
        }
        let page = ShieldPage.current
        let words = page.text(holder: holder, notice: SharedStore.shieldNotice, emergencyEnds: emergency)

        // The app's sky right now, flat: the colour a third of the way down,
        // where iOS puts the words, with the ink that reads on it. At night
        // this is the night pixel palette, as in the app's Theme.
        let look = SkySettings.look()
        let ink = look.ink(top: 0.3, bottom: 0.6)
        let sky = Self.color(look.skyColor(at: 0.42))
        let night = UIColor(red: 0x22 / 255, green: 0x26 / 255, blue: 0x3F / 255, alpha: 1)
        let gold = Self.color(ink.allowanceFull)

        // Gold when there is time to use, as time is everywhere in the app.
        let ready = page.offersTime
        // For the button: this drawing can outlive the time it offers.
        SharedStore.shieldPageOfferedTime = ready

        return ShieldConfiguration(
            backgroundBlurStyle: ink.isLight ? .systemUltraThinMaterialDark : .systemUltraThinMaterialLight,
            backgroundColor: sky.withAlphaComponent(0.96),
            icon: Self.pixelKey,
            title: ShieldConfiguration.Label(text: words.title, color: Self.color(ink.text)),
            subtitle: ShieldConfiguration.Label(text: words.subtitle, color: Self.color(ink.muted)),
            primaryButtonLabel: ShieldConfiguration.Label(text: words.primary,
                                                          color: ready ? night : Self.color(ink.buttonText)),
            primaryButtonBackgroundColor: ready ? gold : Self.color(ink.buttonFill),
            secondaryButtonLabel: ShieldConfiguration.Label(text: words.secondary, color: Self.color(ink.muted))
        )
    }

    private static func color(_ color: SkyColor) -> UIColor {
        UIColor(red: color.red, green: color.green, blue: color.blue, alpha: color.alpha)
    }

    /// The app icon's key, drawn pixel by pixel: (x, y, width, height, colour).
    private static let pixelKey: UIImage = {
        let outline = UIColor(red: 0x15 / 255, green: 0x18 / 255, blue: 0x2C / 255, alpha: 1)
        let body = UIColor(red: 0xFF / 255, green: 0xD8 / 255, blue: 0x4D / 255, alpha: 1)
        let light = UIColor(red: 0xFF / 255, green: 0xF6 / 255, blue: 0xC2 / 255, alpha: 1)
        let shade = UIColor(red: 0xE8 / 255, green: 0xA9 / 255, blue: 0x2A / 255, alpha: 1)
        // A 16 x 10 key lying flat: ring on the left, two teeth on the right.
        let pixels: [(Int, Int, Int, Int, UIColor)] = [
            (1, 0, 6, 10, outline), (0, 1, 8, 8, outline), (7, 3, 9, 4, outline), (11, 6, 2, 3, outline), (14, 6, 2, 3, outline),
            (2, 1, 4, 8, body), (1, 2, 6, 6, body), (7, 4, 8, 2, body), (12, 6, 1, 2, body), (14, 6, 1, 2, body),
            (2, 1, 4, 1, light), (1, 2, 1, 2, light), (7, 4, 8, 1, light),
            (2, 8, 4, 1, shade), (6, 6, 1, 2, shade), (12, 7, 1, 1, shade), (14, 7, 1, 1, shade),
            (3, 4, 2, 2, outline),
        ]
        let unit: CGFloat = 6
        let size = CGSize(width: 16 * unit, height: 16 * unit)
        return UIGraphicsImageRenderer(size: size).image { context in
            for (x, y, w, h, color) in pixels {
                color.setFill()
                context.fill(CGRect(x: CGFloat(x) * unit, y: CGFloat(y + 3) * unit, width: CGFloat(w) * unit, height: CGFloat(h) * unit))
            }
        }
    }()

    override func configuration(shielding application: Application) -> ShieldConfiguration {
        configuration()
    }

    override func configuration(shielding application: Application, in category: ActivityCategory) -> ShieldConfiguration {
        configuration()
    }

    override func configuration(shielding webDomain: WebDomain) -> ShieldConfiguration {
        configuration()
    }

    override func configuration(shielding webDomain: WebDomain, in category: ActivityCategory) -> ShieldConfiguration {
        configuration()
    }
}
