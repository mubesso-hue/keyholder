import Foundation

/// What the sky follows. Automatic is the sun where the phone is.
enum SkyMode: String, CaseIterable, Identifiable {
    case automatic, night, day

    var id: String { rawValue }

    var label: String {
        switch self {
        case .automatic: return "Automatic"
        case .night: return "Always night"
        case .day: return "Always day"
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
        get { defaults.string(forKey: Key.mode).flatMap(SkyMode.init(rawValue:)) ?? .automatic }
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

    /// The sky right now, as the settings say.
    static func look(at date: Date = Date(), timeZone: TimeZone = .current) -> SkyLook {
        switch mode {
        case .night: return .night
        case .day: return .midday
        case .automatic:
            let place = place(timeZone: timeZone)
            return SkyLook(sun: SunClock.position(at: date, latitude: place.latitude, longitude: place.longitude))
        }
    }
}

extension SkyPlace {
    var rounded: SkyPlace {
        SkyPlace(latitude: (latitude * 10).rounded() / 10, longitude: (longitude * 10).rounded() / 10)
    }
}
