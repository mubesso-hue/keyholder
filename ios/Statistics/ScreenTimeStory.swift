import SwiftUI

/// The whole phone's screen time, drawn by the report extension. iOS keeps
/// the numbers in there: the app gives it a place on the page, never sees them.
struct ScreenTimeStory: View {
    let period: StatsPeriod?
    let figures: ScreenTimeFigures
    let now: Date
    /// Only measured, never seen.
    var longest = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let period, let total = figures.total {
                StatsTotal(minutes: total, comparison: figures.compared.map {
                    StatsWords.comparison($0.current, with: $0.reference, period: period, atThisPoint: $0.atThisPoint)
                })
                if let sense {
                    Rectangle().fill(Theme.divider).frame(height: 1).padding(.top, 14).padding(.bottom, 8)
                    SenseText(sense: sense)
                }
                switch period.span {
                case .day: EmptyView()
                case .week: WeekHours(period: period, days: figures.days, now: now).padding(.top, 16)
                case .month: MonthInDays(period: period, minutes: total, now: now).padding(.top, 16)
                }
            } else {
                Text("iOS has no numbers for these days.")
                    .font(Theme.label)
                    .foregroundStyle(Theme.muted)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var sense: ScreenTimeSense? {
        guard let period else { return nil }
        return longest ? ScreenTimeSense.longest(period, now: now) : ScreenTimeSense.make(figures, period: period, now: now)
    }

    /// The longest it can get for a period, in this language and text size.
    /// Another process draws the real one, so the page can't measure that:
    /// it makes room for this instead.
    static func longest(_ period: StatsPeriod, now: Date) -> ScreenTimeStory {
        let days = period.days().map { _ -> Int? in 645 }
        return ScreenTimeStory(period: period, figures: ScreenTimeFigures(
            total: 5_935, compared: (0, period.span == .month ? 1_255 : 655, period.contains(now)), days: days), now: now, longest: true)
    }
}

/// A strip's pages side by side, each as wide as the card they show in.
struct ScreenTimePages: View {
    struct Page {
        let period: StatsPeriod?
        let figures: ScreenTimeFigures
    }

    let pages: [Page]
    let now: Date

    /// Without a strip (iOS sent nothing), every page says so.
    static func make(_ strip: ScreenTimeStrip?, span: StatsSpan, pieces: [ScreenTimeFigures.Piece], now: Date) -> [Page] {
        guard let strip else { return Array(repeating: Page(period: nil, figures: .none), count: ScreenTimeStrip.count(span)) }
        return strip.pages.map { Page(period: $0, figures: .make(pieces, period: $0, now: now)) }
    }

    var body: some View {
        GeometryReader { room in
            HStack(alignment: .top, spacing: 0) {
                ForEach(Array(pages.enumerated()), id: \.offset) { _, page in
                    ScreenTimeStory(period: page.period, figures: page.figures, now: now)
                        .frame(width: room.size.width / CGFloat(max(pages.count, 1)), height: room.size.height, alignment: .topLeading)
                        .clipped()
                        // Which one it is, for someone who can't see the others are out of the way.
                        .accessibilityElement(children: .contain)
                        .accessibilityLabel(Text(verbatim: page.period.map { StatsWords.title($0, now: now, calendar: StatsPeriod.calendar) } ?? ""))
                }
            }
        }
    }
}

extension ScreenTimeSense {
    /// The most that can be said about a period at this point, so the page
    /// leaves no empty room on a Monday, when there's nothing to say yet.
    static func longest(_ period: StatsPeriod, now: Date) -> ScreenTimeSense? {
        let calendar = StatsPeriod.calendar
        let today = calendar.startOfDay(for: now)
        guard period.span != .day, period.start < today else { return nil }
        // Short words are drawn at full size, which takes the most room.
        return ScreenTimeSense(headline: .days(3, almost: false),
                               support: .share(Share(part: 2, of: 3, closeness: .moreThan)), soFar: period.contains(now))
    }
}

/// "That's 3 whole days, day and night." and a line of support under it.
private struct SenseText: View {
    let sense: ScreenTimeSense

    private static let size: CGFloat = 32

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ViewThatFits(in: .horizontal) {
                headline(Self.size)
                headline(Self.size * 0.86)
                headline(Self.size * 0.74)
                headline(Self.size * 0.62)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: TitleWord.plain(StatsWords.headline(sense))))
            if let support = sense.support {
                line(support)
                    .font(Theme.label)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .foregroundStyle(Theme.text)
    }

    private func headline(_ size: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: -size * 0.16) {
            ForEach(Array(TitleWord.lines(of: StatsWords.headline(sense)).enumerated()), id: \.offset) { _, words in
                TitleLine(words: words, size: size)
            }
        }
        .fixedSize()
    }

    private func line(_ support: ScreenTimeSense.Support) -> Text {
        switch support {
        case .share(let share): Text(verbatim: StatsWords.sentence(share))
        case .almostOneDay: Text("Almost 1 whole day in total.")
        case .pace(let days):
            Text("At this pace, \(Text("\(days) whole days a year").font(Theme.sans(14, .semibold))).")
        }
    }
}

/// A week as 168 squares, one an hour: asleep, awake, and on the phone. They
/// show how much, not when: each day fills from its first hour awake.
private struct WeekHours: View {
    let period: StatsPeriod
    let days: [Int?]
    let now: Date

