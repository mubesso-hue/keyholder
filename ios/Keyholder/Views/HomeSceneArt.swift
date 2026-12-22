import SwiftUI

/// A drawing made of square pixels, grouped by colour so each colour is one
/// fill. Coordinates are whole pixels; the size of a pixel is chosen when it
/// is drawn. The drawings below are rows of characters: each character is a
/// colour from `inks`, and "." is empty.
struct PixelStamp {
    struct Pixel {
        var x: Int
        var y: Int
        var ink: Character
    }

    private struct Layer {
        let ink: Character
        let color: Color
        let path: Path
    }

    private let layers: [Layer]

    static let inks: [Character: UInt32] = [
        "o": 0x4A4F78, // outline
        "w": 0xF6F4EF, // cream fur
        "p": 0xFFD3C2, // inner ear
        "s": 0xD9D7E6, // soft shade
        "d": 0x22263F, // night: eyes, nose
        "c": 0xF3A0A6, // cheeks
        "m": 0xEFE5D6, // muzzle
        "y": 0xFFF6C2, // sparkle
        "g": 0xFFD84D, // gold
        "a": 0xE8A92A, // deep gold
        "h": 0xBDB9D0, // paw and wing shade
        "b": 0xE9E4F7, // songbird body: the stars' colour
        "u": 0xA6B2D9, // songbird wing
        "k": 0x7F89B3, // songbird tail
        "e": 0xF3C977, // beak
        "r": 0xC98A1C, // golden bird tail
        "x": 0x9DB8F2, // sweat
        "q": 0x5A6390, // dust
        // The tree: brown bark and green leaves, kept dim for the night.
        "1": 0x4A3A3D, // bark
        "2": 0x3A2E35, // bark in shade
        "3": 0x5E4943, // bark in moonlight
        "4": 0x2F5C4C, // leaves
        "5": 0x274A45, // leaves in shade
        "6": 0x3F7658, // leaves in moonlight
    ]

    static func color(_ ink: Character) -> Color {
        Color(hex: inks[ink] ?? 0xFFFFFF)
    }

    /// `swap` redraws one ink as another: the golden bird is the songbird recoloured.
    init(_ pixels: [Pixel], swap: [Character: Character] = [:]) {
        var order: [Character] = []
        var rows: [Character: [Int: [Int]]] = [:]
        for pixel in pixels {
            let ink = swap[pixel.ink] ?? pixel.ink
            if rows[ink] == nil {
                order.append(ink)
                rows[ink] = [:]
            }
            rows[ink]?[pixel.y, default: []].append(pixel.x)
        }
        var built: [Layer] = []
        for ink in order {
            guard let hex = Self.inks[ink], let byRow = rows[ink] else { continue }
            var path = Path()
            for (y, columns) in byRow {
                // Neighbours in a row become one rectangle.
                let sorted = columns.sorted()
                var start = sorted[0]
                var end = sorted[0]
                for x in sorted.dropFirst() {
                    if x <= end + 1 {
                        end = max(end, x)
                    } else {
                        path.addRect(CGRect(x: start, y: y, width: end - start + 1, height: 1))
                        start = x
                        end = x
                    }
                }
                path.addRect(CGRect(x: start, y: y, width: end - start + 1, height: 1))
            }
            built.append(Layer(ink: ink, color: Color(hex: hex), path: path))
        }
        layers = built
    }

    init(rows: [String], x: Int = 0, y: Int = 0, swap: [Character: Character] = [:]) {
        self.init(Self.pixels(rows, x: x, y: y), swap: swap)
    }

    /// The pixels of a drawing, with its top-left corner at (x, y).
    static func pixels(_ rows: [String], x: Int = 0, y: Int = 0) -> [Pixel] {
        var out: [Pixel] = []
        for (j, row) in rows.enumerated() {
            for (i, ink) in row.enumerated() where ink != "." {
                out.append(Pixel(x: x + i, y: y + j, ink: ink))
            }
        }
        return out
    }

    /// Draws with hard edges. `origin` and `unit` should sit on whole screen pixels.
    /// `recolor` draws some inks in other colours: the tree in daylight.
    func draw(in context: inout GraphicsContext, at origin: CGPoint, unit: CGFloat,
              recolor: [Character: Color] = [:]) {
        let place = CGAffineTransform(a: unit, b: 0, c: 0, d: unit, tx: origin.x, ty: origin.y)
        for layer in layers {
            context.fill(layer.path.applying(place), with: .color(recolor[layer.ink] ?? layer.color),
                         style: FillStyle(antialiased: false))
        }
    }
}

