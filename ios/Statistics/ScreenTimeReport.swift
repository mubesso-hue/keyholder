import DeviceActivity
import SwiftUI

/// What the app asks the report extension for, and how the extension knows
/// which page it is.
enum ScreenTimeReport {
    static func context(_ span: StatsSpan) -> DeviceActivityReport.Context {
        DeviceActivityReport.Context("statistics.\(span.rawValue)")
    }

    /// The period and what it's compared with. Hours, so a day or a week still
    /// going can stop at the same time of day; days for a month.
    static func filter(_ period: StatsPeriod) -> DeviceActivityFilter {
        let interval = DateInterval(start: period.reference().start, end: period.end)
        return DeviceActivityFilter(segment: period.span == .month ? .daily(during: interval) : .hourly(during: interval),
                                    users: .all, devices: .init([.iPhone]))
    }

    /// The other way round: the period ends where the filter does.
    static func period(_ span: StatsSpan, from segment: DeviceActivityFilter.SegmentInterval) -> StatsPeriod? {
        let interval: DateInterval
        switch segment {
        case .hourly(during: let during), .daily(during: let during), .weekly(during: let during): interval = during
        @unknown default: return nil
        }
        return StatsPeriod(span, containing: interval.end.addingTimeInterval(-1))
    }
}
