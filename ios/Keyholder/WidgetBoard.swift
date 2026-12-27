#if DEBUG
import SwiftUI

/// The widgets in every state, at the size they have on this iPhone, for the
/// UI tests to photograph (`PagesUITests`). Debug builds only:
///
///     -WidgetBoard small | medium | states | streak | lock
///     -WidgetBoard store    the one on the App Store pictures
///
/// The same views as in the widget extension, on their own skies.
struct WidgetBoard: View {
    enum Page: String { case small, medium, states, streak, lock, store }

    static let current = UserDefaults.standard.string(forKey: "WidgetBoard").flatMap(Page.init(rawValue:))

    let page: Page
    /// 14:42, so the times read like a real afternoon.
    private let now = Calendar.current.date(bySettingHour: 14, minute: 42, second: 0, of: Date()) ?? Date()

    /// As iOS sizes them on this screen.
    private var small: CGSize {
        let side: CGFloat = UIScreen.main.bounds.width < 380 ? 148 : (UIScreen.main.bounds.width > 420 ? 170 : 158)
        return CGSize(width: side, height: side)
    }
    private var wide: CGSize {
        CGSize(width: small.width == 148 ? 321 : (small.width == 170 ? 364 : 338), height: small.height)
    }

    private func clock(_ hour: Int, _ minute: Int = 0) -> Date {
        Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: now) ?? now
    }

    var body: some View {
        VStack(spacing: 8) {
            switch page {
            case .small:
                HStack(spacing: 12) {
                    time(.allowance(left: 30, of: 45), .night)
                    time(.given(left: 20, of: 30), .midday)
                }
                HStack(spacing: 12) {
                    time(.clock(until: now.addingTimeInterval(18 * 60)), .afternoon)
                    time(.focus(until: clock(17)), .sunset)
                }
                HStack(spacing: 12) {
                    time(.locked, .dawn)
                    time(.notLocked, .morning)
                }
                HStack(spacing: 12) {
                    time(.allowance(left: 65, of: 120), .sunset)
                    time(.locked, .night, holder: "Marie-Christine")
                }
            case .medium:
                time(.allowance(left: 30, of: 45), .night, wide: true)
                time(.given(left: 20, of: 30), .midday, wide: true)
                time(.clock(until: now.addingTimeInterval(18 * 60)), .afternoon, wide: true)
                time(.focus(until: clock(17)), .sunset, wide: true)
            case .states:
                time(.locked, .dawn, wide: true)
                time(.notLocked, .morning, wide: true)
                time(.locked, .night, holder: "Marie-Christine", wide: true)
                HStack(spacing: 12) {
                    time(.given(left: 20, of: 30), .night, holder: "Marie-Christine")
                    time(.allowance(left: 155, of: 180), .sunset)
                }
            case .streak:
                HStack(spacing: 12) {
                    streak(.running(seconds: 1_083_600, record: 2_095_200), .night)
                    streak(.paused(seconds: 1_083_600), .midday)
                }
                HStack(spacing: 12) {
                    streak(.over(record: 2_095_200), .afternoon)
                    streak(.running(seconds: 50_400, record: 50_400), .sunset)
                }
                streak(.running(seconds: 1_083_600, record: 2_095_200), .morning, wide: true)
                streak(.over(record: 0), .night, wide: true)
            case .lock:
                lockScreen
            case .store:
                time(.allowance(left: 30, of: 45), .sunset)
                    .padding(.top, 100)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color(white: 0.45))
        .statusBarHidden()
    }

    private func time(_ status: LockStatus, _ phase: SkyPhase, holder: String = "Sam", wide isWide: Bool = false) -> some View {
        let look = SkyLook.held(at: phase)
        return TimeWidgetHome(status: status, holder: holder, date: now, look: look, wide: isWide)
            .background { WidgetScene(look: look, wide: isWide) }
            .frame(width: isWide ? wide.width : small.width, height: small.height)
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private func streak(_ status: StreakStatus, _ phase: SkyPhase, wide isWide: Bool = false) -> some View {
        let look = SkyLook.held(at: phase)
        return StreakWidgetHome(status: status, look: look)
            .background { WidgetScene(look: look, wide: isWide, bearOnRight: !isWide) }
            .frame(width: isWide ? wide.width : small.width, height: small.height)
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private var lockScreen: some View {
        let statuses: [LockStatus] = [.allowance(left: 30, of: 45), .given(left: 20, of: 30),
                                      .clock(until: now.addingTimeInterval(18 * 60)), .focus(until: clock(17)),
                                      .locked, .notLocked]
        return VStack(spacing: 14) {
            ForEach(statuses.indices, id: \.self) { index in
                HStack(spacing: 24) {
                    TimeWidgetRectangle(status: statuses[index], holder: "Sam", date: now)
                        .frame(width: 160, height: 72)
                    TimeWidgetCircle(status: statuses[index], holder: "Sam", date: now)
                        .frame(width: 72, height: 72)
                        .background(Circle().fill(.black.opacity(0.2)))
                }
            }
        }
        .padding(.top, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Theme.panel)
    }
}
#endif