// MARK: - The bear, in parts

/// The home screen's bear, taken apart so he can move: head, body, legs, arms,
/// the key in his hand, and eyes drawn per frame. Standing still with his arms
/// down, the parts add up to `PixelSprite.bear` exactly.
enum BearArt {
    static let width = 29
    static let height = 21

    enum Legs: Int, CaseIterable { case stand, stepLeft, stepRight, kickLeft, kickRight, spread, dangle, squash }
    enum Arm: Int, CaseIterable { case down, out, high, half }
    enum Eyes: Int, CaseIterable {
        case open, shut, up, upLeft, upRight, left, right, wide, happy, dizzy0, dizzy1, dizzy2, dizzy3
    }

    /// Rows 0–11, without eyes.
    static let head = PixelStamp(rows: [
        ".......ooo....ooo............",
        "......owwwo..owwwo...........",
        ".....owppwsooswppwo..........",
        ".....owppwwwwwwppwo..........",
        "....owwwwwwwwwwwwwso.........",
        "...owwwwwwwwwwwwwwwso........",
        "..owwwwwwwwwwwwwwwwwso.......",
        "..owwccwwwmddmwwwccwso.......",
        "..owwccwwwmmmmwwwccwso.......",
        "..owwwwwwwwwwwwwwwwsso.......",
        "...owwwwwwwwwwwwwwwso........",
        "....owwwwwwwwwwwwwso.........",
    ])

    /// Rows 12–17, without arms.
    static let torso = PixelStamp(rows: [
        "...ssssssssssssssssss........",
        "....wwwwwwwwwwwwwwww.........",
        "....swwwwwwwwwwwwwws.........",
        "....swwwwwwwwwwwwwws.........",
        "...owwwwwwwwwwwwwwwwo........",
        "...owwwwwwwwwwwwwwwso........",
    ], y: 12)

    static func legs(_ legs: Legs) -> PixelStamp { legStamps[legs.rawValue] }
    static func leftArm(_ arm: Arm) -> PixelStamp { leftArmStamps[arm.rawValue] }
    static func rightArm(_ arm: Arm) -> PixelStamp { rightArmStamps[arm.rawValue] }
    /// The key, wherever his right hand is.
    static func key(_ arm: Arm) -> PixelStamp { keyStamps[arm.rawValue] }
    static func eyes(_ eyes: Eyes) -> PixelStamp { eyeStamps[eyes.rawValue] }

    static let openMouth = PixelStamp([.init(x: 11, y: 9, ink: "d"), .init(x: 12, y: 9, ink: "d")])
    /// The "!" over his head, its dot between his ears.
    static let bang = PixelStamp(rows: ["ee", "ee", "ee", "..", "ee"])
    static let star = PixelStamp(rows: [".e.", "eee", ".e."])

    // Legs start at row 18.
    private static let legStamps: [PixelStamp] = Legs.allCases.map { PixelStamp(rows: legRows($0), y: 18) }

    private static func legRows(_ legs: Legs) -> [String] {
        switch legs {
        case .stand:
            return [
                "....owwwwwwsswwwwwwo.........",
                "....owwwwwwoowwwwwwo.........",
                ".....oooooo..oooooo..........",
            ]
        case .stepLeft:
            return [
                "....owwwwwwsswwwwwwo.........",
                ".....oooooooowwwwwwo.........",
                ".............oooooo..........",
            ]
        case .stepRight:
            return [
                "....owwwwwwsswwwwwwo.........",
                "....owwwwwwoooooooo..........",
                ".....oooooo..................",
            ]
        // In the air: one leg kicks out, the other dangles a pixel longer.
        case .kickLeft:
            return [
                "..owwwwwwwwsswwwwwwo.........",
                ".owwwwwwooo.owwwwwwo.........",
                ".ooooooo....owwwwwwo.........",
                ".............oooooo..........",
            ]
        case .kickRight:
            return [
                "....owwwwwwsswwwwwwwwo.......",
                "....owwwwwwo.ooowwwwwwo......",
                "....owwwwwwo....ooooooo......",
                ".....oooooo..................",
            ]
        case .spread:
            return [
                "..owwwwwwwwsswwwwwwwwo.......",
                ".owwwwwwooo..ooowwwwwwo......",
                ".ooooooo........ooooooo......",
            ]
        case .dangle:
            return [
                "....owwwwwwsswwwwwwo.........",
                "....owwwwwwoowwwwwwo.........",
                "....owwwwwwoowwwwwwo.........",
                ".....oooooo..oooooo..........",
            ]
        // Just landed: feet apart.
        case .squash:
            return [
                "...owwwwwwwsswwwwwwwo........",
                "...owwwwwwwoowwwwwwwo........",
                "....ooooooo..ooooooo.........",
            ]
        }
    }

