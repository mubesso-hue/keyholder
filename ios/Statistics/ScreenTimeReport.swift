import DeviceActivity
import SwiftUI

/// What the app asks the report extension for, and how the extension knows
/// which pages it is.
enum ScreenTimeReport {
    static func context(_ span: StatsSpan) -> DeviceActivityReport.Context {
        DeviceActivityReport.Context("statistics.\(span.rawValue)")
    }

    /// Hours, so a day or a week still going can stop at the same time of day
    /// as the one it's compared with; days for a month.
    static func filter(_ strip: ScreenTimeStrip) -> DeviceActivityFilter {
        let interval = strip.interval()
        return DeviceActivityFilter(segment: strip.span == .month ? .daily(during: interval) : .hourly(during: interval),
                                    users: .all, devices: .init([.iPhone]))
    }

    static func strip(_ span: StatsSpan, from segment: DeviceActivityFilter.SegmentInterval) -> ScreenTimeStrip? {
        switch segment {
        case .hourly(during: let during), .daily(during: let during), .weekly(during: let during):
            return ScreenTimeStrip(span, covering: during)
        @unknown default: return nil
        }
    }
}
