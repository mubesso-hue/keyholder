import Foundation

/// Where the sun is, worked out on the phone from the time and a place on the
/// map. These are NOAA's solar calculator formulas: within a fraction of a
/// degree, far closer than a sky needs. Nothing here touches the network.
enum SunClock {
    /// The sun as seen from one place at one moment.
    struct Position: Equatable {
        /// Degrees above the horizon; negative once it has set.
        var altitude: Double
        /// Degrees from local solar noon: negative in the morning, positive in
        /// the afternoon, ±180 at solar midnight.
        var hourAngle: Double
        /// Today's highest point, reached at solar noon.
        var peak: Double
        /// The hour angle at which the sun crosses the horizon: 0 in a polar
        /// night, 180 when it never sets.
        var halfDay: Double

        /// True from solar midnight to solar noon.
        var isRising: Bool { hourAngle < 0 }

        /// How far the sun has come from sunrise (0) to sunset (1). Outside
        /// the day it is held at the nearer end.
        var dayProgress: Double {
            guard halfDay > 0 else { return 0.5 }
            return min(1, max(0, (hourAngle + halfDay) / (2 * halfDay)))
        }
    }

    static func position(at date: Date, latitude: Double, longitude: Double) -> Position {
        let julianDay = date.timeIntervalSince1970 / 86_400 + 2_440_587.5
        let t = (julianDay - 2_451_545) / 36_525

        // The sun's place along its yearly path.
        let meanLongitude = normalized(280.466_46 + t * (36_000.769_83 + t * 0.000_303_2))
        let meanAnomaly = 357.529_11 + t * (35_999.050_29 - 0.000_153_7 * t)
        let eccentricity = 0.016_708_634 - t * (0.000_042_037 + 0.000_000_126_7 * t)
        let m = radians(meanAnomaly)
        let centre = sin(m) * (1.914_602 - t * (0.004_817 + 0.000_014 * t))
            + sin(2 * m) * (0.019_993 - 0.000_101 * t)
            + sin(3 * m) * 0.000_289
        let omega = radians(125.04 - 1_934.136 * t)
        let apparentLongitude = radians(meanLongitude + centre - 0.005_69 - 0.004_78 * sin(omega))

        // The tilt of the Earth, and from it the sun's declination.
        let meanObliquity = 23 + (26 + (21.448 - t * (46.815 + t * (0.000_59 - t * 0.001_813))) / 60) / 60
        let obliquity = radians(meanObliquity + 0.002_56 * cos(omega))
        let declination = asin(sin(obliquity) * sin(apparentLongitude))

        // The equation of time: how far a sundial runs ahead of the clock, in minutes.
        let y = pow(tan(obliquity / 2), 2)
        let l = radians(meanLongitude)
        let equationOfTime = 4 * degrees(y * sin(2 * l) - 2 * eccentricity * sin(m)
            + 4 * eccentricity * y * sin(m) * cos(2 * l)
            - 0.5 * y * y * sin(4 * l) - 1.25 * eccentricity * eccentricity * sin(2 * m))

        // Solar time here, then the angle from noon.
        let utcMinutes = date.timeIntervalSince1970.truncatingRemainder(dividingBy: 86_400) / 60
        var solarMinutes = (utcMinutes + equationOfTime + 4 * longitude).truncatingRemainder(dividingBy: 1_440)
        if solarMinutes < 0 { solarMinutes += 1_440 }
        let hourAngle = solarMinutes / 4 - 180

        let phi = radians(min(89.99, max(-89.99, latitude)))
        let cosZenith = sin(phi) * sin(declination) + cos(phi) * cos(declination) * cos(radians(hourAngle))
        let altitude = 90 - degrees(acos(min(1, max(-1, cosZenith))))

        let peak = 90 - abs(degrees(phi - declination))
        let cosHalfDay = -tan(phi) * tan(declination)
        let halfDay = cosHalfDay >= 1 ? 0 : (cosHalfDay <= -1 ? 180 : degrees(acos(cosHalfDay)))

        return Position(altitude: altitude, hourAngle: hourAngle, peak: peak, halfDay: halfDay)
    }

    private static func radians(_ degrees: Double) -> Double { degrees * .pi / 180 }
    private static func degrees(_ radians: Double) -> Double { radians * 180 / .pi }

    private static func normalized(_ degrees: Double) -> Double {
        let value = degrees.truncatingRemainder(dividingBy: 360)
        return value < 0 ? value + 360 : value
    }
}