    // Arms reach outside the 29-pixel grid, so they are placed by their own corner.
    private static func leftArmPixels(_ arm: Arm) -> [PixelStamp.Pixel] {
        switch arm {
        case .down:
            return PixelStamp.pixels(["..o.", "owws", "owww", "owhh", ".ooo"], x: 0, y: 12)
        // Raised and leaning out.
        case .out:
            return PixelStamp.pixels([
                ".oo......",
                "owwo.....",
                "owwo.....",
                ".owwo....",
                "..owwwoo.",
                "...owwws.",
                "....ooooo",
                "........o",
                "........o",
                "........o",
            ], x: -5, y: 7)
        // Straight up.
        case .high:
            return PixelStamp.pixels([
                ".oo....",
                "owwo...",
                "owwo...",
                "owwo...",
                ".owwo..",
                ".owwwo.",
                ".owwws.",
                "..ooooo",
                "......o",
                "......o",
                "......o",
            ], x: -3, y: 6)
        // Half lifted: the startled wiggle.
        case .half:
            return PixelStamp.pixels([".oo..", "owwo.", "owwws", ".owww", "..ooo", "....o"], x: -1, y: 11)
        }
    }

    private static let leftArmStamps: [PixelStamp] = Arm.allCases.map { PixelStamp(leftArmPixels($0)) }

    /// His body is 24 pixels wide, so the right arm is the left one mirrored about it.
    private static let rightArmStamps: [PixelStamp] = Arm.allCases.map { arm in
        PixelStamp(leftArmPixels(arm).map { PixelStamp.Pixel(x: 23 - $0.x, y: $0.y, ink: $0.ink) })
    }

    private static let keyStamps: [PixelStamp] = Arm.allCases.map { arm in
        let corner: (x: Int, y: Int)
        switch arm {
        case .down: corner = (24, 11)
        case .half: corner = (25, 8)
        case .out: corner = (29, 4)
        case .high: corner = (27, 3)
        }
        let shape: [(Int, Int, Character)] = [
            (0, 0, "y"), (4, 1, "g"), (3, 2, "g"), (4, 2, "a"), (2, 3, "g"),
            (0, 4, "y"), (1, 4, "g"), (0, 5, "g"), (1, 5, "a"),
        ]
        return PixelStamp(shape.map { PixelStamp.Pixel(x: corner.x + $0.0, y: corner.y + $0.1, ink: $0.2) })
    }

    private static let eyeStamps: [PixelStamp] = Eyes.allCases.map { eyes in
        let ink: Character = eyes == .shut ? "h" : "d"
        return PixelStamp(eyeSpots(eyes).map { PixelStamp.Pixel(x: $0.0, y: $0.1, ink: ink) })
    }

    private static func eyeSpots(_ eyes: Eyes) -> [(Int, Int)] {
        switch eyes {
        case .open, .shut: return [(8, 6), (15, 6)]
        case .up: return [(8, 5), (15, 5)]
        case .upLeft: return [(7, 5), (14, 5)]
        case .upRight: return [(9, 5), (16, 5)]
        case .left: return [(7, 6), (14, 6)]
        case .right: return [(9, 6), (16, 6)]
        case .wide: return [(8, 5), (8, 6), (15, 5), (15, 6)]
        case .happy: return [(7, 6), (8, 5), (9, 6), (14, 6), (15, 5), (16, 6)]
        // Rolling eyes after a landing.
        case .dizzy0: return [(8, 5), (16, 6)]
        case .dizzy1: return [(9, 6), (15, 6)]
        case .dizzy2: return [(8, 6), (15, 5)]
        case .dizzy3: return [(7, 6), (16, 5)]
        }
    }
}

