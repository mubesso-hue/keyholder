import Foundation
import WidgetKit

/// Tells iOS when a widget has something new to say. In the app, the monitor
/// and the shield's buttons; each calls it last, once the lock itself is done.
enum WidgetRefresh {
    /// Something may have changed. Draws again only what did.
    /// - Parameter sparingly: from the background count, which mustn't use up
    ///   the widgets' redraws for the day, and which skips widgets nobody has.
    static func check(sparingly: Bool = false, now: Date = Date()) {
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
