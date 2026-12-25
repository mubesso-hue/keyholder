import SwiftUI

// MARK: - Titles

/// A serif italic title. Words wrapped in asterisks are drawn heavier, the way
/// the designs stroke "down", "up" and "hand": `TitleText("Phone *down*\nLook *up*")`.
struct TitleText: View {
    let text: String
    var size: CGFloat = 48

    init(_ text: String, size: CGFloat = 48) {
        self.text = text
        self.size = size
    }

    private struct Word: Identifiable {
        let id: Int
        let text: String
        let heavy: Bool
    }

    private var lines: [[Word]] {
        var id = 0
        return text.components(separatedBy: "\n").map { line in
            var heavy = false
            var words: [Word] = []
            // Asterisks toggle the heavy style; spaces split words.
            for (index, part) in line.components(separatedBy: "*").enumerated() {
                heavy = index % 2 == 1
                for word in part.split(separator: " ") {
                    words.append(Word(id: id, text: String(word), heavy: heavy))
                    id += 1
                }
            }
            return words
        }
    }

    /// The same title with its longest line broken in two, as evenly as its
    /// words allow: "De retour dans un instant" on a small phone.
    private var brokenLines: [[Word]] {
        func length(_ words: ArraySlice<Word>) -> Int { words.reduce(0) { $0 + $1.text.count + 1 } }
        var lines = self.lines
        guard let longest = lines.indices.max(by: { length(lines[$0][...]) < length(lines[$1][...]) }),
              lines[longest].count > 1 else { return lines }
        let words = lines[longest]
        let cut = (1..<words.count).min {
            max(length(words[..<$0]), length(words[$0...])) < max(length(words[..<$1]), length(words[$1...]))
        } ?? 1
        lines.replaceSubrange(longest...longest, with: [Array(words[..<cut]), Array(words[cut...])])
        return lines
    }

    var body: some View {
        // The title never shrinks or wraps by itself (`fixedSize`), so one that
        // fits none of these would push the whole page off the right edge.
        ViewThatFits(in: .horizontal) {
            layout(size)
            layout(size * 0.86)
            layout(size * 0.72)
            layout(size * 0.86, broken: true)
            layout(size * 0.72, broken: true)
            layout(size * 0.58, broken: true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text.replacingOccurrences(of: "*", with: "").replacingOccurrences(of: "\n", with: " "))
        .accessibilityAddTraits(.isHeader)
    }

    private func layout(_ size: CGFloat, broken: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: -size * 0.16) {
            ForEach(Array((broken ? brokenLines : lines).enumerated()), id: \.offset) { _, words in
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
        .foregroundStyle(.skyText)
        .fixedSize()
        .followsSky()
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

// MARK: - Surfaces

/// A card or list container: flat panel colour, rounded corners.
struct Panel: ViewModifier {
    var radius: CGFloat = 16
    var padding: CGFloat = 16

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(Theme.panel))
            .onPanel()
    }
}

extension View {
    func panel(radius: CGFloat = 16, padding: CGFloat = 16) -> some View {
        modifier(Panel(radius: radius, padding: padding))
    }
}

/// A small label above a panel: "Their block", "This week".
struct SectionLabel: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(Theme.sans(14, .medium))
            .foregroundStyle(.skyMuted)
            .accessibilityAddTraits(.isHeader)
            .followsSky()
    }
}

/// A hairline between rows inside a panel.
struct RowDivider: View {
    var body: some View {
        Rectangle().fill(Theme.divider).frame(height: 1)
    }
}

/// A labelled group of rows in one panel, with an optional note underneath.
struct PanelSection<Content: View>: View {
    var title: String?
    var footer: String?
    @ViewBuilder var content: Content

    init(_ title: String? = nil, footer: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.footer = footer
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let title { SectionLabel(title) }
            VStack(alignment: .leading, spacing: 0) { content }
                .padding(.horizontal, 16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.panel))
                .onPanel()
            if let footer {
                Text(footer)
                    .font(Theme.small)
                    .foregroundStyle(.skyMuted)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
                    .followsSky()
            }
        }
    }
}

/// "Label ........ value" inside a panel.
struct InfoRow: View {
    let label: String
    let value: String

    init(_ label: String, _ value: String) {
        self.label = label
        self.value = value
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label).font(Theme.body).foregroundStyle(Theme.muted)
            Spacer(minLength: 8)
            Text(value)
                .font(Theme.sans(15, .semibold))
                .foregroundStyle(Theme.text)
                .multilineTextAlignment(.trailing)
        }
        .padding(.vertical, 14)
        .frame(minHeight: 48)
    }
}

/// Two things at the ends of a row. When a line can't hold both in full, the
/// second goes underneath: nothing is cut off, whatever the language and the
/// text size.
struct FittedRow<Leading: View, Trailing: View>: View {
    @ViewBuilder var leading: Leading
    @ViewBuilder var trailing: Trailing

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                leading.lineLimit(1)
                Spacer(minLength: 16)
                trailing.lineLimit(1)
            }
            VStack(alignment: .leading, spacing: 3) {
                leading
                trailing
            }
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 10)
        }
    }
}