// MARK: - The owl

/// The owl, seen from the front. Its eyes are 3×3 gold squares; the pupil is
/// placed per frame, so it can look around.
enum OwlArt {
    enum Wings: Int, CaseIterable { case up, level, down }

    private static let perched: [String] = [
        ".o.........o.",
        "owo.......owo",
        "owwooooooowwo",
        "owwwwwwwwwwwo",
        "owgggwwwgggwo",
        "owgggwawgggwo",
        "owgggwawgggwo",
        "owwwwwwwwwwwo",
        "ohwwswwwswwho",
        "ohhwwwswwwhho",
        "ohhwswwwswhho",
        ".ohwwwwwwwho.",
        "..oowwwwwoo..",
        "....aa.aa....",
    ]

    /// Sitting: 13 pixels wide. The head is separate so it can tilt and duck.
    static let head = PixelStamp(rows: Array(perched[0..<8]))
    static let body = PixelStamp(rows: Array(perched[8...]), y: 8)

    /// Flying: 27 pixels wide and 13 tall, the same head between two wings.
    static func flying(_ wings: Wings) -> PixelStamp { flyingStamps[wings.rawValue] }

    private static let flyingStamps: [PixelStamp] = Wings.allCases.map { wings in
        // Each row is the left half; the right half is its mirror image.
        PixelStamp(rows: leftHalf(wings).map { row in row + String(row.dropLast().reversed()) })
    }

    private static func leftHalf(_ wings: Wings) -> [String] {
        switch wings {
        case .up:
            return [
                "oo......o.....",
                "ohoo...owo....",
                "ohhhoo.owwoooo",
                ".ohhhhoowwwwww",
                "..ohhhhowgggww",
                "...ohhhowgggwa",
                "....oohowgggwa",
                "......oowwwwww",
                ".......ohwwsww",
                ".......ohhwwws",
                "........ohwwww",
                ".........oowww",
                "...........aa.",
            ]
        case .level:
            return [
                "........o.....",
                ".......owo....",
                ".......owwoooo",
                ".......owwwwww",
                ".......owgggww",
                ".......owgggwa",
                ".......owgggwa",
                ".ooooooowwwwww",
                "ohhhhhhhhwwsww",
                ".oohhhhohhwwws",
                "...oooo.ohwwww",
                ".........oowww",
                "...........aa.",
            ]
        case .down:
            return [
                "........o.....",
                ".......owo....",
                ".......owwoooo",
                ".......owwwwww",
                ".......owgggww",
                ".......owgggwa",
                ".......owgggwa",
                ".....ooowwwwww",
                "...oohhhhwwsww",
                "..ohhhhohhwwws",
                ".ohhhoo.ohwwww",
                "ohhoo....oowww",
                "oo.........aa.",
            ]
        }
    }
}

// MARK: - The small birds

/// The songbird and the golden bird: one drawing, seen from the side, 9 × 7.
enum BirdArt {
    enum Wings: Int, CaseIterable { case up, level, down }

    static func stamp(golden: Bool, wings: Wings, facingLeft: Bool) -> PixelStamp {
        stamps[(golden ? 6 : 0) + (facingLeft ? 3 : 0) + wings.rawValue]
    }

    private static let goldenInks: [Character: Character] = ["b": "g", "u": "a", "k": "r", "e": "w"]

    /// Songbird then golden bird; within each, facing right then left; within each, the three wing frames.
    private static let stamps: [PixelStamp] = {
        var all: [PixelStamp] = []
        for golden in [false, true] {
            for facingLeft in [false, true] {
                for wings in Wings.allCases {
                    var pixels = PixelStamp.pixels(rows(wings))
                    if facingLeft {
                        pixels = pixels.map { PixelStamp.Pixel(x: 8 - $0.x, y: $0.y, ink: $0.ink) }
                    }
                    all.append(PixelStamp(pixels, swap: golden ? goldenInks : [:]))
                }
            }
        }
        return all
    }()

