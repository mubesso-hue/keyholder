import SwiftUI
import UIKit
import CoreText

/// The night pixel look: flat colours, no shadows, no gradients, no borders.
/// (The one gradient is the sky itself, which follows the sun: see `Sky.swift`.
/// Type and buttons straight on the sky take its ink; everything in a panel
/// or a sheet keeps these night colours.)
enum Theme {
    // Surfaces
    static let night = Color(hex: 0x22263F)
    static let panel = Color(hex: 0x2E3459)
    static let divider = Color(hex: 0x3A4068)

    // Type
    static let text = Color(hex: 0xE6ECFB)
    static let muted = Color(hex: 0xA6B2D9)
    static let disabled = Color(hex: 0x7F89B3)

    // Meaning
    /// Primary buttons (with `night` type on them) and text actions.
    static let accent = Color(hex: 0xCBC3F0)
    /// Filled allowance blocks, "Waiting", the request dot.
    static let allowance = Color(hex: 0xF3C977)
    static let emergency = Color(hex: 0x9DB8F2)
    static let success = Color(hex: 0xA8DDB5)
    /// The bar of time the keyholder gave: mint, apart from the allowance's
    /// gold and the buttons' lavender.
    static var given: Color { success }
    static let danger = Color(hex: 0xF2A3A8)

    // MARK: Fonts

    /// DM Sans: body, labels, buttons.
    static func sans(_ size: CGFloat, _ weight: Font.Weight = .regular, limit: CGFloat = 1.3) -> Font {
        variable(family: "DM Sans", size: size, weight: weight, limit: limit)
    }

    /// Instrument Serif Italic: screen titles.
    static func title(_ size: CGFloat = 48, limit: CGFloat = 1.12) -> Font {
        Font(uiTitle(size, limit: limit) as CTFont)
    }

    /// Pixelify Sans: the wordmark and the device id.
    static func pixel(_ size: CGFloat, _ weight: Font.Weight = .medium) -> Font {
        variable(family: "Pixelify Sans", size: size, weight: weight)
    }

    // Computed, so they follow the text size chosen in Settings.
    static var body: Font { sans(15) }
    static var label: Font { sans(14) }
    static var small: Font { sans(13) }
    static var button: Font { sans(16, .semibold) }

    /// A size scaled by the iPhone's text-size setting. Capped: the layouts
    /// are built around the designs' sizes, and the larger accessibility
    /// sizes would push buttons off the screen. Titles grow less than text.
    static func scaled(_ size: CGFloat, limit: CGFloat = 1.3) -> CGFloat {
        let scaled = UIFontMetrics.default.scaledValue(for: size)
        return min(max(scaled, size * 0.9), size * limit).rounded()
    }

    static func uiSans(_ size: CGFloat, _ weight: Font.Weight = .regular) -> UIFont {
        uiVariable(family: "DM Sans", size: size, weight: weight)
    }

    static func uiTitle(_ size: CGFloat, limit: CGFloat = 1.12) -> UIFont {
        let size = scaled(size, limit: limit)
        return UIFont(name: "InstrumentSerif-Italic", size: size)
            ?? UIFont(descriptor: UIFontDescriptor(fontAttributes: [.family: "Instrument Serif"]), size: size)
    }

    private static func variable(family: String, size: CGFloat, weight: Font.Weight, limit: CGFloat = 1.3) -> Font {
        Font(uiVariable(family: family, size: size, weight: weight, limit: limit) as CTFont)
    }

    /// The bundled sans and pixel fonts are variable fonts: the weight is an axis value.
    private static func uiVariable(family: String, size: CGFloat, weight: Font.Weight,
                                   limit: CGFloat = 1.3) -> UIFont {
        let wght: CGFloat
        switch weight {
        case .medium: wght = 500
        case .semibold: wght = 600
        case .bold, .heavy, .black: wght = 700
        default: wght = 400
        }
        let weightAxis = 0x7767_6874 // 'wght'
        let descriptor = UIFontDescriptor(fontAttributes: [
            .family: family,
            UIFontDescriptor.AttributeName(rawValue: kCTFontVariationAttribute as String): [weightAxis: wght],
        ])
        // The pixel wordmark keeps its size; everything in DM Sans scales.
        return UIFont(descriptor: descriptor, size: family == "DM Sans" ? scaled(size, limit: limit) : size)
    }

    /// Navigation bars, alerts and pickers that UIKit draws for us.
    static func applyAppearance() {
        let bar = UINavigationBarAppearance()
        bar.configureWithOpaqueBackground()
        bar.backgroundColor = UIColor(night)
        bar.shadowColor = .clear
        bar.titleTextAttributes = [.foregroundColor: UIColor(text), .font: uiSans(16, .semibold)]
        let buttons = UIBarButtonItemAppearance()
        buttons.normal.titleTextAttributes = [.foregroundColor: UIColor(accent), .font: uiSans(16, .medium)]
        bar.buttonAppearance = buttons
        bar.doneButtonAppearance = buttons
        UINavigationBar.appearance().standardAppearance = bar
        UINavigationBar.appearance().scrollEdgeAppearance = bar
        UINavigationBar.appearance().compactAppearance = bar
        UINavigationBar.appearance().tintColor = UIColor(accent)
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }
}