    private static let awake = Color(hex: 0x59629B)
    private static let asleep = Color(hex: 0x232846)
    private static let gap: CGFloat = 2

    var body: some View {
        let calendar = StatsPeriod.calendar
        let starts = period.days(calendar: calendar)
        let letters = StatsWords.weekdayLetters(calendar: calendar)
        VStack(alignment: .leading, spacing: 12) {
            VStack(spacing: 3) {
                ForEach(Array(starts.enumerated()), id: \.offset) { index, start in
                    row(start, letter: letters[index], minutes: index < days.count ? days[index] : nil,
                        isToday: calendar.isDate(start, inSameDayAs: now))
                }
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 14) { legend }
                VStack(alignment: .leading, spacing: 6) { legend }
            }
            .accessibilityHidden(true)
        }
    }

    private func row(_ start: Date, letter: String, minutes: Int?, isToday: Bool) -> some View {
        HStack(spacing: 4) {
            Text(letter)
                .font(Theme.sans(12, isToday ? .bold : .regular))
                .foregroundStyle(isToday ? Theme.text : Theme.muted)
                .frame(width: Theme.scaled(14), alignment: .leading)
            squares(minutes ?? 0)
                .opacity(minutes == nil ? 0.4 : 1)
            Text(minutes.map(StatsWords.short) ?? "")
                .font(Theme.sans(12))
                .monospacedDigit()
                .foregroundStyle(Theme.muted)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(width: Theme.scaled(40), alignment: .trailing)
        }
        .frame(minHeight: Theme.scaled(17))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "\(start.formatted(.dateTime.weekday(.wide))), \(StatsWords.length(minutes ?? 0))"))
        .accessibilityHidden(minutes == nil)
    }

    private func squares(_ minutes: Int) -> some View {
        Canvas { context, size in
            let side = (size.width - Self.gap * 23) / 24
            let night = ScreenTimeSense.sleep / 60
            for hour in 0..<24 {
                let square = CGRect(x: CGFloat(hour) * (side + Self.gap), y: (size.height - side) / 2, width: side, height: side)
                let shape = Path(roundedRect: square, cornerRadius: 1.5)
                context.fill(shape, with: .color(hour < night ? Self.asleep : Self.awake))
                // More than sixteen hours goes back into the night.
                let before = hour < night ? 24 - night + (night - 1 - hour) : hour - night
                let part = min(max(CGFloat(minutes) / 60 - CGFloat(before), 0), 1)
                guard part > 0 else { continue }
                var lit = context
                lit.clip(to: Path(CGRect(x: hour < night ? square.maxX - side * part : square.minX, y: square.minY,
                                         width: side * part, height: side)))
                lit.fill(shape, with: .color(Theme.accent))
            }
        }
        .aspectRatio(24, contentMode: .fit)
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder private var legend: some View {
        LegendEntry(color: Theme.accent, text: String(localized: "On your iPhone"))
        LegendEntry(color: Self.awake, text: String(localized: "Awake"))
        LegendEntry(color: Self.asleep, text: String(localized: "Sleep, 8 h"))
    }
}

/// The month's calendar with its screen time put end to end from the first:
/// 78 hours fill three days and a bit of the fourth.
private struct MonthInDays: View {
    let period: StatsPeriod
    let minutes: Int
    let now: Date

    private static let empty = Color(hex: 0x3B4272)

    var body: some View {
        let calendar = StatsPeriod.calendar
        let days = period.days(calendar: calendar)
        let blanks = (calendar.component(.weekday, from: period.start) + 5) % 7
        let weeks = (blanks + days.count + 6) / 7
        VStack(alignment: .leading, spacing: 10) {
            VStack(spacing: 5) {
                HStack(spacing: 5) {
                    ForEach(Array(StatsWords.weekdayLetters(calendar: calendar).enumerated()), id: \.offset) { _, letter in
                        Text(letter).font(Theme.sans(12)).foregroundStyle(Theme.muted).frame(maxWidth: .infinity)
                    }
                }
                ForEach(0..<weeks, id: \.self) { week in
                    HStack(spacing: 5) {
                        ForEach(0..<7, id: \.self) { column in
                            let day = week * 7 + column - blanks
                            if days.indices.contains(day) {
                                cell(day, toCome: days[day] > now)
                            } else {
                                Color.clear.frame(maxWidth: .infinity).frame(height: 1)
                            }
                        }
                    }
                }
            }
            .accessibilityHidden(true)
            Text("Your screen time, put end to end from the start of the month.")
                .font(Theme.small)
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
                // The sentence above it says it better.
                .accessibilityHidden(true)
        }
    }

    private func cell(_ day: Int, toCome: Bool) -> some View {
        let part = min(max(CGFloat(minutes) / 1440 - CGFloat(day), 0), 1)
        return Text(verbatim: "\(day + 1)")
            .font(Theme.sans(13, part >= 0.6 ? .medium : .regular))
            .foregroundStyle(part >= 0.6 ? Theme.night : part > 0.35 ? Theme.text : Theme.muted)
            .frame(maxWidth: .infinity, minHeight: 30)
            .background {
                GeometryReader { room in
                    ZStack(alignment: .leading) {
                        Self.empty
                        Theme.accent.frame(width: room.size.width * part)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .opacity(toCome && part == 0 ? 0.45 : 1)
    }
}
