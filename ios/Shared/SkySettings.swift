import Foundation

/// What the sky follows. Automatic is the sun where the phone is; the
/// others hold the sky at one time of day.
enum SkyMode: String, CaseIterable, Identifiable {
    case automatic, dawn, morning, midday, afternoon, sunset, night

    var id: String { rawValue }

    var label: String {
        switch self {
        case .automatic: return String(localized: "Automatic")
        case .dawn: return String(localized: "Dawn")
        case .morning: return String(localized: "Morning")
        case .midday: return String(localized: "Midday")
        case .afternoon: return String(localized: "Afternoon")
        case .sunset: return String(localized: "Sunset")
        case .night: return String(localized: "Night")
        }
    }

    /// The time of day it holds the sky at; none for Automatic.
    var phase: SkyPhase? {
        switch self {
        case .automatic: return nil
        case .dawn: return .dawn
        case .morning: return .morning
        case .midday: return .midday
        case .afternoon: return .afternoon
        case .sunset: return .sunset
        case .night: return .night
        }
    }

    /// Reads a saved choice. "day", from the first version, is now Midday.
    init?(saved: String) {
        if saved == "day" {
            self = .midday
        } else if let mode = SkyMode(rawValue: saved) {
            self = mode
        } else {
            return nil
        }
    }
}

/// The sky's settings, in the app group so the page over a locked app can
/// follow the same sky as the app.
enum SkySettings {
    private static var defaults: UserDefaults {
        UserDefaults(suiteName: SharedConfig.appGroupID) ?? .standard
    }

    private enum Key {
        static let mode = "skyMode"
        static let place = "skyPlace"
        static let placeZone = "skyPlaceZone"
    }

    static var mode: SkyMode {
        get { defaults.string(forKey: Key.mode).flatMap(SkyMode.init(saved:)) ?? .automatic }
        set { defaults.set(newValue.rawValue, forKey: Key.mode) }
    }

    /// The phone's approximate location, if the person asked for exact sunsets.
    /// Rounded to a tenth of a degree (about 10 km) and never sent anywhere.
    static var exactPlace: SkyPlace? {
        get {
            guard let data = defaults.data(forKey: Key.place) else { return nil }
            return try? JSONDecoder().decode(SkyPlace.self, from: data)
        }
        set {
            if let newValue, let data = try? JSONEncoder().encode(newValue.rounded) {
                defaults.set(data, forKey: Key.place)
                defaults.set(TimeZone.current.identifier, forKey: Key.placeZone)
            } else {
                defaults.removeObject(forKey: Key.place)
                defaults.removeObject(forKey: Key.placeZone)
            }
        }
    }

    /// Where the sky is taken from: the saved location while the phone is
    /// still in the time zone it was saved in, otherwise the time zone's city.
    /// (Someone who flies away sees their new sky straight away.)
    static func place(timeZone: TimeZone = .current) -> SkyPlace {
        if let exact = exactPlace, defaults.string(forKey: Key.placeZone) == timeZone.identifier {
            return exact
        }
        return SkyPlace.city(of: timeZone)
    }

    /// The settings as one text, to notice that the widgets' sky changed. It
    /// leaves the time zone's city unread: the monitor asks, with little memory.
    static var widgetSky: String {
        let place = exactPlace.map { "\($0.latitude) \($0.longitude)" } ?? "city"
        return "\(mode.rawValue) \(place) \(TimeZone.current.identifier)"
    }

    /// The sky right now, as the settings say.
    static func look(at date: Date = Date(), timeZone: TimeZone = .current) -> SkyLook {
        guard let phase = mode.phase else {
            let place = place(timeZone: timeZone)
            return SkyLook(sun: SunClock.position(at: date, latitude: place.latitude, longitude: place.longitude))
        }
        return SkyLook.held(at: phase)
    }
}

extension SkyPlace {
    var rounded: SkyPlace {
        SkyPlace(latitude: (latitude * 10).rounded() / 10, longitude: (longitude * 10).rounded() / 10)
    }
}
