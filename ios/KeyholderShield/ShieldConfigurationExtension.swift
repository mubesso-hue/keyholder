import ManagedSettings
import ManagedSettingsUI
import UIKit

/// The screen shown when a blocked app is opened: "Blocked. Ask Sarah."
final class ShieldConfigurationExtension: ShieldConfigurationDataSource {

    private func configuration() -> ShieldConfiguration {
        let holder = SharedStore.holderName ?? "your keyholder"

        // "Asked" for an hour after the shield button was used, so a tap-happy
        // user does not think nothing happened.
        let recentlyAsked = SharedStore.pendingShieldRequestAt.map { Date().timeIntervalSince($0) < 3600 } ?? false

        let subtitle: String
        let primary: String
        if let until = SharedStore.breakGlassEndsAt {
            let formatter = DateFormatter()
            formatter.dateStyle = .short
            formatter.timeStyle = .short
            subtitle = "Your emergency unlock ends \(formatter.string(from: until)). Until then, ask \(holder)."
            primary = recentlyAsked ? "Asked" : "Ask \(holder)"
        } else if SharedStore.creditSeconds >= 60 {
            subtitle = "You have \(SharedStore.creditSeconds / 60) min from \(holder). Open Keyholder and tap Use my time."
            primary = recentlyAsked ? "Asked" : "Ask \(holder) for more"
        } else if recentlyAsked {
            subtitle = "You asked \(holder). Waiting for an answer."
            primary = "Asked"
        } else {
            subtitle = "Ask \(holder) for time."
            primary = "Ask \(holder)"
        }

        // The night pixel palette, as in the app's Theme.
        let night = UIColor(red: 0x22 / 255, green: 0x26 / 255, blue: 0x3F / 255, alpha: 1)
        let text = UIColor(red: 0xE6 / 255, green: 0xEC / 255, blue: 0xFB / 255, alpha: 1)
        let muted = UIColor(red: 0xA6 / 255, green: 0xB2 / 255, blue: 0xD9 / 255, alpha: 1)
        let accent = UIColor(red: 0xCB / 255, green: 0xC3 / 255, blue: 0xF0 / 255, alpha: 1)

        return ShieldConfiguration(
            backgroundBlurStyle: .systemUltraThinMaterialDark,
            backgroundColor: night.withAlphaComponent(0.94),
            icon: UIImage(systemName: "lock.fill")?.withTintColor(accent, renderingMode: .alwaysOriginal),
            title: ShieldConfiguration.Label(text: "Phone down. Look up.", color: text),
            subtitle: ShieldConfiguration.Label(text: subtitle, color: muted),
            primaryButtonLabel: ShieldConfiguration.Label(text: primary, color: night),
            primaryButtonBackgroundColor: accent,
            secondaryButtonLabel: ShieldConfiguration.Label(text: "Not now", color: muted)
        )
    }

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
