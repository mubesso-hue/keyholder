import SwiftUI

/// Pixel drawings used only by the welcome sequence.
///
/// The bear is split into the part that never changes and the parts that do
/// (the left arm, the eyes, the key), so a pose is a few sprites drawn on top
/// of each other. They share a grid five pixels wider than `PixelSprite.bear`,
/// on the left, so a raised arm has room.
extension PixelSprite {
    /// The bear without its left arm, its eyes or the key: those are drawn on top.
    static let bearBody = PixelSprite(width: 34, height: 21, layers: [
        .init(0x4A4F78, "M12 0h3v1h-3zM19 0h3v1h-3zM11 1h1v1h-1zM15 1h1v1h-1zM18 1h1v1h-1zM22 1h1v1h-1zM10 2h1v1h-1zM16 2h2v1h-2zM23 2h1v1h-1zM10 3h1v1h-1zM23 3h1v1h-1zM9 4h1v1h-1zM24 4h1v1h-1zM8 5h1v1h-1zM25 5h1v1h-1zM7 6h1v1h-1zM26 6h1v1h-1zM7 7h1v1h-1zM26 7h1v1h-1zM7 8h1v1h-1zM26 8h1v1h-1zM7 9h1v1h-1zM26 9h1v1h-1zM8 10h1v1h-1zM25 10h1v1h-1zM9 11h1v1h-1zM24 11h1v1h-1zM26 12h1v1h-1zM5 13h1v1h-1zM28 13h1v1h-1zM28 14h1v1h-1zM28 15h1v1h-1zM8 16h1v1h-1zM25 16h3v1h-3zM8 17h1v1h-1zM25 17h1v1h-1zM9 18h1v1h-1zM24 18h1v1h-1zM9 19h1v1h-1zM16 19h2v1h-2zM24 19h1v1h-1zM10 20h6v1h-6zM18 20h6v1h-6z"),
        .init(0xF6F4EF, "M12 1h3v1h-3zM19 1h3v1h-3zM11 2h1v1h-1zM14 2h1v1h-1zM19 2h1v1h-1zM22 2h1v1h-1zM11 3h1v1h-1zM14 3h6v1h-6zM22 3h1v1h-1zM10 4h13v1h-13zM9 5h4v1h-4zM14 5h6v1h-6zM21 5h3v1h-3zM8 6h5v1h-5zM14 6h6v1h-6zM21 6h4v1h-4zM8 7h2v1h-2zM12 7h3v1h-3zM19 7h3v1h-3zM24 7h1v1h-1zM8 8h2v1h-2zM12 8h3v1h-3zM19 8h3v1h-3zM24 8h1v1h-1zM8 9h16v1h-16zM9 10h15v1h-15zM10 11h13v1h-13zM9 13h16v1h-16zM26 13h2v1h-2zM10 14h14v1h-14zM25 14h3v1h-3zM10 15h14v1h-14zM27 15h1v1h-1zM9 16h16v1h-16zM9 17h15v1h-15zM10 18h6v1h-6zM18 18h6v1h-6zM10 19h6v1h-6zM18 19h6v1h-6z"),
        .init(0xFFD3C2, "M12 2h2v1h-2zM20 2h2v1h-2zM12 3h2v1h-2zM20 3h2v1h-2z"),
        .init(0xD9D7E6, "M15 2h1v1h-1zM18 2h1v1h-1zM23 4h1v1h-1zM24 5h1v1h-1zM25 6h1v1h-1zM25 7h1v1h-1zM25 8h1v1h-1zM24 9h2v1h-2zM24 10h1v1h-1zM23 11h1v1h-1zM8 12h18v1h-18zM25 13h1v1h-1zM9 14h1v1h-1zM24 14h1v1h-1zM9 15h1v1h-1zM24 15h1v1h-1zM24 17h1v1h-1zM16 18h2v1h-2z"),
        .init(0xF3A0A6, "M10 7h2v1h-2zM22 7h2v1h-2zM10 8h2v1h-2zM22 8h2v1h-2z"),
        .init(0xEFE5D6, "M15 7h1v1h-1zM18 7h1v1h-1zM15 8h4v1h-4z"),
        .init(0x22263F, "M16 7h2v1h-2z"),
        .init(0xBDB9D0, "M25 15h2v1h-2z"),
    ])
    /// The left arm at rest.
    static let bearArmDown = PixelSprite(width: 34, height: 21, layers: [
        .init(0x4A4F78, "M7 12h1v1h-1zM5 14h1v1h-1zM5 15h1v1h-1zM6 16h2v1h-2z"),
        .init(0xF6F4EF, "M6 13h2v1h-2zM6 14h3v1h-3zM6 15h1v1h-1z"),
        .init(0xD9D7E6, "M8 13h1v1h-1z"),
        .init(0xBDB9D0, "M7 15h2v1h-2z"),
    ])
    /// The left arm raised and leaning out: the first frame of a wave.
    static let bearArmOut = PixelSprite(width: 34, height: 21, layers: [
        .init(0x4A4F78, "M1 7h2v1h-2zM0 8h1v1h-1zM3 8h1v1h-1zM0 9h1v1h-1zM3 9h1v1h-1zM1 10h1v1h-1zM4 10h1v1h-1zM2 11h1v1h-1zM6 11h2v1h-2zM3 12h1v1h-1zM4 13h1v1h-1zM6 13h3v1h-3zM8 14h1v1h-1zM8 15h1v1h-1z"),
        .init(0xF6F4EF, "M1 8h2v1h-2zM1 9h2v1h-2zM2 10h2v1h-2zM3 11h3v1h-3zM4 12h3v1h-3z"),
        .init(0xD9D7E6, "M7 12h1v1h-1z"),
    ])
    /// The left arm raised straight up: the second frame of a wave.
    static let bearArmHigh = PixelSprite(width: 34, height: 21, layers: [
        .init(0x4A4F78, "M3 6h2v1h-2zM2 7h1v1h-1zM5 7h1v1h-1zM2 8h1v1h-1zM5 8h1v1h-1zM2 9h1v1h-1zM5 9h1v1h-1zM3 10h1v1h-1zM6 10h1v1h-1zM3 11h1v1h-1zM7 11h1v1h-1zM3 12h1v1h-1zM4 13h1v1h-1zM6 13h3v1h-3zM8 14h1v1h-1zM8 15h1v1h-1z"),
        .init(0xF6F4EF, "M3 7h2v1h-2zM3 8h2v1h-2zM3 9h2v1h-2zM4 10h2v1h-2zM4 11h3v1h-3zM4 12h3v1h-3z"),
        .init(0xD9D7E6, "M7 12h1v1h-1z"),
    ])
    /// Eyes open.
    static let bearEyesOpen = PixelSprite(width: 34, height: 21, layers: [
        .init(0xF6F4EF, "M13 5h1v1h-1zM20 5h1v1h-1z"),
        .init(0x22263F, "M13 6h1v1h-1zM20 6h1v1h-1z"),
    ])
    /// Eyes shut, for a blink.
    static let bearEyesShut = PixelSprite(width: 34, height: 21, layers: [
        .init(0xF6F4EF, "M13 5h1v1h-1zM20 5h1v1h-1z"),
        .init(0xBDB9D0, "M13 6h1v1h-1zM20 6h1v1h-1z"),
    ])
    /// Eyes looking up.
    static let bearEyesUp = PixelSprite(width: 34, height: 21, layers: [
        .init(0x22263F, "M13 5h1v1h-1zM20 5h1v1h-1z"),
        .init(0xF6F4EF, "M13 6h1v1h-1zM20 6h1v1h-1z"),
    ])
    /// The key in the bear’s right hand.
    static let bearKey = PixelSprite(width: 34, height: 21, layers: [
        .init(0xFFF6C2, "M29 11h1v1h-1zM29 15h1v1h-1z"),
        .init(0xFFD84D, "M33 12h1v1h-1zM32 13h1v1h-1zM31 14h1v1h-1zM30 15h1v1h-1zM29 16h1v1h-1z"),
        .init(0xE8A92A, "M33 13h1v1h-1zM30 16h1v1h-1z"),
    ])
    /// A phone with its screen on.
    static let phoneLit = PixelSprite(width: 9, height: 13, layers: [
        .init(0x4A4F78, "M1 0h7v1h-7zM0 1h1v1h-1zM8 1h1v1h-1zM0 2h1v1h-1zM8 2h1v1h-1zM0 3h1v1h-1zM8 3h1v1h-1zM0 4h1v1h-1zM8 4h1v1h-1zM0 5h1v1h-1zM8 5h1v1h-1zM0 6h1v1h-1zM8 6h1v1h-1zM0 7h1v1h-1zM8 7h1v1h-1zM0 8h1v1h-1zM8 8h1v1h-1zM0 9h1v1h-1zM8 9h1v1h-1zM0 10h1v1h-1zM8 10h1v1h-1zM0 11h1v1h-1zM8 11h1v1h-1zM1 12h7v1h-7z"),
        .init(0x3A4068, "M1 1h7v1h-7zM1 2h1v1h-1zM7 2h1v1h-1zM1 3h1v1h-1zM7 3h1v1h-1zM1 4h1v1h-1zM7 4h1v1h-1zM1 5h1v1h-1zM7 5h1v1h-1zM1 6h1v1h-1zM7 6h1v1h-1zM1 7h1v1h-1zM7 7h1v1h-1zM1 8h1v1h-1zM7 8h1v1h-1zM1 9h1v1h-1zM7 9h1v1h-1zM1 10h7v1h-7zM1 11h2v1h-2zM6 11h2v1h-2z"),
        .init(0xC9D6F7, "M2 2h5v1h-5zM3 3h1v1h-1zM5 3h1v1h-1zM2 4h5v1h-5zM3 5h1v1h-1zM5 5h1v1h-1zM2 6h5v1h-5zM3 7h1v1h-1zM5 7h1v1h-1zM2 8h5v1h-5zM2 9h5v1h-5z"),
        .init(0xF2A3A8, "M2 3h1v1h-1zM4 5h1v1h-1zM6 7h1v1h-1z"),
        .init(0xF3C977, "M4 3h1v1h-1zM6 5h1v1h-1zM2 7h1v1h-1z"),
        .init(0xA8DDB5, "M6 3h1v1h-1zM2 5h1v1h-1zM4 7h1v1h-1z"),
        .init(0x7F89B3, "M3 11h3v1h-3z"),
    ])
    /// The same phone, switched off.
    static let phoneDark = PixelSprite(width: 9, height: 13, layers: [
        .init(0x4A4F78, "M1 0h7v1h-7zM0 1h1v1h-1zM8 1h1v1h-1zM0 2h1v1h-1zM8 2h1v1h-1zM0 3h1v1h-1zM8 3h1v1h-1zM0 4h1v1h-1zM8 4h1v1h-1zM0 5h1v1h-1zM8 5h1v1h-1zM0 6h1v1h-1zM8 6h1v1h-1zM0 7h1v1h-1zM8 7h1v1h-1zM0 8h1v1h-1zM8 8h1v1h-1zM0 9h1v1h-1zM8 9h1v1h-1zM0 10h1v1h-1zM8 10h1v1h-1zM0 11h1v1h-1zM8 11h1v1h-1zM1 12h7v1h-7z"),
        .init(0x3A4068, "M1 1h7v1h-7zM1 2h1v1h-1zM7 2h1v1h-1zM1 3h1v1h-1zM7 3h1v1h-1zM1 4h1v1h-1zM7 4h1v1h-1zM1 5h1v1h-1zM7 5h1v1h-1zM1 6h1v1h-1zM7 6h1v1h-1zM1 7h1v1h-1zM7 7h1v1h-1zM1 8h1v1h-1zM7 8h1v1h-1zM1 9h1v1h-1zM7 9h1v1h-1zM1 10h7v1h-7zM1 11h2v1h-2zM6 11h2v1h-2z"),
        .init(0x2E3459, "M2 2h5v1h-5zM3 3h1v1h-1zM5 3h1v1h-1zM2 4h5v1h-5zM3 5h1v1h-1zM5 5h1v1h-1zM2 6h5v1h-5zM3 7h1v1h-1zM5 7h1v1h-1zM2 8h5v1h-5zM2 9h5v1h-5z"),
        .init(0x2E3459, "M2 3h1v1h-1zM4 5h1v1h-1zM6 7h1v1h-1z"),
        .init(0x2E3459, "M4 3h1v1h-1zM6 5h1v1h-1zM2 7h1v1h-1z"),
        .init(0x2E3459, "M6 3h1v1h-1zM2 5h1v1h-1zM4 7h1v1h-1z"),
        .init(0x4A4F78, "M3 11h3v1h-3z"),
    ])
    /// An hourglass, for a time limit.
    static let hourglass = PixelSprite(width: 7, height: 7, layers: [
        .init(nil, "M0 0h7v1h-7zM1 1h1v1h-1zM5 1h1v1h-1zM2 2h1v1h-1zM4 2h1v1h-1zM3 3h1v1h-1zM2 4h1v1h-1zM4 4h1v1h-1zM1 5h1v1h-1zM5 5h1v1h-1zM0 6h7v1h-7z"),
    ])
    /// Stand-ins for app icons: no real app is shown.
    static let glyphHeart = PixelSprite(width: 7, height: 6, layers: [
        .init(0x22263F, "M1 0h2v1h-2zM4 0h2v1h-2zM0 1h7v1h-7zM0 2h7v1h-7zM1 3h5v1h-5zM2 4h3v1h-3zM3 5h1v1h-1z"),
    ])
    static let glyphChat = PixelSprite(width: 7, height: 6, layers: [
        .init(0x22263F, "M0 0h7v1h-7zM0 1h7v1h-7zM0 2h7v1h-7zM0 3h7v1h-7zM1 4h2v1h-2zM1 5h1v1h-1z"),
    ])
    static let glyphPlay = PixelSprite(width: 6, height: 5, layers: [
        .init(0x22263F, "M0 0h2v1h-2zM0 1h4v1h-4zM0 2h6v1h-6zM0 3h4v1h-4zM0 4h2v1h-2z"),
    ])
    static let glyphCamera = PixelSprite(width: 7, height: 5, layers: [
        .init(0x22263F, "M2 0h3v1h-3zM0 1h7v1h-7zM0 2h2v1h-2zM5 2h2v1h-2zM0 3h2v1h-2zM5 3h2v1h-2zM0 4h7v1h-7z"),
    ])
    static let glyphNote = PixelSprite(width: 7, height: 5, layers: [
        .init(0x22263F, "M2 0h5v1h-5zM2 1h1v1h-1zM6 1h1v1h-1zM2 2h1v1h-1zM6 2h1v1h-1zM0 3h3v1h-3zM4 3h3v1h-3zM0 4h3v1h-3zM4 4h3v1h-3z"),
    ])
    static let glyphBag = PixelSprite(width: 7, height: 6, layers: [
        .init(0x22263F, "M2 0h3v1h-3zM1 1h1v1h-1zM5 1h1v1h-1zM0 2h7v1h-7zM0 3h7v1h-7zM0 4h7v1h-7zM0 5h7v1h-7z"),
    ])
    /// A small arrow beside "Next".
    static let chevronRight = PixelSprite(width: 4, height: 7, layers: [
        .init(nil, "M0 0h1v1h-1zM1 1h1v1h-1zM2 2h1v1h-1zM3 3h1v1h-1zM2 4h1v1h-1zM1 5h1v1h-1zM0 6h1v1h-1z"),
    ])
    /// The point under the speech bubble, in the panel colour.
    static let bubbleTail = PixelSprite(width: 10, height: 5, layers: [
        .init(0x2E3459, "M0 0h10v1h-10zM1 1h8v1h-8zM2 2h6v1h-6zM3 3h4v1h-4zM4 4h2v1h-2z"),
    ])
}
