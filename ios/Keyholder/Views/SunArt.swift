import SwiftUI

extension SkyColor {
    var color: Color { Color(.sRGB, red: red, green: green, blue: blue, opacity: alpha) }
}

/// The sun's pixels for one size: a round core with a one-pixel rim, eight
/// short rays when it is high, flat gaps across its lower half when it sets.
struct SunArt {
    let core: Path
    let rim: Path
    let rays: Path

    private static var made: [Int: SunArt] = [:]

    static func shared(radius: Int, rays: Bool, stripes: Bool) -> SunArt {
        let key = radius * 4 + (rays ? 2 : 0) + (stripes ? 1 : 0)
        if let art = made[key] { return art }
        let art = SunArt(radius: radius, rays: rays, stripes: stripes)
        made[key] = art
        return art
    }

    init(radius r: Int, rays: Bool, stripes: Bool) {
        var core = Path()
        var rim = Path()
        let size = r * 2
        let radius = Double(r)
        for j in 0..<size {
            for i in 0..<size {
                let dx = Double(i) + 0.5 - radius
                let dy = Double(j) + 0.5 - radius
                let d = (dx * dx + dy * dy).squareRoot()
                guard d <= radius - 0.15 else { continue }
                if stripes && j > r && (j - r) % 3 == 1 && j < size - 1 { continue }
                let pixel = CGRect(x: i, y: j, width: 1, height: 1)
                if d > radius - 1.2 { rim.addRect(pixel) } else { core.addRect(pixel) }
            }
        }
        var beams = Path()
        if rays {
            let o = r - 1
            for k in 1...2 {
                for (x, y) in [(o, -1 - k), (o + 1, -1 - k), (o, size + k), (o + 1, size + k),
                               (-1 - k, o), (-1 - k, o + 1), (size + k, o), (size + k, o + 1)] {
                    beams.addRect(CGRect(x: x, y: y, width: 1, height: 1))
                }
            }
            let diagonal = Int((Double(r) * 0.78).rounded())
            for (sx, sy) in [(-1, -1), (1, -1), (-1, 1), (1, 1)] {
                let cx = r + sx * (diagonal + 1) - (sx > 0 ? 1 : 0)
                let cy = r + sy * (diagonal + 1) - (sy > 0 ? 1 : 0)
                beams.addRect(CGRect(x: cx, y: cy, width: 1, height: 1))
                beams.addRect(CGRect(x: cx + sx, y: cy + sy, width: 1, height: 1))
            }
        }
        self.core = core
        self.rim = rim
        self.rays = beams
    }
}
