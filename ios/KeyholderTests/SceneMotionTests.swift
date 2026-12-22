import Testing
import Foundation
import Combine
@testable import Keyholder

/// The bear, the owl and the birds hold still under Reduce Motion, unless the
/// person lets them move in Keyholder. Nothing else about Reduce Motion changes.
@Suite("Scene motion under Reduce Motion")
struct SceneMotionTests {

    @Test("Without Reduce Motion the scene moves, whatever was chosen",
          arguments: [SceneMotion.Choice.followIPhone, .always])
    func movesWithoutReduceMotion(choice: SceneMotion.Choice) {
        #expect(!SceneMotion.holdsStill(reduceMotion: false, choice: choice))
    }

    @Test("With Reduce Motion the scene holds still by default")
    func holdsStillByDefault() {
        #expect(SceneMotion.holdsStill(reduceMotion: true, choice: .followIPhone))
    }

    @Test("With Reduce Motion the scene moves once the person lets it")
    func movesWhenLetMove() {
        #expect(!SceneMotion.holdsStill(reduceMotion: true, choice: .always))
    }

    @Test("The Home note shows while the scene holds still because of Reduce Motion")
    func noteWhileHeldStill() {
        #expect(SceneMotion.offersNote(reduceMotion: true, choice: .followIPhone, dismissed: false))
    }

    @Test("The Home note never comes back once answered",
          arguments: [(SceneMotion.Choice.followIPhone, true), (.always, false), (.always, true)])
    func noteGoneOnceAnswered(choice: SceneMotion.Choice, dismissed: Bool) {
        #expect(!SceneMotion.offersNote(reduceMotion: true, choice: choice, dismissed: dismissed))
    }

    @Test("No Home note without Reduce Motion", arguments: [false, true])
    func noNoteWithoutReduceMotion(dismissed: Bool) {
        #expect(!SceneMotion.offersNote(reduceMotion: false, choice: .followIPhone, dismissed: dismissed))
    }

    @Test("The Settings row is only there while Reduce Motion is on")
    func settingOnlyWithReduceMotion() {
        #expect(SceneMotion.showsSetting(reduceMotion: true))
        #expect(!SceneMotion.showsSetting(reduceMotion: false))
    }
}

/// The Home scene when the person changes their mind about Reduce Motion.
@Suite("The Home scene leaving and keeping its stillness")
struct HomeSceneStillnessTests {

    @Test("Let them move: the bear waves straight away instead of after a wait")
    func bearWavesWhenLetMove() {
        let scene = HomeScene()
        scene.still = true
        scene.letMove()
        #expect(!scene.still)
        #expect(scene.bear.mode == .wave)
    }

    @Test("Held still, a change in the open sky redraws the scene once")
    @MainActor
    func redrawsWhenOpenSkyChangesWhileStill() async {
        let scene = HomeScene()
        scene.still = true
        var redraws = 0
        let watch = scene.objectWillChange.sink { redraws += 1 }
        scene.markOpenSky(top: true, at: 120)
        scene.markOpenSky(top: false, at: 420)
        await mainQueueDrained()
        #expect(redraws == 1)
        // The same place again changes nothing.
        scene.markOpenSky(top: true, at: 120)
        await mainQueueDrained()
        #expect(redraws == 1)
        watch.cancel()
    }

    @Test("Moving, the open sky is read on the next frame: no extra redraw")
    @MainActor
    func noRedrawWhileMoving() async {
        let scene = HomeScene()
        var redraws = 0
        let watch = scene.objectWillChange.sink { redraws += 1 }
        scene.markOpenSky(top: true, at: 120)
        await mainQueueDrained()
        #expect(redraws == 0)
        watch.cancel()
    }

    /// Lets the blocks already queued on the main queue run.
    @MainActor
    private func mainQueueDrained() async {
        await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
    }
}
