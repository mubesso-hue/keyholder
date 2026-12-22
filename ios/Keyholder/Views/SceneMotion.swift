import SwiftUI

/// Whether the living scenes move: the bear, the owl and the birds on Home,
/// and the welcome pages when they're seen again from sign-in (the first
/// time, nobody has chosen yet).
///
/// They hold still while Reduce Motion is on, unless the person lets them move
/// in Keyholder anyway (the note on Home, the row in Settings). Only the scenes
/// follow that choice: scrolling to the tour's next stop and the tour's own
/// transitions keep following Reduce Motion.
enum SceneMotion {
    /// What the person chose, kept in the app's own defaults.
    enum Choice: String {
        /// Hold still while Reduce Motion is on.
        case followIPhone
        /// Move even with Reduce Motion on.
        case always
    }

    static let choiceKey = "sceneMotion"
    /// "Keep them still" on the Home note.
    static let noteDismissedKey = "sceneMotionNoteDismissed"

    static func holdsStill(reduceMotion: Bool, choice: Choice) -> Bool {
        reduceMotion && choice == .followIPhone
    }

    /// The Home note: while the scene holds still because of Reduce Motion,
    /// until it's answered either way.
    static func offersNote(reduceMotion: Bool, choice: Choice, dismissed: Bool) -> Bool {
        holdsStill(reduceMotion: reduceMotion, choice: choice) && !dismissed
    }

    /// The Settings row only means something while Reduce Motion is on.
    static func showsSetting(reduceMotion: Bool) -> Bool {
        reduceMotion
    }
}

private struct SceneHoldsStillKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// Reduce Motion and the person's choice together. Set once at the root
    /// by `followsSceneMotion()`; the scenes read this, not Reduce Motion.
    var sceneHoldsStill: Bool {
        get { self[SceneHoldsStillKey.self] }
        set { self[SceneHoldsStillKey.self] = newValue }
    }
}

private struct SceneMotionReader: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(SceneMotion.choiceKey) private var choice = SceneMotion.Choice.followIPhone

    func body(content: Content) -> some View {
        content.environment(\.sceneHoldsStill, SceneMotion.holdsStill(reduceMotion: reduceMotion, choice: choice))
    }
}

extension View {
    /// Gives every view below `sceneHoldsStill`.
    func followsSceneMotion() -> some View {
        modifier(SceneMotionReader())
    }
}
