import ManagedSettings
import Foundation

/// Handles the buttons on the page over a locked app. The main button does
/// the whole job from there: it sends the request, looks for the answer, or
/// starts the time, so nobody has to open Keyholder and come back.
final class ShieldActionExtension: ShieldActionDelegate {

    override func handle(action: ShieldAction, for application: ApplicationToken,
                         completionHandler: @escaping (ShieldActionResponse) -> Void) {
        handle(action, completionHandler)
    }

    override func handle(action: ShieldAction, for webDomain: WebDomainToken,
                         completionHandler: @escaping (ShieldActionResponse) -> Void) {
        handle(action, completionHandler)
    }

    override func handle(action: ShieldAction, for category: ActivityCategoryToken,
                         completionHandler: @escaping (ShieldActionResponse) -> Void) {
        handle(action, completionHandler)
    }

    private func handle(_ action: ShieldAction, _ completion: @escaping (ShieldActionResponse) -> Void) {
        guard action == .primaryButtonPressed else {
            completion(.close)
            return
        }
        if case .focus = ShieldPage.current {
            // Nothing opens during a focus time; the button only closes the page.
            completion(.close)
            return
        }
        DispatchQueue.global(qos: .userInitiated).async {
            // Opened: the shields are gone and the app shows. Otherwise the
            // page is drawn again with what happened.
            let opened = self.primaryPressed()
            WidgetRefresh.check()
            completion(opened ? .none : .defer)
        }
    }

    /// True when the apps were opened.
    private func primaryPressed() -> Bool {
        let holder = SharedStore.holderName ?? String(localized: "your keyholder")
        let page = ShieldPage.current
        SharedStore.note("page button: \(page)")

        switch page {
        case .timeReady(_, saved: false):
            if ShieldUnlock.useKnownTime() { return true }
            // A clock that already runs (everything-except), or figures the server has moved on from.
            if let answer = DeviceAPI.answer(to: .status), ShieldUnlock.apply(answer) == true { return true }
            SharedStore.shieldNotice = String(localized: "Couldn't start your time from here. Open Keyholder once and it starts.")
            return false

        case .timeReady(_, saved: true):
            if let answer = DeviceAPI.answer(to: .useTime), ShieldUnlock.apply(answer) == true { return true }
            SharedStore.shieldNotice = String(localized: "Couldn't start your time from here. Open Keyholder and tap Use my time.")
            return false

        case .asked:
            return checkForAnswer(holder: holder, asking: false)

        case .locked:
            return checkForAnswer(holder: holder, asking: true)

        case .focus:
            return false
        }
    }

    /// Looks for time the keyholder has given since this phone last heard.
    /// With `asking`, sends a request when there is none.
    private func checkForAnswer(holder: String, asking: Bool) -> Bool {
        let answer = DeviceAPI.answer(to: .status)
        if ShieldUnlock.letGoIfEnded(answer) { return true }
        let opened = answer.flatMap { ShieldUnlock.apply($0) }
        if opened == true { return true }

        if case .timeReady = ShieldPage.current {
            // Saved time turned up that only its own button starts; the page now shows it.
            SharedStore.shieldNotice = nil
            return false
        }
        if asking {
            if DeviceAPI.answer(to: .requestUnlock) != nil {
                SharedStore.pendingShieldRequestAt = Date()
                SharedStore.shieldNotice = String(localized: "Sent. \(holder) has been asked.")
            } else {
                SharedStore.shieldNotice = String(localized: "Couldn't send. Check your connection and try again.")
            }
            return false
        }

        guard let answer else {
            SharedStore.shieldNotice = String(localized: "Couldn't check. Look at your connection and try again.")
            return false
        }
        if opened == nil {
            // A server that can't tell this page about time yet.
            SharedStore.shieldNotice = String(localized: "Open Keyholder to see if \(holder) has answered.")
        } else if answer["waiting"] as? Bool == false {
            // Answered with no, or it ran out.
            SharedStore.pendingShieldRequestAt = nil
            SharedStore.shieldNotice = String(localized: "No time was given for that request. You can ask again.")
        } else {
            SharedStore.shieldNotice = String(localized: "No answer yet. Checked at \(ShieldPage.clock(Date())).")
        }
        return false
    }
}
