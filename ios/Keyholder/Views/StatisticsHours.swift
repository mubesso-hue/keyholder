import SwiftUI
import UIKit

// When in the day the blocked apps were used: a day's hours as bars to touch,
// and a week's days in four parts, with the minutes written in.

/// A day hour by hour. One hour is always picked, the fullest to begin with:
/// its time and minutes are written above the bars.
struct DayHours: View {
    /// All 24.
    let hours: [UsageHistory.Slot]
    /// "Given by Sam".
    let givenBy: String

    @State private var touched: Int?

    private static let barHeight: CGFloat = 104

    /// From seven in the morning to eleven at night, further when the apps
    /// were used outside that.
    private var shown: Range<Int> {
        let used = hours.indices.filter { hours[$0].total > 0 }
        return min(7, used.first ?? 7)..<max(23, (used.last ?? 0) + 1)
    }

    private var most: Int { max(hours.map(\.total).max() ?? 0, 1) }
    private var picked: Int { touched ?? hours.firstIndex { $0.total == most } ?? 12 }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(StatsWords.hours(picked, picked + 1)).font(Theme.sans(16, .medium))
                Spacer(minLength: 0)
                Text(StatsWords.length(hours[picked].total)).font(Theme.sans(20, .medium))
            }
            .foregroundStyle(Theme.text)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            Text(source(hours[picked]))
                .font(Theme.small)
                .foregroundStyle(Theme.muted)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .padding(.top, 2)
            VStack(spacing: 0) {
                HStack(alignment: .bottom, spacing: 0) {
                    ForEach(shown, id: \.self) { bar($0) }
                }
                .frame(height: Self.barHeight, alignment: .bottom)
                Rectangle().fill(Theme.divider).frame(height: 1)
                HStack(alignment: .top, spacing: 0) {
                    ForEach(shown, id: \.self) { label($0) }
                }
                .padding(.top, 5)
            }
            .overlay {
                SlideSurface { across in
                    let hour = shown.lowerBound + Int(across * CGFloat(shown.count))
                    touched = min(max(hour, shown.lowerBound), shown.upperBound - 1)
                }
            }
            .padding(.top, 10)
        }
        .sensoryFeedback(.selection, trigger: touched)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("When in the day"))
        .accessibilityValue(Text(verbatim: "\(StatsWords.hours(picked, picked + 1)), \(StatsWords.length(hours[picked].total)). \(source(hours[picked]))"))
        .accessibilityAdjustableAction { direction in
            let next = picked + (direction == .increment ? 1 : -1)
            if shown.contains(next) { touched = next }
        }
        .accessibilityIdentifier("dayHours")
    }

    /// Whose minutes they were. A blank keeps the line's place.
    private func source(_ slot: UsageHistory.Slot) -> String {
        let allowance = String(localized: "Allowance")
        switch (slot.allowance > 0, slot.given > 0) {
        case (true, true): return "\(allowance) \(StatsWords.length(slot.allowance)) · \(givenBy) \(StatsWords.length(slot.given))"
        case (true, false): return allowance
        case (false, true): return givenBy
        case (false, false): return " "
        }
    }

    private func bar(_ hour: Int) -> some View {
        let slot = hours[hour]
        let parts = [(slot.allowance, Theme.allowance), (slot.given, Theme.givenChart)].filter { $0.0 > 0 }
        return VStack(spacing: 2) {
            ForEach(Array(parts.enumerated()).reversed(), id: \.offset) { index, part in
                let radius: CGFloat = index == parts.count - 1 ? 3 : 0
                UnevenRoundedRectangle(topLeadingRadius: radius, topTrailingRadius: radius, style: .continuous)
                    .fill(part.1)
                    .frame(height: max(3, (Self.barHeight - 10) * CGFloat(part.0) / CGFloat(most)))
            }
        }
        .opacity(hour == picked ? 1 : 0.5)
        .padding(.horizontal, 2)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .background {
            if hour == picked {
                UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4, style: .continuous)
                    .fill(Color(hex: 0x4A5288))
            }
        }
    }

    /// Every second hour, every third when there are many, and the picked one
    /// in white when it has a number.
    private func label(_ hour: Int) -> some View {
        let every = shown.count > 18 ? 3 : 2
        return VStack(spacing: 0) {
            if hour % every == 0 {
                Text(StatsWords.hourNumber(hour))
                    .font(Theme.sans(12, hour == picked ? .bold : .regular, limit: 1.15))
                    .foregroundStyle(hour == picked ? Theme.text : Theme.muted)
                if StatsWords.saysPM, hour == 12 || hour == (shown.lowerBound + every - 1) / every * every {
                    Text(verbatim: hour < 12 ? "AM" : "PM")
                        .font(Theme.sans(11, limit: 1.15))
                        .foregroundStyle(Theme.muted)
                }
            }
        }
        .fixedSize()
        // Wider than its bar: it must not push the others.
        .frame(width: 0)
        .frame(maxWidth: .infinity, minHeight: 15, alignment: .top)
    }
}

/// A week's days side by side, each in four parts, with the minutes used in
/// each: from light pink for little time to red for a lot.
struct WeekParts: View {
    struct Day {
        let start: Date
        /// Night, morning, afternoon, evening. Nil for a day to come.
        let minutes: [Int]?
    }

    let days: [Day]
    let letters: [String]

    private struct Cell: Equatable {
        let day: Int
        let part: UsageHistory.DayPart
    }

    @State private var touched: Cell?

