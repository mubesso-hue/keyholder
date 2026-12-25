import DeviceActivity
import SwiftUI

/// Draws the whole phone's screen time inside the statistics page. iOS runs it
/// in a sandbox of its own: it can't reach the network or pass a number back
/// to the app, so it only adds up and draws. Nothing here is about the lock.
@main
struct ReportExtension: DeviceActivityReportExtension {
    var body: some DeviceActivityReportScene {
        ScreenTimeScene(span: .day)
        ScreenTimeScene(span: .week)
        ScreenTimeScene(span: .month)
    }
}

struct ScreenTimeScene: DeviceActivityReportScene {
    struct Configuration {
        let period: StatsPeriod?
        let figures: ScreenTimeFigures
        let now: Date
    }

    let span: StatsSpan

    var context: DeviceActivityReport.Context { ScreenTimeReport.context(span) }

    var content: (Configuration) -> ReportPage { { ReportPage(configuration: $0) } }

    func makeConfiguration(representing data: DeviceActivityResults<DeviceActivityData>) async -> Configuration {
        let now = Date()
        var period: StatsPeriod?
        var pieces: [ScreenTimeFigures.Piece] = []
        for await device in data {
            period = ScreenTimeReport.period(span, from: device.segmentInterval)
            for await segment in device.activitySegments where segment.totalActivityDuration > 0 {
                pieces.append(.init(interval: segment.dateInterval, seconds: segment.totalActivityDuration))
            }
        }
        return Configuration(period: period, figures: period.map { ScreenTimeFigures.make(pieces, period: $0, now: now) } ?? .none, now: now)
    }
}

struct ReportPage: View {
    let configuration: ScreenTimeScene.Configuration

    var body: some View {
        ScreenTimeStory(period: configuration.period, figures: configuration.figures, now: configuration.now)
            // The card it sits in is the app's; this is another process's window on it.
            .background(Theme.panel)
            .environment(\.colorScheme, .dark)
    }
}
