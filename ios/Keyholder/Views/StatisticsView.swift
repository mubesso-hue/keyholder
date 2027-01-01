import DeviceActivity
import SwiftUI

/// "Your time": what was used in the blocked apps, what was asked for, and the
/// whole phone's screen time, by day, week or month. Only for the person
/// whose phone it is. It says "less" or "more than last week" and leaves it at
/// that: no scores, no red.
struct StatisticsView: View {
    @EnvironmentObject private var state: AppState

    @State private var span: StatsSpan = .week
    /// The day the arrows have gone to; nil is today.
    @State private var day: Date?
    @State private var history: UsageHistory?
    /// How far back `history` goes.
    @State private var since: Date?
    /// The refresh it was read after.
    @State private var loadedAt: Date?
    @State private var failed = false

    private let calendar = StatsPeriod.calendar
    private var now: Date { state.serverNow }
    private var period: StatsPeriod { StatsPeriod(span, containing: day ?? now, calendar: calendar) }
    private var isCurrent: Bool { period.contains(now) }
    private var keyholder: Profile? { state.snapshot?.keyholder?.profile }

    /// The month before the one shown, so the arrows rarely wait.
    private var wanted: Date {
        let start = min(period.reference(calendar: calendar).start, since ?? .distantFuture)
        return StatsPeriod(.month, containing: start.addingTimeInterval(-86_400), calendar: calendar).start
    }

    private struct Load: Hashable {
        let needs: Date
        let at: Date?
    }

    var body: some View {
        NightPage {
            TitleText(String(localized: "Your *time*"))
                .padding(.top, 8)

            VStack(alignment: .leading, spacing: 16) {
                VStack(spacing: 8) {
                    spans
                    dates
                }
                if let history, covers(period) {
                    cards(history)
                } else if failed {
                    Text("Couldn't load your statistics. Pull down to try again.")
                        .font(Theme.label)
                        .foregroundStyle(.skyMuted)
                        .fixedSize(horizontal: false, vertical: true)
                        .panel()
                } else {
                    ProgressView().tint(Theme.muted).frame(maxWidth: .infinity).padding(.vertical, 40).panel()
                }
                ScreenTimeCard(period: period, now: now)
                if isCurrent, span != .day, let streak = state.snapshot?.streak, streak.bestSeconds > 0 || streak.isRunning {
                    streakCard(streak)
                }
            }
            .padding(.top, 20)
            .padding(.bottom, NightSky.groundHeight)
        }
        // Again when the page goes further back, and with each refresh.
        .task(id: Load(needs: period.reference(calendar: calendar).start, at: state.snapshot?.serverTime)) { await load() }
    }

    private func covers(_ period: StatsPeriod) -> Bool {
        since.map { $0 <= period.reference(calendar: calendar).start } ?? false
    }

    private func load() async {
        let refresh = state.snapshot?.serverTime
        if covers(period), refresh == loadedAt { return }
        let from = covers(period) ? since ?? wanted : wanted
        do {
            let read = try await state.usageHistory(since: from)
            guard !Task.isCancelled else { return }
            history = read
            since = from
            loadedAt = refresh
            failed = false
        } catch {
            if !error.isCancellation { failed = true }
        }
    }

    // MARK: Which days

    private var spans: some View {
        HStack(spacing: 0) {
            ForEach(StatsSpan.allCases, id: \.self) { one in
                Button {
                    span = one
                } label: {
                    Text(name(one))
                        .font(Theme.sans(15, .medium))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .foregroundStyle(span == one ? Theme.night : Theme.muted)
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .background {
                            if span == one {
                                RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Theme.accent)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(span == one ? [.isSelected] : [])
            }
        }
        .padding(4)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.panel))
    }

    private func name(_ span: StatsSpan) -> String {
        switch span {
        case .day: String(localized: "Day")
        case .week: String(localized: "Week")
        case .month: String(localized: "Month")
        }
    }