    /// From light pink to the month's red. No yellow or green: on this
    /// page those are the allowance and the given time.
    private static let steps: [(upTo: Int, color: Color, text: Color)] = [
        (0, Theme.divider, Theme.muted), (15, Color(hex: 0xFBDDE0), Theme.night), (30, Color(hex: 0xF9B3B6), Theme.night),
        (60, Color(hex: 0xF8888C), Theme.night), (.max, Color(hex: 0xF75D57), Theme.night),
    ]

    private func minutes(_ cell: Cell) -> Int { days[cell.day].minutes?[cell.part.rawValue] ?? 0 }

    /// The fullest one, until another is touched.
    private var picked: Cell {
        if let touched { return touched }
        let cells = days.indices.flatMap { day in UsageHistory.DayPart.allCases.map { Cell(day: day, part: $0) } }
        let most = cells.map(minutes).max() ?? 0
        return cells.first { minutes($0) == most } ?? Cell(day: 0, part: .night)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            StatsTotal(minutes: minutes(picked), comparison: when(picked))
            Grid(horizontalSpacing: 4, verticalSpacing: 4) {
                GridRow {
                    Color.clear.frame(width: 1, height: 1)
                    ForEach(days.indices, id: \.self) { day in
                        Text(letters[day])
                            .font(Theme.sans(12, day == picked.day ? .bold : .regular))
                            .foregroundStyle(day == picked.day ? Theme.text : Theme.muted)
                            .frame(maxWidth: .infinity)
                    }
                }
                .accessibilityHidden(true)
                ForEach(UsageHistory.DayPart.allCases, id: \.self) { part in
                    GridRow {
                        Text(name(part))
                            .font(Theme.sans(12, limit: 1.15))
                            .foregroundStyle(Theme.muted)
                            .lineLimit(1)
                            .fixedSize()
                            .gridColumnAlignment(.leading)
                            .padding(.trailing, 4)
                            .accessibilityHidden(true)
                        ForEach(days.indices, id: \.self) { square(Cell(day: $0, part: part)) }
                    }
                }
            }
            .padding(.top, 14)
        }
        .sensoryFeedback(.selection, trigger: touched)
    }

    @ViewBuilder
    private func square(_ cell: Cell) -> some View {
        let used = minutes(cell)
        let step = Self.steps.first { used <= $0.upTo } ?? Self.steps[0]
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        if days[cell.day].minutes == nil {
            Color.clear.frame(height: 42).frame(maxWidth: .infinity).accessibilityHidden(true)
        } else {
            Button { touched = cell } label: {
                Text(used > 0 ? StatsWords.short(used) : "")
                    .font(Theme.sans(12, .medium, limit: 1.15))
                    .foregroundStyle(step.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .padding(.horizontal, 1)
                    .frame(maxWidth: .infinity, minHeight: 42)
                    .background(shape.fill(step.color))
                    .overlay { if cell == picked { shape.strokeBorder(Theme.text, lineWidth: 2) } }
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(verbatim: "\(when(cell)), \(StatsWords.length(used))"))
            .accessibilityAddTraits(cell == picked ? [.isSelected] : [])
        }
    }

    private func name(_ part: UsageHistory.DayPart) -> String {
        switch part {
        case .morning: String(localized: "Morning")
        case .afternoon: String(localized: "Afternoon")
        case .evening: String(localized: "Evening")
        case .night: String(localized: "Night")
        }
    }

    /// "Wednesday evening, 6 PM – 12 AM". After midnight it's only "Wednesday,
    /// 12 – 6 AM": "Wednesday night" could be either end of the day.
    private func when(_ cell: Cell) -> String {
        let day = days[cell.day].start.formatted(.dateTime.weekday(.wide))
        let words = switch cell.part {
        case .morning: String(localized: "\(day) morning")
        case .afternoon: String(localized: "\(day) afternoon")
        case .evening: String(localized: "\(day) evening")
        case .night: day
        }
        let hours = cell.part.hours
        return "\(words.prefix(1).localizedUppercase + words.dropFirst()), \(StatsWords.hours(hours.lowerBound, hours.upperBound))"
    }
}

/// Lies over a chart and says where a finger is, from 0 at its left to 1 at
/// its right: at a tap, and all along a slide to the side. Up and down still
/// scrolls the page. `BackSwipe` leaves touches on it alone, so a slide to the
/// right doesn't go back a page.
struct SlideSurface: UIViewRepresentable {
    let moved: (CGFloat) -> Void

    final class Surface: UIView, UIGestureRecognizerDelegate {
        var moved: (CGFloat) -> Void = { _ in }
        private weak var slide: UIPanGestureRecognizer?

        init() {
            super.init(frame: .zero)
            // iOS can look through a view with nothing drawn on it.
            backgroundColor = UIColor(Theme.panel).withAlphaComponent(0.02)
            let pan = UIPanGestureRecognizer(target: self, action: #selector(handle(_:)))
            pan.maximumNumberOfTouches = 1
            pan.delegate = self
            addGestureRecognizer(pan)
            slide = pan
            addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(handle(_:))))
        }

        @available(*, unavailable) required init?(coder: NSCoder) { nil }

        @objc private func handle(_ gesture: UIGestureRecognizer) {
            guard bounds.width > 0, [.began, .changed, .ended].contains(gesture.state) else { return }
            moved(gesture.location(in: self).x / bounds.width)
        }

        /// iOS asks the view under the finger about the page's gestures too:
        /// only the slide has to head sideways, or the page wouldn't scroll.
        override func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
            guard let slide, gesture === slide else { return super.gestureRecognizerShouldBegin(gesture) }
            let speed = slide.velocity(in: self)
            return abs(speed.x) > abs(speed.y)
        }
    }

    func makeUIView(context: Context) -> Surface { Surface() }
    func updateUIView(_ view: Surface, context: Context) { view.moved = moved }
}
