import SwiftUI

/// The streak widget on the Home Screen, without its sky (`WidgetScene`).
struct StreakWidgetHome: View {
    let status: StreakStatus
    let look: SkyLook

    var body: some View {
        let ink = look.widgetInk
        let words = Self.words(status)
        WidgetWords(label: words.label, headline: words.headline, ink: ink) {
            WidgetLine(text: words.line, ink: ink)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.horizontal, 16)
        .padding(.top, 15)
        .accessibilityElement(children: .combine)
    }

    static func words(_ status: StreakStatus) -> (label: String, headline: String, line: String) {
        switch status {
        case .running(let seconds, let record):
            return (String(localized: "Streak"), StreakStatus.format(seconds),
                    String(localized: "Record \(StreakStatus.format(record))"))
        case .paused(let seconds):
            return (String(localized: "Streak"), String(localized: "Paused"),
                    String(localized: "at \(StreakStatus.format(seconds))"))
        case .over(let record) where record > 0:
            return (String(localized: "Record"), StreakStatus.format(record), String(localized: "Not locked"))
        case .over:
            return (String(localized: "Streak"), String(localized: "Not locked"), String(localized: "Lock my apps"))
        }
    }
}
