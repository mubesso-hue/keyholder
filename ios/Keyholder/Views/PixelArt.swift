import SwiftUI

/// A pixel drawing: coloured layers of 1×1-unit rectangles on a small grid.
/// The path strings are the designs' SVG data, unchanged ("M1 2h2v1h-2z…").
struct PixelSprite {
    struct Layer {
        /// nil takes the tint passed to `PixelArt`.
        let color: UInt32?
        let rects: [CGRect]

        init(_ color: UInt32?, _ path: String) {
            self.color = color
            self.rects = PixelSprite.rects(from: path)
        }
    }

    let width: Int
    let height: Int
    let layers: [Layer]

    /// Every shape is "M x y h w v h h -w z": a rectangle.
    static func rects(from path: String) -> [CGRect] {
        path.split(separator: "M").compactMap { part in
            let numbers = part
                .split(whereSeparator: { !($0.isNumber || $0 == "-") })
                .compactMap { Double($0) }
            guard numbers.count >= 4 else { return nil }
            return CGRect(x: numbers[0], y: numbers[1], width: numbers[2], height: numbers[3])
        }
    }

    static let bear = PixelSprite(width: 29, height: 21, layers: [
        .init(0x4A4F78, "M7 0h3v1h-3zM14 0h3v1h-3zM6 1h1v1h-1zM10 1h1v1h-1zM13 1h1v1h-1zM17 1h1v1h-1zM5 2h1v1h-1zM11 2h2v1h-2zM18 2h1v1h-1zM5 3h1v1h-1zM18 3h1v1h-1zM4 4h1v1h-1zM19 4h1v1h-1zM3 5h1v1h-1zM20 5h1v1h-1zM2 6h1v1h-1zM21 6h1v1h-1zM2 7h1v1h-1zM21 7h1v1h-1zM2 8h1v1h-1zM21 8h1v1h-1zM2 9h1v1h-1zM21 9h1v1h-1zM3 10h1v1h-1zM20 10h1v1h-1zM4 11h1v1h-1zM19 11h1v1h-1zM2 12h1v1h-1zM21 12h1v1h-1zM0 13h1v1h-1zM23 13h1v1h-1zM0 14h1v1h-1zM23 14h1v1h-1zM0 15h1v1h-1zM23 15h1v1h-1zM1 16h3v1h-3zM20 16h3v1h-3zM3 17h1v1h-1zM20 17h1v1h-1zM4 18h1v1h-1zM19 18h1v1h-1zM4 19h1v1h-1zM11 19h2v1h-2zM19 19h1v1h-1zM5 20h6v1h-6zM13 20h6v1h-6z"),
        .init(0xF6F4EF, "M7 1h3v1h-3zM14 1h3v1h-3zM6 2h1v1h-1zM9 2h1v1h-1zM14 2h1v1h-1zM17 2h1v1h-1zM6 3h1v1h-1zM9 3h6v1h-6zM17 3h1v1h-1zM5 4h13v1h-13zM4 5h15v1h-15zM3 6h5v1h-5zM9 6h6v1h-6zM16 6h4v1h-4zM3 7h2v1h-2zM7 7h3v1h-3zM14 7h3v1h-3zM19 7h1v1h-1zM3 8h2v1h-2zM7 8h3v1h-3zM14 8h3v1h-3zM19 8h1v1h-1zM3 9h16v1h-16zM4 10h15v1h-15zM5 11h13v1h-13zM1 13h2v1h-2zM4 13h16v1h-16zM21 13h2v1h-2zM1 14h3v1h-3zM5 14h14v1h-14zM20 14h3v1h-3zM1 15h1v1h-1zM5 15h14v1h-14zM22 15h1v1h-1zM4 16h16v1h-16zM4 17h15v1h-15zM5 18h6v1h-6zM13 18h6v1h-6zM5 19h6v1h-6zM13 19h6v1h-6z"),
        .init(0xFFD3C2, "M7 2h2v1h-2zM15 2h2v1h-2zM7 3h2v1h-2zM15 3h2v1h-2z"),
        .init(0xD9D7E6, "M10 2h1v1h-1zM13 2h1v1h-1zM18 4h1v1h-1zM19 5h1v1h-1zM20 6h1v1h-1zM20 7h1v1h-1zM20 8h1v1h-1zM19 9h2v1h-2zM19 10h1v1h-1zM18 11h1v1h-1zM3 12h18v1h-18zM3 13h1v1h-1zM20 13h1v1h-1zM4 14h1v1h-1zM19 14h1v1h-1zM4 15h1v1h-1zM19 15h1v1h-1zM19 17h1v1h-1zM11 18h2v1h-2z"),
        .init(0x22263F, "M8 6h1v1h-1zM15 6h1v1h-1zM11 7h2v1h-2z"),
        .init(0xF3A0A6, "M5 7h2v1h-2zM17 7h2v1h-2zM5 8h2v1h-2zM17 8h2v1h-2z"),
        .init(0xEFE5D6, "M10 7h1v1h-1zM13 7h1v1h-1zM10 8h4v1h-4z"),
        .init(0xFFF6C2, "M24 11h1v1h-1zM24 15h1v1h-1z"),
        .init(0xFFD84D, "M28 12h1v1h-1zM27 13h1v1h-1zM26 14h1v1h-1zM25 15h1v1h-1zM24 16h1v1h-1z"),
        .init(0xE8A92A, "M28 13h1v1h-1zM25 16h1v1h-1z"),
        .init(0xBDB9D0, "M2 15h2v1h-2zM20 15h2v1h-2z"),
    ])
    static let bearHead = PixelSprite(width: 20, height: 12, layers: [
        .init(0x4A4F78, "M5 0h3v1h-3zM12 0h3v1h-3zM4 1h1v1h-1zM8 1h1v1h-1zM11 1h1v1h-1zM15 1h1v1h-1zM3 2h1v1h-1zM9 2h2v1h-2zM16 2h1v1h-1zM3 3h1v1h-1zM16 3h1v1h-1zM2 4h1v1h-1zM17 4h1v1h-1zM1 5h1v1h-1zM18 5h1v1h-1zM0 6h1v1h-1zM19 6h1v1h-1zM0 7h1v1h-1zM19 7h1v1h-1zM0 8h1v1h-1zM19 8h1v1h-1zM0 9h1v1h-1zM19 9h1v1h-1zM1 10h1v1h-1zM18 10h1v1h-1zM2 11h1v1h-1zM17 11h1v1h-1z"),
        .init(0xF6F4EF, "M5 1h3v1h-3zM12 1h3v1h-3zM4 2h1v1h-1zM7 2h1v1h-1zM12 2h1v1h-1zM15 2h1v1h-1zM4 3h1v1h-1zM7 3h6v1h-6zM15 3h1v1h-1zM3 4h13v1h-13zM2 5h15v1h-15zM1 6h5v1h-5zM7 6h6v1h-6zM14 6h4v1h-4zM1 7h2v1h-2zM5 7h3v1h-3zM12 7h3v1h-3zM17 7h1v1h-1zM1 8h2v1h-2zM5 8h3v1h-3zM12 8h3v1h-3zM17 8h1v1h-1zM1 9h16v1h-16zM2 10h15v1h-15zM3 11h13v1h-13z"),
        .init(0xFFD3C2, "M5 2h2v1h-2zM13 2h2v1h-2zM5 3h2v1h-2zM13 3h2v1h-2z"),
        .init(0xD9D7E6, "M8 2h1v1h-1zM11 2h1v1h-1zM16 4h1v1h-1zM17 5h1v1h-1zM18 6h1v1h-1zM18 7h1v1h-1zM18 8h1v1h-1zM17 9h2v1h-2zM17 10h1v1h-1zM16 11h1v1h-1z"),
        .init(0x22263F, "M6 6h1v1h-1zM13 6h1v1h-1zM9 7h2v1h-2z"),
        .init(0xF3A0A6, "M3 7h2v1h-2zM15 7h2v1h-2zM3 8h2v1h-2zM15 8h2v1h-2z"),
        .init(0xEFE5D6, "M8 7h1v1h-1zM11 7h1v1h-1zM8 8h4v1h-4z"),
    ])
    static let key = PixelSprite(width: 8, height: 8, layers: [
        .init(nil, "M1 2h2v1h-2zM0 3h1v2h-1zM3 3h1v2h-1zM1 5h2v1h-2zM4 3h4v1h-4zM6 4h1v2h-1z"),
    ])
    static let gear = PixelSprite(width: 9, height: 9, layers: [
        .init(nil, "M4 0h1v1h-1zM1 1h1v1h-1zM3 1h3v1h-3zM7 1h1v1h-1zM2 2h5v1h-5zM1 3h3v1h-3zM5 3h3v1h-3zM0 4h3v1h-3zM6 4h3v1h-3zM1 5h3v1h-3zM5 5h3v1h-3zM2 6h5v1h-5zM1 7h1v1h-1zM3 7h3v1h-3zM7 7h1v1h-1zM4 8h1v1h-1z"),
    ])
    static let lock = PixelSprite(width: 7, height: 7, layers: [
        .init(nil, "M2 0h3v1h-3zM1 1h1v2h-1zM5 1h1v2h-1zM0 3h7v4h-7z"),
        .init(0x22263F, "M3 4h1v2h-1z"),
    ])
    static let emergency = PixelSprite(width: 9, height: 8, layers: [
        .init(0x9DB8F2, "M4 0h1v1h-1zM3 1h3v1h-3zM3 2h3v1h-3zM2 3h5v1h-5zM2 4h5v1h-5zM1 5h7v1h-7zM1 6h7v1h-7zM0 7h9v1h-9z"),
        .init(0x22263F, "M4 2h1v3h-1zM4 6h1v1h-1z"),
    ])
    static let edit = PixelSprite(width: 8, height: 8, layers: [
        .init(nil, "M6 0h1v1h-1zM5 1h1v1h-1zM7 1h1v1h-1zM4 2h1v1h-1zM6 2h1v1h-1zM3 3h1v1h-1zM5 3h1v1h-1zM2 4h1v1h-1zM4 4h1v1h-1zM1 5h1v1h-1zM3 5h1v1h-1zM0 6h1v2h-1zM1 7h2v1h-2zM2 6h1v1h-1z"),
    ])
    static let more = PixelSprite(width: 10, height: 2, layers: [
        .init(nil, "M0 0h2v2h-2zM4 0h2v2h-2zM8 0h2v2h-2z"),
    ])
    static let chevronDown = PixelSprite(width: 7, height: 4, layers: [
        .init(nil, "M0 0h1v1h-1zM6 0h1v1h-1zM1 1h1v1h-1zM5 1h1v1h-1zM2 2h1v1h-1zM4 2h1v1h-1zM3 3h1v1h-1z"),
    ])
    static let moon = PixelSprite(width: 6, height: 8, layers: [
        .init(0xF6E3A8, "M2 0h4v1h-4zM1 1h3v1h-3zM0 2h3v1h-3zM0 3h2v1h-2zM0 4h2v1h-2zM0 5h3v1h-3zM1 6h3v1h-3zM2 7h4v1h-4z"),
    ])
    static let cloud = PixelSprite(width: 10, height: 3, layers: [
        .init(0x343A60, "M2 0h4v1h-4zM1 1h7v1h-7zM0 2h10v1h-10z"),
    ])
    static let star = PixelSprite(width: 3, height: 3, layers: [
        .init(0xE9E4F7, "M1 0h1v1h-1zM0 1h3v1h-3zM1 2h1v1h-1z"),
    ])
}

