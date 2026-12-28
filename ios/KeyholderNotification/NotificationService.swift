import Foundation
import UserNotifications

/// Runs when a notification about given time arrives, whether or not Keyholder
/// is running. iOS doesn't wake an app that was swiped away, and may leave one
/// in the background asleep: on 27 Dec 2026 a phone given 30 minutes heard of
/// them only when Keyholder was opened, and its apps stayed blocked until then.
///
/// It asks the server what was given and writes it down, so the page over a
/// locked app says so and opens the apps with one tap. Opening them from here
/// needs Apple's Family Controls (Distribution) for this extension's own id:
/// once there, `OPENS_APPS` in project.yml turns it on.
final class NotificationService: UNNotificationServiceExtension {
    private let lock = NSLock()
    private var deliver: ((UNNotificationContent) -> Void)?
    private var content = UNNotificationContent()

    override func didReceive(_ request: UNNotificationRequest,
                             withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void) {
        lock.withLock {
            content = request.content
            deliver = contentHandler
        }
        DispatchQueue.global(qos: .userInitiated).async {
            // The notification waits for this, so not for long.
            if let answer = DeviceAPI.answer(to: .status, timeout: 5) { self.hear(answer) }
            self.show()
        }
    }

    /// iOS is out of patience: the notification shows as it came.
    override func serviceExtensionTimeWillExpire() { show() }

    private func hear(_ answer: [String: Any]) {
        #if OPENS_APPS
        if ShieldUnlock.apply(answer) == true {
            SharedStore.note("notification: apps opened")
            WidgetRefresh.check()
            return
        }
        #endif
        GivenTimeNews.record(answer)
        SharedStore.note("notification: time noted")
        WidgetRefresh.check()
    }

    /// Once only.
    private func show() {
        let ready: (((UNNotificationContent) -> Void), UNNotificationContent)? = lock.withLock {
            guard let deliver else { return nil }
            self.deliver = nil
            return (deliver, content)
        }
        if let ready { ready.0(ready.1) }
    }
}