    /// Facing right.
    private static func rows(_ wings: Wings) -> [String] {
        switch wings {
        case .up:
            return [
                "..uu.....",
                "..uuu....",
                "...uubbb.",
                "..bbbbdbe",
                "kbbbbbbb.",
                ".kbbbbb..",
                ".........",
            ]
        case .level:
            return [
                ".........",
                ".........",
                ".....bbb.",
                "..bbbbdbe",
                "kbuuuubb.",
                ".kbbbbb..",
                ".........",
            ]
        case .down:
            return [
                ".........",
                ".........",
                ".....bbb.",
                "..bbbbdbe",
                "kbbuubbb.",
                ".kbuuub..",
                "...uu....",
            ]
        }
    }
}

// MARK: - The tree

/// The tree on the left of the home screen: a trunk at the edge, a few long
/// branches reaching toward the middle, small clumps of leaves. It is grown
/// once, on a grid of cells, from a handful of hand-placed lines, and comes
/// out the same every time.
struct HomeTree {
    static let shared = HomeTree()

    static let columns = 84
    static let rows = 180
    /// The row at the top of the grass. The grid carries on below it, behind the ground.
    static let groundRow = 170
    /// Columns of the grid that hang off the left edge of the screen.
    static let overhang = 4

    /// The part of the tree a clump of leaves moves with.
    enum Limb { case top, upper, perch, lower }

    struct Clump {
        let stamp: PixelStamp
        let column: Int
        let row: Int
        let limb: Limb
    }

    let wood: PixelStamp
    let clumps: [Clump]
    /// Where the owl sits: its left column, and the row of branch under its feet.
    let perchColumn: Int
    let perchRow: Int

    // The lines are in the points of the 393 × 852 design, where a cell is
    // 3 points and the grid's corner is at (-12, 280): x, y, thickness in cells.
    private static let cell = 3.0
    private static let left = -12.0
    private static let top = 280.0

    private static let limbs: [[(Double, Double, Double)]] = [
        // Trunk and roots.
        [(4, 806, 9), (7, 760, 8), (9, 700, 7), (13, 620, 6), (17, 540, 5.2), (21, 460, 4.2), (28, 390, 3.2), (35, 336, 2)],
        [(-12, 800, 4), (4, 792, 5), (22, 798, 3.5), (30, 803, 2)],
        // The owl's branch, with a twig up and a twig down.
        [(16, 546, 4), (60, 531, 3.4), (105, 522, 3), (160, 522, 2.6), (190, 512, 2), (212, 500, 1)],
        [(166, 520, 1.6), (176, 498, 1)],
        [(176, 517, 1.6), (192, 534, 1)],
        // The branch above it.
        [(21, 456, 3), (58, 438, 2.4), (98, 427, 2), (136, 420, 1)],
        [(66, 435, 1.5), (80, 451, 1)],
        // The crown.
        [(30, 374, 2), (58, 348, 1.6), (82, 330, 1)],
        [(25, 400, 1.8), (4, 378, 1)],
        // A low branch and a stub.
        [(12, 630, 2.2), (45, 614, 1.6), (70, 604, 1)],
        [(13, 588, 2.2), (-12, 572, 1.5)],
    ]

    /// Leaves: centre in design points, radii in cells, and the limb they shake with.
    private static let leaves: [(Double, Double, Double, Double, Limb)] = [
        (36, 322, 8, 5, .top), (86, 326, 6.5, 4.5, .top), (1, 372, 6, 4, .top),
        (140, 417, 7, 4.4, .upper), (97, 419, 5, 3.2, .upper), (83, 455, 3.6, 2.6, .upper),
        (214, 497, 6.5, 4.2, .perch), (178, 493, 4.6, 3.2, .perch), (195, 538, 4, 2.8, .perch),
        (73, 601, 4.6, 3, .lower), (-6, 568, 5, 3.4, .lower),
    ]