/// Draws a sprite with hard pixel edges. `scale` is points per pixel; whole
/// and half numbers keep the pixels crisp on 2× and 3× screens.
struct PixelArt: View {
    let sprite: PixelSprite
    var scale: CGFloat = 2
    var tint: Color = Theme.muted
    /// Fixed layer colours drawn in another colour, by their hex value.
    var recolor: [UInt32: Color] = [:]

    init(_ sprite: PixelSprite, scale: CGFloat = 2, tint: Color = Theme.muted, recolor: [UInt32: Color] = [:]) {
        self.sprite = sprite
        self.scale = scale
        self.tint = tint
        self.recolor = recolor
    }

    @Environment(\.displayScale) private var displayScale

    var body: some View {
        // Snap a drawing pixel to whole screen pixels, so every one is the same size.
        let unit = max(1, (scale * displayScale).rounded()) / displayScale
        Canvas { context, _ in
            PixelArt.draw(sprite, in: &context, at: .zero, scale: unit, tint: tint, recolor: recolor)
        }
        .frame(width: CGFloat(sprite.width) * unit, height: CGFloat(sprite.height) * unit)
        .accessibilityHidden(true)
    }

    static func draw(_ sprite: PixelSprite, in context: inout GraphicsContext, at origin: CGPoint,
                     scale: CGFloat, tint: Color, opacity: Double = 1, recolor: [UInt32: Color] = [:]) {
        for layer in sprite.layers {
            var path = Path()
            for r in layer.rects {
                path.addRect(CGRect(x: origin.x + r.minX * scale, y: origin.y + r.minY * scale,
                                    width: r.width * scale, height: r.height * scale))
            }
            let color = layer.color.map { recolor[$0] ?? Color(hex: $0) } ?? tint
            context.fill(path, with: .color(color.opacity(opacity)), style: FillStyle(antialiased: false))
        }
    }
}

/// The bear head on a night tile: the picture for anyone tied to you.
struct BearAvatar: View {
    var size: CGFloat = 44
    /// The tile is `night` inside a panel and `panel` on the sky.
    var onSky = false

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
            .fill(onSky ? Theme.panel : Theme.night)
            .frame(width: size, height: size)
            .overlay(PixelArt(.bearHead, scale: max(1, (size * 0.68 / 20 * 2).rounded() / 2)))
            .accessibilityHidden(true)
    }
}
