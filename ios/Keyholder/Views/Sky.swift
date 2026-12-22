import SwiftUI
import UIKit
import CoreLocation

// The sky follows the sun where the phone is. `SkyClock` works out the look
// once a minute; the views read it from the environment:
//
//  • `NightSky` paints the gradient, the sun or moon, clouds, ground and tree;
//  • type and controls on the sky take their colours from `\.skyInk`, which
//    `FollowsSky` sets from where on the screen they are (a sunset runs from
//    dark purple at the top to bright orange at the bottom);
//  • inside a panel or a sheet `\.skyInk` is the night ink, so everything
//    there looks exactly as it always has.

/// The sky, kept up to date: every minute, when the app comes back, when the
/// clock or the time zone changes, and when the settings do.
@MainActor
final class SkyClock: ObservableObject {
    static let shared = SkyClock()

    @Published private(set) var look: SkyLook
    @Published private(set) var mode: SkyMode
    /// Exact sunsets: the phone's approximate location instead of its time zone's city.
    @Published private(set) var followsLocation: Bool
    /// Location was asked for and refused; Settings says so.
    @Published private(set) var locationRefused = false

    private var timer: Timer?
    private var observers: [NSObjectProtocol] = []
    private lazy var locator = SkyLocator { [weak self] result in self?.located(result) }

    private static let followsLocationKey = "skyFollowsLocation"

    init() {
        mode = SkySettings.mode
        followsLocation = UserDefaults.standard.bool(forKey: Self.followsLocationKey)
        look = SkySettings.look()
    }

    func start() {
        guard timer == nil else { return }
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        let center = NotificationCenter.default
        for name in [UIApplication.significantTimeChangeNotification, .NSSystemTimeZoneDidChange] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.refresh() }
            })
        }
        observers.append(center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil,
                                            queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.refresh()
                if self?.followsLocation == true { self?.locator.locate() }
            }
        })
        if followsLocation { locator.locate() }
    }

    func refresh() {
        let next = SkySettings.look()
        if next != look { look = next }
    }

    func setMode(_ mode: SkyMode) {
        SkySettings.mode = mode
        self.mode = mode
        refresh()
    }

    func setFollowsLocation(_ on: Bool) {
        followsLocation = on
        UserDefaults.standard.set(on, forKey: Self.followsLocationKey)
        if on {
            locationRefused = false
            locator.locate()
        } else {
            SkySettings.exactPlace = nil
            refresh()
        }
    }

    private func located(_ result: SkyLocator.Result) {
        switch result {
        case .found(let place):
            guard followsLocation else { return }
            SkySettings.exactPlace = place
            refresh()
        case .refused:
            locationRefused = true
            followsLocation = false
            UserDefaults.standard.set(false, forKey: Self.followsLocationKey)
            SkySettings.exactPlace = nil
            refresh()
        }
    }
}

/// One approximate fix, when asked: enough to put sunset in the right place.
/// The fix stays on the phone.
final class SkyLocator: NSObject, CLLocationManagerDelegate {
    enum Result {
        case found(SkyPlace)
        case refused
    }

    private let manager = CLLocationManager()
    private let onResult: @MainActor (Result) -> Void
    private var wanted = false

    init(onResult: @escaping @MainActor (Result) -> Void) {
        self.onResult = onResult
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyReduced
    }

    func locate() {
        wanted = true
        switch manager.authorizationStatus {
        case .notDetermined:
            manager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse, .authorizedAlways:
            manager.requestLocation()
        default:
            wanted = false
            report(.refused)
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard wanted else { return }
        switch manager.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways:
            manager.requestLocation()
        case .denied, .restricted:
            wanted = false
            report(.refused)
        default:
            break
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let last = locations.last else { return }
        wanted = false
        report(.found(SkyPlace(latitude: last.coordinate.latitude, longitude: last.coordinate.longitude)))
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // No fix this time: the sky keeps the time zone's city, or the last fix.
        wanted = false
    }

    private func report(_ result: Result) {
        let onResult = onResult
        Task { @MainActor in onResult(result) }
    }
}

// MARK: - Colours

extension SkyColor {
    var color: Color { Color(.sRGB, red: red, green: green, blue: blue, opacity: alpha) }
}

/// The tones type on the sky comes in.
enum SkyTone {
    case text, muted, accent, allowance, danger, success
}

extension SkyInk {
    func color(_ tone: SkyTone) -> Color {
        switch tone {
        case .text: return text.color
        case .muted: return muted.color
        case .accent: return accent.color
        case .allowance: return allowance.color
        case .danger: return danger
        case .success: return success
        }
    }

