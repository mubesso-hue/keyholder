import SwiftUI

// The pieces both the app and the report extension draw: a big number with
// its comparison, and the week's bars.

extension Theme {
    /// Given time in a chart, next to the allowance's gold. The app's mint is
    /// too close to that gold to tell apart at a glance; this green isn't,
    /// for colour-blind eyes either.
    static let givenChart = Color(hex: 0x45A98A)
}

/// "3 h 35 min", and what it's compared with underneath.
struct StatsTotal: View {
    let minutes: Int
    let comparison: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(StatsWords.length(minutes))
                .font(Theme.sans(28, .medium))
                .foregroundStyle(Theme.text)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            if let comparison {
                Text(comparison)
                    .font(Theme.label)
                    .foregroundStyle(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Seven days, a bar each: the first part stands on the line, the next on it.
struct WeekBars: View {
    struct Day: Identifiable {
        let id: Date
        let letter: String
        /// Minutes, from the bottom up. Nil for a day to come.
        let parts: [Int]?
        let isToday: Bool
        /// Read out instead of the drawing.
        let spoken: String

        var total: Int { parts?.reduce(0, +) ?? 0 }
    }

    let days: [Day]
    let colors: [Color]
    var open: ((Date) -> Void)?

    static let barHeight: CGFloat = 96
    private static let width: CGFloat = 22
    private static let gap: CGFloat = 2

    private var most: Int { max(days.map(\.total).max() ?? 0, 1) }

    var body: some View {
        VStack(spacing: 6) {
            HStack(alignment: .bottom, spacing: 0) {
                ForEach(days) { day in
                    column(day)
                        .frame(maxWidth: .infinity)
                }
            }
            Rectangle().fill(Theme.divider).frame(height: 1).padding(.top, -6)
            HStack(spacing: 0) {
                ForEach(days) { day in
                    Text(day.letter)
                        .font(Theme.sans(12, day.isToday ? .bold : .regular))
                        .foregroundStyle(day.isToday ? Theme.text : Theme.muted)
                        .frame(maxWidth: .infinity)
                }
            }
            .accessibilityHidden(true)
        }
    }

    private func column(_ day: Day) -> some View {
        VStack(spacing: 4) {
            if day.total > 0 {
                Text(StatsWords.short(day.total))
                    .font(Theme.sans(12))
                    .monospacedDigit()
                    .foregroundStyle(Theme.muted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            VStack(spacing: Self.gap) {
                let parts = Array((day.parts ?? []).enumerated()).filter { $0.element > 0 }
                ForEach(parts.reversed(), id: \.offset) { index, minutes in
                    // Rounded at the top of the bar only.
                    let radius: CGFloat = index == parts.last?.offset ? 4 : 0
                    UnevenRoundedRectangle(topLeadingRadius: radius, topTrailingRadius: radius, style: .continuous)
                        .fill(colors[min(index, colors.count - 1)])
                        .frame(width: Self.width, height: max(3, Self.barHeight * CGFloat(minutes) / CGFloat(most)))
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: Self.barHeight + 24, alignment: .bottom)
        .contentShape(Rectangle())
        .onTapGesture { if day.parts != nil { open?(day.id) } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: day.spoken))
        .accessibilityAddTraits(open != nil && day.parts != nil ? .isButton : [])
        .accessibilityHidden(day.parts == nil)
    }
}

/// The whole phone's screen time, drawn by the report extension. iOS keeps
/// the numbers in there: the app gives it a place on the page, never sees them.
struct ScreenTimeStory: View {
    let period: StatsPeriod?
    let figures: ScreenTimeFigures
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let period, let total = figures.total {
                StatsTotal(minutes: total, comparison: figures.compared.map {
                    StatsWords.comparison($0.current, with: $0.reference, period: period, atThisPoint: $0.atThisPoint)
                })
                if period.span == .week {
                    Spacer(minLength: 12)
                    WeekBars(days: bars(period), colors: [Theme.accent])
                }
            } else {
                Text("iOS has no numbers for these days.")
                    .font(Theme.label)
                    .foregroundStyle(Theme.muted)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func bars(_ period: StatsPeriod) -> [WeekBars.Day] {
        let calendar = StatsPeriod.calendar
        return zip(zip(period.days(calendar: calendar), StatsWords.weekdayLetters(calendar: calendar)), figures.days).map { day, minutes in
            WeekBars.Day(id: day.0, letter: day.1, parts: minutes.map { [$0] }, isToday: calendar.isDate(day.0, inSameDayAs: now),
                         spoken: "\(day.0.formatted(.dateTime.weekday(.wide))), \(StatsWords.length(minutes ?? 0))")
        }
    }

    /// The longest it can get for a period, in this language and text size.
    /// Another process draws the real one, so the page can't measure that:
    /// it makes room for this instead.
    static func longest(_ period: StatsPeriod, now: Date) -> ScreenTimeStory {
        let days = period.days().map { _ -> Int? in 88 }
        return ScreenTimeStory(period: period, figures: ScreenTimeFigures(
            total: 5_935, compared: (0, period.span == .month ? 1_255 : 655, period.contains(now)), days: days), now: now)
    }
}