/// A page laid out to fill the screen, spacers and all, that scrolls when its
/// words need more room than there is: a small iPhone, large text, French.
struct FillOrScroll<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        GeometryReader { page in
            ScrollView {
                content
                    .frame(maxWidth: .infinity, minHeight: page.size.height, alignment: .topLeading)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }
}

// MARK: - Buttons

/// A button's words with someone's name in them, or without it where the name
/// is too long for one line. Names go up to 40 characters.
struct NameLabel: View {
    let named: String
    let short: String

    init(_ named: String, short: String) {
        self.named = named
        self.short = short
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            Text(named).lineLimit(1)
            Text(short).lineLimit(1)
        }
    }
}

/// The one main action on a screen: accent fill, night type. On a daytime
/// sky it turns navy with light type, like a night panel.
struct PrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.skyInk) private var ink
    var fullWidth = true
    var compact = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.sans(compact ? 14 : 16, .semibold))
            .foregroundStyle(ink.buttonText.color)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .padding(.horizontal, compact ? 14 : 18)
            .frame(maxWidth: fullWidth ? .infinity : nil, minHeight: compact ? 40 : 44)
            .background(RoundedRectangle(cornerRadius: compact ? 10 : 12, style: .continuous).fill(ink.buttonFill.color))
            .opacity(isEnabled ? (configuration.isPressed ? 0.8 : 1) : 0.45)
    }
}

/// A second choice: night fill inside a panel, panel fill on the night sky.
struct SecondaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    var fullWidth = false
    /// True when the button sits directly on the sky rather than inside a panel.
    var onSky = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.sans(14, .medium))
            .foregroundStyle(Theme.text)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .padding(.horizontal, 14)
            .frame(maxWidth: fullWidth ? .infinity : nil, minHeight: onSky ? 44 : 40)
            .background(RoundedRectangle(cornerRadius: onSky ? 12 : 10, style: .continuous)
                .fill(onSky ? Theme.panel : Theme.night))
            .opacity(isEnabled ? (configuration.isPressed ? 0.7 : 1) : 0.45)
    }
}

/// Words that act: "Rename", "Say no", "End their block".
struct TextActionStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.skyInk) private var ink
    var color: Color = Theme.accent
    var size: CGFloat = 15
    var weight: Font.Weight = .medium

    /// On the sky, the night colours become the sky's: lavender becomes navy by day.
    private var shown: Color {
        guard ink != SkyPalette.nightInk else { return isEnabled ? color : Theme.disabled }
        guard isEnabled else { return ink.muted.color.opacity(0.6) }
        switch color {
        case Theme.text: return ink.text.color
        case Theme.muted: return ink.muted.color
        case Theme.accent: return ink.accent.color
        case Theme.allowance: return ink.allowance.color
        // Rose on a dark sky, deep red on a light one.
        case Theme.danger: return ink.danger
        default: return color
        }
    }

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.sans(size, weight))
            .foregroundStyle(shown)
            .opacity(configuration.isPressed ? 0.6 : 1)
            .contentShape(Rectangle())
    }
}

/// The emergency unlock itself: the one soft-red button.
struct DangerButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.button)
            .foregroundStyle(Theme.night)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .padding(.horizontal, 18)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.danger))
            .opacity(isEnabled ? (configuration.isPressed ? 0.8 : 1) : 0.45)
    }
}

/// A choice in a row of choices: "Off · 15 min · 30 min".
struct ChoiceChip: View {
    let label: String
    let selected: Bool
    /// The unselected fill: `night` when the chip sits inside a panel.
    var idle: Color = Theme.panel
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(label)
                .font(Theme.sans(15, selected ? .semibold : .medium))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .foregroundStyle(selected ? Theme.night : Theme.text)
                .padding(.horizontal, 6)
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(selected ? Theme.accent : idle))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }
}

// MARK: - Sheets built from system lists

/// A system form dressed for the night: night background, panel rows.
struct NightForm<Content: View>: View {
    @ViewBuilder var content: Content

    init(@ViewBuilder content: () -> Content) { self.content = content() }

    var body: some View {
        Form {
            Group { content }
                .listRowBackground(Theme.panel)
                .listRowSeparatorTint(Theme.divider)
        }
        .scrollContentBackground(.hidden)
        .background(Theme.night.ignoresSafeArea())
        .nightSheet()
    }
}

extension View {
    /// Type, tint and colour scheme for anything presented as a sheet. Sheets
    /// are night whatever the sky: they are panels the size of the screen.
    func nightSheet() -> some View {
        self
            .environment(\.skyLook, .night)
            .onPanel()
            .font(Theme.body)
            .foregroundStyle(Theme.text)
            .tint(Theme.accent)
            .preferredColorScheme(.dark)
            .presentationBackground(Theme.night)
    }
}
