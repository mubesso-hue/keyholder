import SwiftUI
import WidgetKit

/// Keyholder's widgets: whether the apps are locked and for how long they can
/// still be used, and the streak on its own for those who follow it.
@main
struct KeyholderWidgets: WidgetBundle {
    var body: some Widget {
        TimeWidget()
        StreakWidget()
    }
}

/// How far ahead a widget is given its pictures, and when iOS asks again.
private enum Ahead {
    static let span: TimeInterval = 12 * 3_600
    static let skyStep: TimeInterval = 15 * 60

    /// The moments to draw: now, each change of the words, and in between a
    /// new sky every quarter of an hour while the sky is changing.
    static func dates(from start: Date, changes: [Date]) -> [Date] {
        var dates = [start] + changes
        var last = SkySettings.look(at: start)
        var at = start.addingTimeInterval(skyStep)
        while at <= start.addingTimeInterval(span) {
            // Not within five minutes of another picture: that one has the sky of its own time.
            if !changes.contains(where: { abs($0.timeIntervalSince(at)) < 300 }) {
                let look = SkySettings.look(at: at)
                if look != last {
                    dates.append(at)
                    last = look
                }
            }
            at = at.addingTimeInterval(skyStep)
        }
        return dates.sorted()
    }
}

// MARK: - Time left

struct TimeEntry: TimelineEntry {
    let date: Date
    let status: LockStatus
    let holder: String?

    /// For the widget gallery, on a phone with nothing to show yet.
    static func sample(_ date: Date) -> TimeEntry {
        TimeEntry(date: date, status: .allowance(left: 30, of: 45), holder: "Sam")
    }
}

struct TimeProvider: TimelineProvider {
    func placeholder(in context: Context) -> TimeEntry { .sample(Date()) }

    func getSnapshot(in context: Context, completion: @escaping (TimeEntry) -> Void) {
        let now = Date()
        let facts = SharedStore.lockFacts(now: now)
        completion(context.isPreview && !facts.locked
                   ? .sample(now)
                   : TimeEntry(date: now, status: facts.status(at: now), holder: facts.holder))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<TimeEntry>) -> Void) {
        SharedStore.noteWidgetSeen(.time)
        let now = Date()
        let facts = SharedStore.lockFacts(now: now)
        let end = now.addingTimeInterval(Ahead.span)
        let entries = Ahead.dates(from: now, changes: facts.changes(from: now, to: end)).map { date in
            // Judged just after the moment, so 17:00 is already past the focus time that ends then.
            TimeEntry(date: date, status: facts.status(at: date.addingTimeInterval(0.1)), holder: facts.holder)
        }
        completion(Timeline(entries: entries, policy: .after(end)))
    }
}

struct TimeWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetKind.time.rawValue, provider: TimeProvider()) { entry in
            TimeWidgetView(entry: entry)
        }
        .configurationDisplayName("Time left")
        .description("Whether your apps are locked, and how long you can still use them.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryInline, .accessoryRectangular, .accessoryCircular])
        .contentMarginsDisabled()
    }
}

private struct TimeWidgetView: View {
    let entry: TimeEntry
    @Environment(\.widgetFamily) private var family
    @Environment(\.widgetRenderingMode) private var renderingMode

    var body: some View {
        switch family {
        case .accessoryInline:
            inline.containerBackground(for: .widget) { Color.clear }
        case .accessoryRectangular:
            TimeWidgetRectangle(status: entry.status, holder: entry.holder, date: entry.date)
                .containerBackground(for: .widget) { Color.clear }
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                TimeWidgetCircle(status: entry.status, holder: entry.holder, date: entry.date)
            }
            .containerBackground(for: .widget) { Color.clear }
        default:
            let look = SkySettings.look(at: entry.date)
            TimeWidgetHome(status: entry.status, holder: entry.holder, date: entry.date,
                           look: renderingMode == .fullColor ? look : .night,
                           wide: family == .systemMedium, fullColor: renderingMode == .fullColor)
                .containerBackground(for: .widget) { WidgetScene(look: look, wide: family == .systemMedium) }
        }
    }

    /// The line above the clock: "Allowance 30 min". Text and a picture only.
    private var inline: some View {
        let words = TimeWords(entry.status, holder: entry.holder, at: entry.date)
        return Label {
            switch entry.status {
            case .notLocked, .locked: Text(words.title)
            case .focus: Text(verbatim: "\(words.title) \(words.detail)")
            case .allowance, .given, .clock: Text(verbatim: "\(words.title) \(words.headline)")
            }
        } icon: {
            Image(uiImage: words.lock.image(scale: 2))
        }
    }
}

// MARK: - Streak

struct StreakEntry: TimelineEntry {
    let date: Date
    let status: StreakStatus

    static func sample(_ date: Date) -> StreakEntry {
        StreakEntry(date: date, status: .running(seconds: (12 * 24 + 13) * 3_600, record: (24 * 24 + 6) * 3_600))
    }
}

struct StreakProvider: TimelineProvider {
    func placeholder(in context: Context) -> StreakEntry { .sample(Date()) }

    func getSnapshot(in context: Context, completion: @escaping (StreakEntry) -> Void) {
        let now = Date()
        let streak = SharedStore.streak
        completion(context.isPreview && streak?.isRunning != true
                   ? .sample(now)
                   : StreakEntry(date: now, status: .at(SharedStore.trustedNow, streak: streak)))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<StreakEntry>) -> Void) {
        SharedStore.noteWidgetSeen(.streak)
        let now = Date()
        // The streak is kept in the server's time; the pictures in the phone's.
        let shift = SharedStore.lockFacts(now: now).shift
        let streak = SharedStore.streak
        let end = now.addingTimeInterval(Ahead.span)
        let changes = StreakStatus.changes(from: now.addingTimeInterval(shift), to: end.addingTimeInterval(shift),
                                           streak: streak).map { $0.addingTimeInterval(-shift) }
        let entries = Ahead.dates(from: now, changes: changes).map { date in
            StreakEntry(date: date, status: .at(date.addingTimeInterval(shift), streak: streak))
        }
        completion(Timeline(entries: entries, policy: .after(end)))
    }
}

struct StreakWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetKind.streak.rawValue, provider: StreakProvider()) { entry in
            StreakWidgetView(entry: entry)
        }
        .configurationDisplayName("Streak")
        .description("How long you've been locked, and your record.")
        .supportedFamilies([.systemSmall, .systemMedium])
        .contentMarginsDisabled()
    }
}

private struct StreakWidgetView: View {
    let entry: StreakEntry
    @Environment(\.widgetFamily) private var family
    @Environment(\.widgetRenderingMode) private var renderingMode

    var body: some View {
        let look = SkySettings.look(at: entry.date)
        StreakWidgetHome(status: entry.status, look: renderingMode == .fullColor ? look : .night)
            .containerBackground(for: .widget) {
                WidgetScene(look: look, wide: family == .systemMedium, bearOnRight: family == .systemSmall)
            }
    }
}