    private init() {
        let columns = HomeTree.columns
        let rows = HomeTree.rows
        var mask = [Bool](repeating: false, count: columns * rows)

        func fill(_ i: Int, _ j: Int) {
            if i >= 0, j >= 0, i < columns, j < rows { mask[j * columns + i] = true }
        }
        func filled(_ i: Int, _ j: Int) -> Bool {
            i >= 0 && j >= 0 && i < columns && j < rows && mask[j * columns + i]
        }
        /// A round dab of wood, `thickness` cells across.
        func dab(_ x: Double, _ y: Double, _ thickness: Double) {
            let cx = (x - HomeTree.left) / HomeTree.cell
            let cy = (y - HomeTree.top) / HomeTree.cell
            let r = thickness / 2
            fill(Int(cx.rounded(.down)), Int(cy.rounded(.down)))
            let firstRow = Int((cy - r).rounded(.down))
            let lastRow = Int((cy + r).rounded(.up))
            let firstColumn = Int((cx - r).rounded(.down))
            let lastColumn = Int((cx + r).rounded(.up))
            for j in firstRow...lastRow {
                for i in firstColumn...lastColumn {
                    let dx = Double(i) + 0.5 - cx
                    let dy = Double(j) + 0.5 - cy
                    if dx * dx + dy * dy <= r * r { fill(i, j) }
                }
            }
        }

        for limb in HomeTree.limbs {
            for k in 0..<(limb.count - 1) {
                let a = limb[k]
                let b = limb[k + 1]
                let steps = max(1, Int((hypot(b.0 - a.0, b.1 - a.1) / 1.2).rounded(.up)))
                for s in 0...steps {
                    let f = Double(s) / Double(steps)
                    dab(a.0 + (b.0 - a.0) * f, a.1 + (b.1 - a.1) * f, a.2 + (b.2 - a.2) * f)
                }
            }
        }

        // Wood: moonlight from the upper right, shade on the left and underneath.
        var bark = Mulberry(seed: 7)
        var woodPixels: [PixelStamp.Pixel] = []
        for j in 0..<rows {
            for i in 0..<columns where filled(i, j) {
                let shaded = !filled(i - 1, j) || !filled(i, j + 1)
                let lit = !filled(i + 1, j) || !filled(i, j - 1)
                var ink: Character = "1"
                if shaded && !lit {
                    ink = "2"
                } else if lit && !shaded {
                    ink = "3"
                } else if bark.next() < 0.05 {
                    ink = "2"
                }
                woodPixels.append(PixelStamp.Pixel(x: i, y: j, ink: ink))
            }
        }
        wood = PixelStamp(woodPixels)

        // Leaves: a ragged blob, a few gaps, a few strays.
        var grown: [Clump] = []
        for (index, leaf) in HomeTree.leaves.enumerated() {
            let (cx, cy, rx, ry, limb) = leaf
            var random = Mulberry(seed: UInt32(100 + index * 17))
            let reach = Int((rx + 3).rounded(.up))
            let rise = Int((ry + 3).rounded(.up))
            var pixels: [PixelStamp.Pixel] = []
            for j in -rise...rise {
                for i in -reach...reach {
                    let nx = (Double(i) + 0.5) / rx
                    let ny = (Double(j) + 0.5) / ry
                    let distance = (nx * nx + ny * ny).squareRoot()
                    let jitter = random.next()
                    let inside: Bool
                    if distance < 0.78 + jitter * 0.3 {
                        inside = random.next() > 0.07
                    } else {
                        inside = distance < 1.3 && random.next() < 0.1
                    }
                    guard inside else { continue }
                    var ink: Character = "4"
                    if ny > 0.3 + jitter * 0.3 {
                        ink = "5"
                    } else if nx * 0.55 - ny > 0.35 + jitter * 0.25 {
                        ink = "6"
                    }
                    pixels.append(PixelStamp.Pixel(x: i + reach, y: j + rise, ink: ink))
                }
            }
            let column = Int(((cx - HomeTree.left) / HomeTree.cell).rounded()) - reach
            let row = Int(((cy - HomeTree.top) / HomeTree.cell).rounded()) - rise
            grown.append(Clump(stamp: PixelStamp(pixels), column: column, row: row, limb: limb))
        }
        clumps = grown

        // The owl sits 41 columns in; find the top of the branch under the middle of it.
        let seat = 41
        var branch = 80
        for j in 73..<rows where filled(seat + 6, j) {
            branch = j
            break
        }
        perchColumn = seat
        perchRow = branch
    }

    /// A small fixed-seed generator, so the tree never changes.
    private struct Mulberry {
        var seed: UInt32

        mutating func next() -> Double {
            seed = seed &+ 0x6D2B_79F5
            var t = (seed ^ (seed >> 15)) &* (1 | seed)
            t = (t &+ ((t ^ (t >> 7)) &* (61 | t))) ^ t
            return Double(t ^ (t >> 14)) / 4_294_967_296
        }
    }
}