    private var dates: some View {
        HStack(spacing: 0) {
            arrow("chevron.left", label: String(localized: "Earlier"), side: .leading, enabled: period.start > earliest) {
                day = period.previous(calendar: calendar).start
            }
            Text(StatsWords.title(period, now: now, calendar: calendar))
                .font(Theme.sans(15, .medium))
                .foregroundStyle(.skyText)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity)
            arrow("chevron.right", label: String(localized: "Later"), side: .trailing, enabled: !isCurrent) {
                let next = period.next(calendar: calendar)
                day = next.contains(now) ? nil : next.start
            }
        }
        .followsSky()
    }

    private func arrow(_ symbol: String, label: String, side: Alignment, enabled: Bool,
                       action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.skyText)
                .opacity(enabled ? 1 : 0.3)
                .padding(.horizontal, 4)
                .frame(width: 44, height: 44, alignment: side)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(label)
    }

    /// Nothing happened before the account was made.
    private var earliest: Date {
        state.snapshot?.me.createdAt ?? calendar.date(byAdding: .year, value: -1, to: now) ?? now
    }

    private func open(_ date: Date) {
        day = calendar.isDate(date, inSameDayAs: now) ? nil : date
        span = .day
    }

    // MARK: Cards

    @ViewBuilder
    private func cards(_ history: UsageHistory) -> some View {
        let days = history.days(of: period, now: now, calendar: calendar)
        usedCard(history, days: days)
        if span == .day {
            let moments = history.moments(on: period, calendar: calendar)
            if !moments.isEmpty { list(moments) }
        } else {
            if span == .week, days.contains(where: { $0.total > 0 }) { partsCard(history) }
            askedCard(history.asked(in: period))
        }
    }

    private func partsCard(_ history: UsageHistory) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            cardTitle(String(localized: "When in the day"))
            WeekParts(days: period.days(calendar: calendar).map {
                .init(start: $0, minutes: $0 > now ? nil : history.parts(of: StatsPeriod(.day, containing: $0, calendar: calendar), now: now, calendar: calendar))
            }, letters: StatsWords.weekdayLetters(calendar: calendar))
            // Another week starts again from its fullest square.
            .id(period)
        }
        .panel(padding: 18)
    }

    private func usedCard(_ history: UsageHistory, days: [UsageHistory.Day]) -> some View {
        let allowance = days.reduce(0) { $0 + $1.allowance }
        let given = days.reduce(0) { $0 + $1.given }
        let anything = days.contains(where: \.locked) || allowance + given > 0
        return VStack(alignment: .leading, spacing: 0) {
            cardTitle(String(localized: "In your blocked apps"))
            if anything {
                StatsTotal(minutes: allowance + given,
                           comparison: history.compared(period, now: now, calendar: calendar).map {
                               StatsWords.comparison($0.current, with: $0.reference, period: period,
                                                     atThisPoint: $0.atThisPoint, calendar: calendar)
                           })
                switch span {
                case .day:
                    if allowance + given > 0 {
                        DayHours(hours: history.hours(of: period, now: now, calendar: calendar), givenBy: givenBy(history))
                            .id(period)
                            .padding(.top, 16)
                        legend(history, allowance: allowance, given: given).padding(.top, 12)
                    }
                case .week:
                    WeekBars(days: bars(days, history), colors: [Theme.allowance, Theme.givenChart], open: open)
                        .padding(.top, 14)
                    legend(history).padding(.top, 14)
                case .month:
                    MonthGrid(period: period, days: days, now: now, calendar: calendar, open: open)
                        .padding(.top, 16)
                }
                if history.missesAllowance(days, calendar: calendar) {
                    Text(allowanceNote(history))
                        .font(Theme.small)
                        .foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 12)
                }
            } else {
                Text("You weren't locked then.")
                    .font(Theme.body)
                    .foregroundStyle(Theme.text)
                    .padding(.top, 2)
            }
        }
        .panel(padding: 18)
    }

    private func allowanceNote(_ history: UsageHistory) -> String {
        guard let since = history.allowanceSince?.split(separator: "-").compactMap({ Int($0) }), since.count == 3,
              let date = calendar.date(from: DateComponents(year: since[0], month: since[1], day: since[2])) else {
            return String(localized: "Your allowance isn't counted here yet.")
        }
        return String(localized: "Your allowance is counted here from \(date.formatted(.dateTime.day().month(.wide))).")
    }

    private func bars(_ days: [UsageHistory.Day], _ history: UsageHistory) -> [WeekBars.Day] {
        zip(period.days(calendar: calendar), StatsWords.weekdayLetters(calendar: calendar)).map { start, letter in
            let one = days.first { $0.start == start }
            var spoken = "\(start.formatted(.dateTime.weekday(.wide))), \(StatsWords.length(one?.total ?? 0))"
            if let one, one.given > 0 {
                spoken += ". \(String(localized: "Allowance")) \(StatsWords.length(one.allowance)), \(givenBy(history)) \(StatsWords.length(one.given))"
            }
            return WeekBars.Day(id: start, letter: letter, parts: one.map { [$0.allowance, $0.given] },
                                isToday: calendar.isDate(start, inSameDayAs: now), spoken: spoken)
        }
    }

    /// "Given by Sam", unless someone else held the key for some of it.
    private func givenBy(_ history: UsageHistory) -> String {
        guard let keyholder, history.givers(in: period).subtracting([keyholder.id]).isEmpty else {
            return String(localized: "Given time")
        }
        return String(localized: "Given by \(keyholder.displayName)")
    }

    private func legend(_ history: UsageHistory, allowance: Int? = nil, given: Int? = nil) -> some View {
        func words(_ name: String, _ minutes: Int?) -> String {
            minutes.map { "\(name) \(StatsWords.length($0))" } ?? name
        }
        let entries = Group {
            LegendEntry(color: Theme.allowance, text: words(String(localized: "Allowance"), allowance))
            LegendEntry(color: Theme.givenChart, text: words(givenBy(history), given))
        }
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) { entries }
            VStack(alignment: .leading, spacing: 6) { entries }
        }
        // In a week the bars are read out one by one, with these words.
        .accessibilityHidden(allowance == nil)
    }

    private func askedCard(_ count: UsageHistory.Asked) -> some View {
        HStack(alignment: .top, spacing: 8) {
            figure("\(count.asked)", String(localized: "asked"))
            Spacer(minLength: 0)
            figure("\(count.yes)", String(localized: "yes"))
            Spacer(minLength: 0)
            figure(StatsWords.length(count.given), String(localized: "time given"))
        }
        .panel(padding: 18)
    }

    private func streakCard(_ streak: StreakState) -> some View {
        let current = streak.currentSeconds(at: now)
        return HStack(alignment: .top, spacing: 8) {
            figure(StreakState.format(current), String(localized: "streak"))
                .frame(maxWidth: .infinity, alignment: .leading)
            figure(StreakState.format(max(current, streak.bestSeconds)), String(localized: "record"))
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .panel(padding: 18)
    }

    private func figure(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(Theme.sans(20, .medium)).foregroundStyle(Theme.text).lineLimit(1).minimumScaleFactor(0.7)
            Text(label).font(Theme.small).foregroundStyle(Theme.muted).lineLimit(1).minimumScaleFactor(0.7)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: A day's list

    private func list(_ moments: [UsageHistory.Moment]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(moments.enumerated()), id: \.offset) { index, moment in
                if index > 0 { RowDivider().padding(.horizontal, 18) }
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title(moment)).font(Theme.body).foregroundStyle(Theme.text)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(moment.at.shortTime).font(Theme.small).foregroundStyle(Theme.muted)
                    }
                    // What was asked stays on one line; a long name wraps.
                    .layoutPriority(1)
                    Spacer(minLength: 8)
                    Text(outcome(moment))
                        .font(Theme.label)
                        .foregroundStyle(Theme.muted)
                        .multilineTextAlignment(.trailing)
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, 12)
                .padding(.horizontal, 18)
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.vertical, 4)
        .panel(padding: 0)
    }

    private func title(_ moment: UsageHistory.Moment) -> String {
        switch moment {
        case .allowanceUsedUp: String(localized: "Allowance used up")
        case .ask(let ask) where ask.isGift: String(localized: "Time you didn't ask for")
        case .ask(let ask):
            ask.asked.map { String(localized: "Asked for \(StatsWords.length($0))") } ?? String(localized: "Asked for time")
        }
    }

    private func outcome(_ moment: UsageHistory.Moment) -> String {
        guard case .ask(let ask) = moment else {
            if case .allowanceUsedUp(_, let minutes) = moment { return StatsWords.length(minutes) }
            return ""
        }
        // Someone who held the key before: their name isn't ours to look up.
        let name = ask.holderID == keyholder?.id ? keyholder?.displayName : nil
        switch ask.answer {
        case .yes:
            guard let given = ask.given.map(StatsWords.length) else { return String(localized: "Your block ended") }
            return name.map { String(localized: "\($0) gave \(given)") } ?? String(localized: "\(given) given")
        case .no: return name.map { String(localized: "\($0) said no") } ?? String(localized: "The answer was no")
        case .waiting: return String(localized: "Waiting")
        case .withdrawn: return String(localized: "Withdrawn")
        case .unanswered: return String(localized: "No answer")
        }
    }
}