    /// Rose on a dark sky, deep red on a light one (5:1 or more on the day skies).
    var danger: Color { isLight ? Theme.danger : Color(hex: 0x6E1518) }
    /// Mint on a dark sky, deep green on a light one (4.8:1 or more on the day skies).
    var success: Color { isLight ? Theme.success : Color(hex: 0x0B4429) }
}

/// A colour for type that reads wherever it is: the sky's ink where the sky
/// is behind it, the night ink in a panel. `.foregroundStyle(.skyText)`.
struct SkyInkStyle: ShapeStyle {
    var tone: SkyTone

    func resolve(in environment: EnvironmentValues) -> Color {
        environment.skyInk.color(tone)
    }
}

extension ShapeStyle where Self == SkyInkStyle {
    static var skyText: SkyInkStyle { SkyInkStyle(tone: .text) }
    static var skyMuted: SkyInkStyle { SkyInkStyle(tone: .muted) }
    static var skyAccent: SkyInkStyle { SkyInkStyle(tone: .accent) }
    static var skyAllowance: SkyInkStyle { SkyInkStyle(tone: .allowance) }
    static var skyDanger: SkyInkStyle { SkyInkStyle(tone: .danger) }
    static var skySuccess: SkyInkStyle { SkyInkStyle(tone: .success) }
}

// MARK: - Environment

private struct SkyLookKey: EnvironmentKey {
    static let defaultValue = SkyLook.night
}

private struct SkyInkKey: EnvironmentKey {
    static let defaultValue = SkyPalette.nightInk
}

private struct SkyGroundKey: EnvironmentKey {
    static let defaultValue: CGFloat = 0
}

extension EnvironmentValues {
    /// The sky right now. Night outside the signed-in pages.
    var skyLook: SkyLook {
        get { self[SkyLookKey.self] }
        set { self[SkyLookKey.self] = newValue }
    }

    /// The colours for type and controls here. Night everywhere but on the sky itself.
    var skyInk: SkyInk {
        get { self[SkyInkKey.self] }
        set { self[SkyInkKey.self] = newValue }
    }

    /// Where the ground starts, in the window's points: the bottom of the sky.
    var skyGround: CGFloat {
        get { self[SkyGroundKey.self] }
        set { self[SkyGroundKey.self] = newValue }
    }
}

/// Picks this view's ink from the stretch of sky behind it, as it moves.
private struct FollowsSky: ViewModifier {
    @Environment(\.skyLook) private var look
    @Environment(\.skyGround) private var ground
    /// The stretch of sky behind the view, in fiftieths: it only changes
    /// (and redraws the view) when the view has moved a noticeable distance.
    @State private var span: ClosedRange<Int>?

    func body(content: Content) -> some View {
        let ink = span.map { look.ink(top: Double($0.lowerBound) / 50, bottom: Double($0.upperBound) / 50) }
            ?? look.ink(top: 0.08, bottom: 0.3)
        content
            .environment(\.skyInk, ink)
            .background(
                GeometryReader { geo in
                    Color.clear
                        .onAppear { measure(geo.frame(in: .global)) }
                        .onChange(of: geo.frame(in: .global)) { _, frame in measure(frame) }
                }
            )
    }

    private func measure(_ frame: CGRect) {
        guard ground > 0 else { return }
        let top = Int((frame.minY / ground * 50).rounded(.down))
        let bottom = max(top, Int((frame.maxY / ground * 50).rounded(.up)))
        let next = top...bottom
        if next != span { span = next }
    }
}

extension View {
    /// Type and controls straight on the sky: their ink follows the sky behind them.
    func followsSky() -> some View { modifier(FollowsSky()) }

    /// Inside a panel: the night ink, whatever the sky is doing.
    func onPanel() -> some View { environment(\.skyInk, SkyPalette.nightInk) }
}

/// A pixel drawing in one of the sky's tones.
struct SkyPixelArt: View {
    let sprite: PixelSprite
    var scale: CGFloat = 2
    var tone: SkyTone = .muted

    @Environment(\.skyInk) private var ink

    init(_ sprite: PixelSprite, scale: CGFloat = 2, tone: SkyTone = .muted) {
        self.sprite = sprite
        self.scale = scale
        self.tone = tone
    }

    var body: some View {
        // A night-coloured detail (the lock's keyhole) is night on a light
        // drawing and light on a dark one.
        PixelArt(sprite, scale: scale, tint: ink.color(tone), recolor: [0x22263F: ink.buttonText.color])
    }
}

/// The emergency unlock's mark, in the sky's colours: pale blue at night,
/// navy and gold by day.
struct SkyEmergencyMark: View {
    var scale: CGFloat = 2

    @Environment(\.skyInk) private var ink

    var body: some View {
        PixelArt(.emergency, scale: scale,
                 recolor: [0x9DB8F2: ink.emergencyBody.color, 0x22263F: ink.emergencyMark.color])
    }
}
