import Foundation
import Testing
@testable import Keyholder

/// The sky follows the sun where the phone is: the sun's height from the
/// time and place, the phase of the sky from the sun, and colours that read.
@Suite("Sky")
struct SkyTests {
    private let paris = (latitude: 48.86, longitude: 2.35)
    private let tromso = (latitude: 69.65, longitude: 18.96)

    private func utc(_ text: String) -> Date {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: text)!
    }

    private func sun(_ time: String, _ place: (latitude: Double, longitude: Double)) -> SunClock.Position {
        SunClock.position(at: utc(time), latitude: place.latitude, longitude: place.longitude)
    }

    // MARK: The sun

    @Test func parisMidsummerNoon() {
        let noon = sun("2026-06-21T11:52:00Z", paris)
        #expect(abs(noon.altitude - 64.6) < 0.5)
        #expect(abs(noon.peak - noon.altitude) < 0.3)
        #expect(abs(noon.hourAngle) < 2)
    }

    @Test func parisMidsummerSunset() {
        // 21:58 in Paris: the sun is just under the horizon.
        let dusk = sun("2026-06-21T19:58:00Z", paris)
        #expect(dusk.altitude < 0 && dusk.altitude > -2)
        #expect(!dusk.isRising)
    }

    @Test func newYorkMidwinterNoon() {
        let noon = SunClock.position(at: utc("2026-12-21T17:00:00Z"), latitude: 40.71, longitude: -74.01)
        #expect(abs(noon.altitude - 25.8) < 0.5)
    }

    @Test func polarNightNeverRises() {
        // Tromsø in December: the sun stays below the horizon all day.
        for hour in stride(from: 0, to: 24, by: 1) {
            let position = sun(String(format: "2026-12-21T%02d:00:00Z", hour), tromso)
            #expect(position.altitude < 0)
            #expect(position.halfDay == 0)
        }
    }

    @Test func midnightSunNeverSets() {
        // Tromsø in June: up at 1 in the morning, local time.
        let night = sun("2026-06-21T23:00:00Z", tromso)
        #expect(night.altitude > 0)
        #expect(night.halfDay == 180)
    }

    // MARK: The phases

    private func phase(_ time: String, _ place: (latitude: Double, longitude: Double)) -> SkyPhase {
        SkyLook(sun: sun(time, place)).phase
    }

    @Test func parisMidsummerDay() {
        // Paris summer time is UTC+2.
        #expect(phase("2026-06-21T01:00:00Z", paris) == .night)   // 03:00
        #expect(phase("2026-06-21T03:30:00Z", paris) == .dawn)    // 05:30
        #expect(phase("2026-06-21T05:00:00Z", paris) == .morning) // 07:00
        #expect(phase("2026-06-21T11:00:00Z", paris) == .midday)  // 13:00
        #expect(phase("2026-06-21T18:00:00Z", paris) == .afternoon) // 20:00
        #expect(phase("2026-06-21T19:45:00Z", paris) == .sunset)  // 21:45
        #expect(phase("2026-06-21T21:30:00Z", paris) == .night)   // 23:30
    }

    @Test func polarNightOnlyReachesDawnOrSunset() {
        for hour in stride(from: 0, to: 24, by: 1) {
            let phase = phase(String(format: "2026-12-21T%02d:00:00Z", hour), tromso)
            #expect([.night, .dawn, .sunset].contains(phase))
        }
    }

    @Test func midnightSunIsNeverNight() {
        for hour in stride(from: 0, to: 24, by: 1) {
            #expect(phase(String(format: "2026-06-21T%02d:00:00Z", hour), tromso) != .night)
        }
    }

    @Test func weightsAlwaysAddUp() {
        let places = [paris, tromso, (latitude: 1.35, longitude: 103.82), (latitude: -33.87, longitude: 151.21)]
        let start = utc("2026-01-01T00:00:00Z")
        for place in places {
            for step in stride(from: 0, to: 365 * 24, by: 7) {
                let date = start.addingTimeInterval(Double(step) * 3600)
                let position = SunClock.position(at: date, latitude: place.latitude, longitude: place.longitude)
                let weights = SkyLook.weights(for: position)
                #expect(weights.count == SkyPhase.allCases.count)
                #expect(weights.allSatisfy { $0 >= 0 })
                #expect(abs(weights.reduce(0, +) - 1) < 1e-9)
            }
        }
    }

    @Test func heldSkiesShowTheirTimeOfDay() {
        for phase in SkyPhase.allCases {
            let look = SkyLook.held(at: phase)
            #expect(look.phase == phase)
            #expect(look.weights[phase.rawValue] == 1)
        }
        // Dawn is only a glow; the sun shows from morning to sunset.
        #expect(SkyLook.held(at: .dawn).sun == nil)
        #expect(SkyLook.held(at: .night).sun == nil)
        #expect(SkyLook.held(at: .morning).sun != nil)
        #expect(SkyLook.held(at: .sunset).sun?.stripes == true)
        #expect(SkyLook.held(at: .midday).sun?.rays == true)
    }

    @Test func everyChoiceHoldsOnePhase() {
        #expect(SkyMode.automatic.phase == nil)
        #expect(SkyMode.allCases.compactMap(\.phase).count == SkyPhase.allCases.count)
        // The first version saved "day" for Always day.
        #expect(SkyMode(saved: "day") == .midday)
        #expect(SkyMode(saved: "night") == .night)
        #expect(SkyMode(saved: "noon") == nil)
    }

    @Test func owlSleepsByDay() {
        #expect(SkyLook.midday.owl == .asleep)
        #expect(SkyLook.night.owl == .awake)
    }

    // MARK: Where the phone is

    @Test func timeZoneCity() {
        let place = SkyPlace.city(of: TimeZone(identifier: "Europe/Paris")!)
        #expect(abs(place.latitude - 48.87) < 0.1)
        #expect(abs(place.longitude - 2.33) < 0.1)
    }

    @Test func oldNamesFindTheirCity() {
        let old = SkyPlace.city(of: TimeZone(identifier: "Asia/Calcutta")!)
        let new = SkyPlace.city(of: TimeZone(identifier: "Asia/Kolkata")!)
        #expect(old == new)
        #expect(abs(old.latitude - 22.5) < 0.5)
    }

    @Test func unknownZoneUsesItsOffset() {
        let place = SkyPlace.city(of: TimeZone(secondsFromGMT: 3 * 3600)!)
        #expect(place.longitude == 45)
        #expect(place.latitude == 35)
    }

    // MARK: Colours that read

    @Test func nightLooksAsItAlwaysHas() {
        let night = SkyLook.night
        #expect(night.stars == 1)
        #expect(night.sun == nil)
        #expect(night.ink(top: 0, bottom: 1) == SkyPalette.nightInk)
        #expect(!night.isLightAtTop)
    }

    @Test func dayTextReads() {
        for weights in [[0, 0, 1, 0, 0, 0], [0, 0, 0, 1, 0, 0], [0, 0, 0, 0, 1, 0.0]] {
            let look = SkyLook(weights: weights, sun: nil)
            #expect(look.isLightAtTop)
            for top in stride(from: 0.0, to: 0.95, by: 0.05) {
                let behind = (0...5).map { look.skyColor(at: top + 0.01 * Double($0)) }
                let ink = look.ink(top: top, bottom: top + 0.05)
                #expect(SkyLook.worstContrast(ink.text, on: behind) >= 7)
                #expect(SkyLook.worstContrast(ink.muted, on: behind) >= 4.5)
            }
        }
    }

    @Test func buttonsRead() {
        for phase in SkyPhase.allCases {
            for ink in SkyPalette.of(phase).inks {
                #expect(SkyColor.contrast(ink.buttonText, ink.buttonFill) >= 7)
            }
        }
    }
}