private func cardTitle(_ text: String) -> some View {
    Text(text)
        .font(Theme.label)
        .foregroundStyle(Theme.muted)
        .accessibilityAddTraits(.isHeader)
        .padding(.bottom, 4)
}

// MARK: - The whole phone

/// Screen time for every app. The numbers are drawn by iOS in the report
/// extension: this page only makes room for them, and slides the report along
/// to the period shown (`ScreenTimeStrip`).
private struct ScreenTimeCard: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var screenTime: ScreenTimeController
    @Environment(\.scenePhase) private var scenePhase
    let period: StatsPeriod
    let now: Date

    /// The last strip of each kind that was shown: they stay, out of sight, so
    /// going back to days from the week doesn't wait for iOS again.
    @State private var kept: [ScreenTimeStrip] = []
    /// A new number brings up new reports.
    @State private var round = 0

    /// A build can leave the extension out while Apple's approval for it is awaited.
    private static let extensionIncluded: Bool = {
        let folder = Bundle.main.bundleURL.appendingPathComponent("Extensions/KeyholderReport.appex")
        return FileManager.default.fileExists(atPath: folder.path)
    }()

    private var isShown: Bool {
        #if DEBUG
        if state.storeShot != nil { return true }
        #endif
        return screenTime.isAuthorized && Self.extensionIncluded
    }

    private struct Slot: Hashable {
        let strip: ScreenTimeStrip
        let round: Int
    }

    var body: some View {
        if isShown {
            let strip = ScreenTimeStrip(showing: period, now: now)
            let strips = [strip] + kept.filter { $0.span != strip.span }
            VStack(alignment: .leading, spacing: 0) {
                cardTitle(String(localized: "Screen time, whole iPhone"))
                ScreenTimeStory.longest(period, now: now)
                    .fixedSize(horizontal: false, vertical: true)
                    .hidden()
                    // The report covers it when it comes.
                    .overlay { ProgressView().tint(Theme.muted) }
                    .overlay(alignment: .topLeading) {
                        ZStack(alignment: .topLeading) {
                            ForEach(strips.map { Slot(strip: $0, round: round) }, id: \.self) { slot in
                                window(on: slot.strip)
                                    .opacity(slot.strip == strip ? 1 : 0)
                                    .accessibilityHidden(slot.strip != strip)
                            }
                        }
                    }
                    .clipped()
                    .keepingTouches()
            }
            .panel(padding: 18)
            .onChange(of: strip, initial: true) { _, strip in
                kept = kept.filter { $0.span != strip.span } + [strip]
            }
            // Its numbers are old by then, and iOS can come back with it empty.
            .onChange(of: scenePhase) { old, _ in
                guard old == .background else { return }
                kept = [strip]
                round += 1
            }
        }
    }

    /// A strip, as tall as its tallest page can get, slid along to the period
    /// shown. Its size never changes, so nothing has to be drawn again.
    private func window(on strip: ScreenTimeStrip) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(strip.pages, id: \.self) { page in
                ScreenTimeStory.longest(page, now: now).fixedSize(horizontal: false, vertical: true)
            }
        }
        .hidden()
        .overlay {
            GeometryReader { room in
                report(strip)
                    .frame(width: room.size.width * CGFloat(strip.pages.count), height: room.size.height)
                    .offset(x: -room.size.width * CGFloat(strip.pages.firstIndex(of: period) ?? 0))
            }
        }
    }

    @ViewBuilder private func report(_ strip: ScreenTimeStrip) -> some View {
        #if DEBUG
        if PageCheck.report {
            OtherProcess()
        } else if state.storeShot != nil {
            ScreenTimePages(pages: ScreenTimePages.make(strip, span: strip.span, pieces: StoreShot.screenTime(now: now), now: now), now: now)
                .background(Theme.panel)
        } else {
            DeviceActivityReport(ScreenTimeReport.context(strip.span), filter: ScreenTimeReport.filter(strip))
        }
        #else
        DeviceActivityReport(ScreenTimeReport.context(strip.span), filter: ScreenTimeReport.filter(strip))
        #endif
    }
}

