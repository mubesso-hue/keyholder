import Foundation
import WidgetKit
import os

/// Tells iOS when a widget has something new to say. In the app, the monitor
/// and the shield's buttons; each calls it last, once the lock itself is done.
enum WidgetRefresh {
    /// Something may have changed. Draws again only what did.
    static func check(now: Date = Date()) { check(sparingly: false, now: now) }

    /// From the monitor, which counts minutes while blocked apps are used. It
    /// mustn't use up the widgets' redraws for the day, and iOS stops it above
    /// a few megabytes: with little left, the widgets wait. The least ever
    /// left is kept, to read in Account on a real phone.
    static func checkFromMonitor(now: Date = Date()) {
        let free = os_proc_available_memory()
        if free > 0 && free < 1_000_000 {
            SharedStore.noteMonitorMemory(free)
            return
        }
        check(sparingly: true, now: now)
        SharedStore.noteMonitorMemory(os_proc_available_memory())
    }

    private static func check(sparingly: Bool, now: Date) {
        let sky = SkySettings.widgetSky
        for kind in WidgetKind.allCases {
            if sparingly && !SharedStore.widgetInUse(kind, now: now) { continue }
            let told: WidgetTold
            switch kind {
            case .time: told = .time(SharedStore.lockFacts(now: now), sky: sky, now: now)
            case .streak: told = .streak(SharedStore.streak, sky: sky)
            }
            guard told.needsRedraw(since: SharedStore.widgetTold(kind), sparingly: sparingly) else { continue }
            SharedStore.setWidgetTold(told, kind)
            WidgetCenter.shared.reloadTimelines(ofKind: kind.rawValue)
        }
    }
}
