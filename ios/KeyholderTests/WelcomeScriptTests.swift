import Foundation
import Testing
@testable import Keyholder

/// The welcome sequence is drawn from the time alone. These check the rules
/// that picture rests on, without drawing anything.
@Suite("The welcome sequence")
struct WelcomeScriptTests {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    @Test("Nine beats, each with a line; only the first has no headline")
    func beats() {
        #expect(WelcomeBeat.all.count == 9)
        #expect(WelcomeBeat.all[0].title.isEmpty)
        for beat in WelcomeBeat.all.dropFirst() {
            #expect(!beat.title.isEmpty)
        }
    }

    @Test("The key starts with your bear and ends with the friend")
    func keyChangesHands() {
        for (index, beat) in WelcomeBeat.all.enumerated() {
            #expect(beat.bearHoldsKey == (index <= 3))
            #expect(beat.friendHoldsKey == (index >= 4))
            // Nobody holds a key they are not there to hold.
            #expect(beat.friend != nil || !beat.friendHoldsKey)
        }
    }

    @Test("Every bear stays on the stage")
    func posesFit() {
        for beat in WelcomeBeat.all {
            for pose in [beat.bear, beat.friend].compactMap({ $0 }) {
                // The drawing is 34 pixels wide and 21 tall around its middle.
                #expect(pose.x - 17 * pose.unit >= 0)
                #expect(pose.x + 17 * pose.unit <= Double(WelcomeStageBox.width))
                #expect(pose.y - 10.5 * pose.unit >= 0)
                #expect(pose.y + 10.5 * pose.unit <= Double(WelcomeStageBox.height))
            }
        }
    }

    @Test("A flight starts where the sky was and ends at the next beat")
    func cameraTravels() {
        var script = WelcomeScript()
        script.began = start
        script.cameraFrom = 0
        script.cameraTo = WelcomeScript.leg
        script.legStart = start
        script.legSeconds = 1.25

        #expect(script.camera(at: start) == 0)
        // The bears leave first: the sky has not moved a tenth of a second in.
        #expect(abs(script.camera(at: start.addingTimeInterval(0.1))) < 0.01)
        #expect(abs(script.camera(at: start.addingTimeInterval(1.35)) - WelcomeScript.leg) < 0.01)
        #expect(script.camera(at: start.addingTimeInterval(60)) == WelcomeScript.leg)
        // Halfway through, halfway there.
        let middle = script.camera(at: start.addingTimeInterval(0.1 + 0.625))
        #expect(abs(middle - WelcomeScript.leg / 2) < 0.01)
    }

    @Test("The bears run ahead during a flight and are back in place after it")
    func bearsLead() {
        var script = WelcomeScript()
        script.began = start
        script.legStart = start
        script.legSeconds = 1.25

        #expect(script.lead(at: start.addingTimeInterval(-1)) == 0)
        // They hold back for a moment before they go.
        #expect(script.lead(at: start.addingTimeInterval(0.05)) < 5)
        #expect(script.lead(at: start.addingTimeInterval(0.675)) > 70)
        #expect(script.lead(at: start.addingTimeInterval(2)) == 0)

        // Flying back, they lead the other way.
        script.direction = -1
        #expect(script.lead(at: start.addingTimeInterval(0.675)) < -70)
    }

    @Test("The moon is back where it began on the last beat")
    func moonReturns() {
        var script = WelcomeScript()
        script.began = start
        script.calm = true
        script.cameraTo = WelcomeScript.leg * Double(WelcomeBeat.all.count - 1)
        let travel = script.sky(at: start)
        #expect(travel.moonLoop > 0)
        #expect(travel.moonShift == travel.moonLoop)
    }

    @Test("With Reduce Motion the sky does not drift")
    func calmSkyIsStill() {
        var script = WelcomeScript()
        script.began = start
        script.calm = true
        #expect(script.drift(at: start.addingTimeInterval(30)) == 0)
        script.calm = false
        #expect(script.drift(at: start.addingTimeInterval(30)) > 0)
    }

    @Test("A wave swaps two arm frames, then the arm rests")
    func wave() {
        var bear = WelcomeActor(mirrored: false, phase: 0)
        #expect(bear.arm(at: start) == .down)

        bear.wave(3, at: start)
        #expect(bear.arm(at: start.addingTimeInterval(-0.01)) == .down)
        #expect(bear.arm(at: start.addingTimeInterval(0.05)) == .out)
        #expect(bear.arm(at: start.addingTimeInterval(0.20)) == .high)
        #expect(bear.arm(at: start.addingTimeInterval(0.35)) == .out)
        // Three waves are six frames of 0.15 seconds.
        #expect(bear.arm(at: start.addingTimeInterval(0.95)) == .down)

        // Repeating every five seconds, it waves again.
        bear.wave(3, at: start, every: 5)
        #expect(bear.arm(at: start.addingTimeInterval(2)) == .down)
        #expect(bear.arm(at: start.addingTimeInterval(5.05)) == .out)
    }

    @Test("The key is in one hand at a time")
    func keyToss() {
        var bear = WelcomeActor(mirrored: false, phase: 0)
        var friend = WelcomeActor(mirrored: true, phase: 0)
        let toss = start.addingTimeInterval(0.55)
        let landed = toss.addingTimeInterval(0.9)
        bear.key = .until(toss)
        friend.key = .from(landed)

        #expect(bear.holdsKey(at: start))
        #expect(!friend.holdsKey(at: start))
        // In the air: neither holds it.
        let flying = toss.addingTimeInterval(0.4)
        #expect(!bear.holdsKey(at: flying))
        #expect(!friend.holdsKey(at: flying))
        #expect(friend.holdsKey(at: landed))
        #expect(!bear.holdsKey(at: landed))
    }

    @Test("A bear glides from where it is, and a hop returns to the ground")
    func glideAndHop() {
        var bear = WelcomeActor(mirrored: false, phase: 0)
        bear.place(x: 100, y: 50, unit: 4)
        #expect(bear.x(at: start) == 100)

        bear.move(to: WelcomePose(x: 300, y: 150, unit: 6), at: start, over: 1)
        #expect(bear.x(at: start) == 100)
        #expect(bear.x(at: start.addingTimeInterval(1)) == 300)
        #expect(bear.unit(at: start.addingTimeInterval(1)) == 6)
        let halfway = bear.y(at: start.addingTimeInterval(0.5))
        #expect(abs(halfway - 100) < 0.001)

        bear.hop(12, at: start)
        #expect(bear.hop(at: start.addingTimeInterval(0.09)) < -11)
        #expect(bear.hop(at: start.addingTimeInterval(0.3)) == 0)
    }

    @Test("A bear that has drifted off is out of sight")
    func hiding() {
        var friend = WelcomeActor(mirrored: true, phase: 0)
        #expect(!friend.isVisible(at: start))
        friend.visible = true
        #expect(friend.isVisible(at: start))
        friend.hideAt = start.addingTimeInterval(0.6)
        #expect(friend.isVisible(at: start.addingTimeInterval(0.5)))
        #expect(!friend.isVisible(at: start.addingTimeInterval(0.6)))
    }

    @Test("Sparks keep their path: the same seed gives the same number")
    func noiseRepeats() {
        let first = WelcomeNoise.unit(42, 7, 3)
        #expect(first == WelcomeNoise.unit(42, 7, 3))
        #expect(first != WelcomeNoise.unit(42, 8, 3))
        for index in 0..<200 {
            let value = WelcomeNoise.unit(9, index, 1)
            #expect(value >= 0 && value < 1)
        }
    }
}