/// Lies over the report and keeps its touches in the app. iOS hands a finger
/// on the report to the process that draws it, and the page under it then
/// neither scrolls nor goes back on a swipe. The report has nothing to tap.
private struct KeepsTouches: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        // iOS looks through a layer with nothing drawn on it: this is the
        // card's own colour, too faint to see.
        view.backgroundColor = UIColor(Theme.panel).withAlphaComponent(0.02)
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {}
}

private extension View {
    @ViewBuilder func keepingTouches() -> some View {
        #if DEBUG
        if PageCheck.bareReport { self } else { covered }
        #else
        covered
        #endif
    }

    /// To the edges of the screen: the report goes on under them, unseen.
    private var covered: some View {
        allowsHitTesting(false).overlay { KeepsTouches().padding(.horizontal, -42).accessibilityHidden(true) }
    }
}

// MARK: - Charts

/// A month as a calendar: green for a day with little use, then light green,
/// yellow and red.
private struct MonthGrid: View {
    let period: StatsPeriod
    let days: [UsageHistory.Day]
    let now: Date
    let calendar: Calendar
    let open: (Date) -> Void

    /// Picked to be as far from each other as they can be, also for eyes that
    /// don't tell red from green, with the day's number readable on each.
    private static let steps: [(upTo: Int, color: Color)] = [
        (30, Color(hex: 0x45A780)), (60, Color(hex: 0x95CB54)), (90, Color(hex: 0xFADC7D)), (.max, Color(hex: 0xF75D57)),
    ]

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 5), count: 7)

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            LazyVGrid(columns: columns, spacing: 5) {
                ForEach(Array(StatsWords.weekdayLetters(calendar: calendar).enumerated()), id: \.offset) { _, letter in
                    Text(letter).font(Theme.sans(12)).foregroundStyle(Theme.muted).accessibilityHidden(true)
                }
                ForEach(0..<blanks, id: \.self) { _ in Color.clear.frame(height: 1).accessibilityHidden(true) }
                ForEach(period.days(calendar: calendar), id: \.self) { cell($0) }
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { legend }
                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                    GridRow { entry(0); entry(1) }
                    GridRow { entry(2); entry(3) }
                }
            }
            .accessibilityHidden(true)
        }
    }

    /// The days of the week before the first of the month.
    private var blanks: Int { (calendar.component(.weekday, from: period.start) + 5) % 7 }

    @ViewBuilder
    private func cell(_ start: Date) -> some View {
        let number = "\(calendar.component(.day, from: start))"
        let day = days.first { $0.start == start }
        if let day, day.locked || day.total > 0 {
            let step = Self.steps.first { day.total <= $0.upTo } ?? Self.steps[0]
            Button { open(start) } label: {
                Text(number)
                    .font(Theme.sans(13, .medium))
                    .foregroundStyle(Theme.night)
                    .frame(maxWidth: .infinity, minHeight: 34)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(step.color))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(verbatim: "\(start.formatted(.dateTime.weekday(.wide).day().month(.wide))), \(StatsWords.length(day.total))"))
        } else {
            Text(number)
                .font(Theme.sans(13))
                .foregroundStyle(day == nil ? Theme.disabled : Theme.muted)
                .frame(maxWidth: .infinity, minHeight: 34)
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder private var legend: some View {
        ForEach(0..<4, id: \.self) { entry($0) }
    }

    private func entry(_ step: Int) -> some View {
        let words = switch step {
        case 0: String(localized: "30 min or less")
        case 1: String(localized: "to 1 h")
        case 2: String(localized: "to 1 h 30")
        default: String(localized: "more")
        }
        return LegendEntry(color: Self.steps[step].color, text: words)
    }
}
