import SwiftUI

// The serif titles' lettering, on its own so the statistics page's report
// extension can draw it too. `TitleText` is what the app's pages use.

/// One word of a title. Words between asterisks are drawn heavier.
struct TitleWord: Identifiable {
    let id: Int
    let text: String
    let heavy: Bool

    static func lines(of text: String) -> [[TitleWord]] {
        var id = 0
        return text.components(separatedBy: "\n").map { line in
            var words: [TitleWord] = []
            // Asterisks toggle the heavy style; spaces split words.
            for (index, part) in line.components(separatedBy: "*").enumerated() {
                for word in part.split(separator: " ") {
                    words.append(TitleWord(id: id, text: String(word), heavy: index % 2 == 1))
                    id += 1
                }
            }
            return words
        }
    }

    /// What VoiceOver reads.
    static func plain(_ text: String) -> String {
        text.replacingOccurrences(of: "*", with: "").replacingOccurrences(of: "\n", with: " ")
    }
}

/// One line of a title.
struct TitleLine: View {
    let words: [TitleWord]
    let size: CGFloat

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: size * 0.2) {
            ForEach(words) { word in
                if word.heavy {
                    HeavyText(text: word.text, font: Theme.title(size), spread: size * 0.022, tracking: size * 0.04)
                } else {
                    Text(word.text).font(Theme.title(size))
                }
            }
        }
    }
}

/// The same word drawn nine times a hair apart: a stroke in the text colour.
/// That makes each letter fatter without moving it apart, so the letters get
/// that room back as extra tracking (the website does the same).
private struct HeavyText: View {
    let text: String
    let font: Font
    let spread: CGFloat
    let tracking: CGFloat

    private static let directions: [(CGFloat, CGFloat)] = [
        (0, 0), (1, 0), (-1, 0), (0, 1), (0, -1), (0.7, 0.7), (-0.7, 0.7), (0.7, -0.7), (-0.7, -0.7),
    ]

    var body: some View {
        ZStack {
            ForEach(0..<Self.directions.count, id: \.self) { i in
                Text(text)
                    .font(font)
                    .tracking(tracking)
                    .offset(x: Self.directions[i].0 * spread, y: Self.directions[i].1 * spread)
            }
        }
    }
}
