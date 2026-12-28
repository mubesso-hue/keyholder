import SwiftUI
import UIKit
import UserNotifications
import BackgroundTasks
import ManagedSettings

@main
struct KeyholderApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var state = AppState.shared
    /// The sky over the signed-in pages, following the sun.
    @StateObject private var sky = SkyClock.shared
    @Environment(\.scenePhase) private var scenePhase

    @ViewBuilder
    private var root: some View {
        #if DEBUG
        if let page = WidgetBoard.current {
            WidgetBoard(page: page)
        } else {
            RootView()
        }
        #else
        RootView()
        #endif
    }

    var body: some Scene {
        WindowGroup {
            root
                .followsSceneMotion()
                .environmentObject(state)
                .environmentObject(state.screenTime)
                .environmentObject(state.plus)
                .environmentObject(state.tour)
                .environmentObject(sky)
                .task {
                    sky.start()
                    state.start()
                }
                .onOpenURL { url in state.handle(url: url) }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active {
                        Task { await state.onForeground() }
                    } else if phase == .background {
                        PushRegistrar.scheduleBackgroundHeartbeat()
                        // Whatever was changed while the app was open.
                        WidgetRefresh.check()
                    }
                }
        }
    }
}

// MARK: - Push, notification actions, background refresh

enum PushRegistrar {
    enum Action {
        static let approve5 = "APPROVE_5"
        static let approve15 = "APPROVE_15"
        static let approve60 = "APPROVE_60"
        static let deny = "DENY"
        static let approveApps = "APPROVE_APPS"
        static let denyApps = "DENY_APPS"
        static let approveAllowance = "APPROVE_ALLOWANCE"
        static let denyAllowance = "DENY_ALLOWANCE"
        static let approveSwitch = "APPROVE_SWITCH"
        static let denySwitch = "DENY_SWITCH"
    }

    static let unlockRequestCategory = "UNLOCK_REQUEST"
    static let appChangeRequestCategory = "APP_CHANGE_REQUEST"
    static let allowanceRequestCategory = "ALLOWANCE_REQUEST"
    static let switchRequestCategory = "KEY_SWITCH_REQUEST"
    /// Your keyholder answered about the switch, or someone new has your key.
    static let switchNewsCategories: Set<String> = ["KEY_SWITCH_DECIDED", "KEY_SWITCHED"]
    static var heartbeatTaskID: String { "\(Bundle.main.bundleIdentifier ?? "com.keyholder.app").heartbeat" }

    static func configureCategories() {
        // authenticationRequired: nobody approves from someone else's lock screen.
        let approve5 = UNNotificationAction(identifier: Action.approve5, title: String(localized: "Give 5 min"),
                                            options: [.authenticationRequired])
        let approve15 = UNNotificationAction(identifier: Action.approve15, title: String(localized: "Give 15 min"),
                                             options: [.authenticationRequired])
        let approve60 = UNNotificationAction(identifier: Action.approve60, title: String(localized: "Give 1 hour"),
                                             options: [.authenticationRequired])
        let deny = UNNotificationAction(identifier: Action.deny, title: String(localized: "Say no"),
                                        options: [.authenticationRequired, .destructive])
        let category = UNNotificationCategory(identifier: unlockRequestCategory,
                                              actions: [approve5, approve15, approve60, deny],
                                              intentIdentifiers: [], options: [])

        let approveApps = UNNotificationAction(identifier: Action.approveApps, title: String(localized: "Approve"),
                                               options: [.authenticationRequired])
        let denyApps = UNNotificationAction(identifier: Action.denyApps, title: String(localized: "Say no"),
                                            options: [.authenticationRequired, .destructive])
        let appChange = UNNotificationCategory(identifier: appChangeRequestCategory,
                                               actions: [approveApps, denyApps],
                                               intentIdentifiers: [], options: [])
        let approveAllowance = UNNotificationAction(identifier: Action.approveAllowance, title: String(localized: "Approve"),
                                                    options: [.authenticationRequired])
        let denyAllowance = UNNotificationAction(identifier: Action.denyAllowance, title: String(localized: "Say no"),
                                                 options: [.authenticationRequired, .destructive])
        let allowance = UNNotificationCategory(identifier: allowanceRequestCategory,
                                               actions: [approveAllowance, denyAllowance],
                                               intentIdentifiers: [], options: [])
        let approveSwitch = UNNotificationAction(identifier: Action.approveSwitch, title: String(localized: "Let them switch"),
                                                 options: [.authenticationRequired])
        let denySwitch = UNNotificationAction(identifier: Action.denySwitch, title: String(localized: "Say no"),
                                              options: [.authenticationRequired, .destructive])
        let keySwitch = UNNotificationCategory(identifier: switchRequestCategory,
                                               actions: [approveSwitch, denySwitch],
                                               intentIdentifiers: [], options: [])
        UNUserNotificationCenter.current().setNotificationCategories([category, appChange, allowance, keySwitch])
    }

    static func requestPermissionAndRegister() async {
        let granted = (try? await UNUserNotificationCenter.current()
            .requestAuthorization(options: [.alert, .sound, .badge])) ?? false
        if granted {
            await MainActor.run { UIApplication.shared.registerForRemoteNotifications() }
        }
    }

    static func scheduleBackgroundHeartbeat() {
        let request = BGAppRefreshTaskRequest(identifier: heartbeatTaskID)
        request.earliestBeginDate = Date().addingTimeInterval(4 * 3600)
        try? BGTaskScheduler.shared.submit(request)
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        Theme.applyAppearance()
        // TestFlight build 24 had a website test with its own settings
        // store. Cleared here so a site left blocked there doesn't stay blocked.
        ManagedSettingsStore(named: ManagedSettingsStore.Name("keyholder.websitetest")).clearAllSettings()
        Task.detached(priority: .utility) { Self.clearHabitTest() }
        UNUserNotificationCenter.current().delegate = self
        PushRegistrar.configureCategories()
        // Also for background launches (a push, a background refresh), where no view appears.
        Task { @MainActor in AppState.shared.start() }

        BGTaskScheduler.shared.register(forTaskWithIdentifier: PushRegistrar.heartbeatTaskID, using: nil) { task in
            PushRegistrar.scheduleBackgroundHeartbeat()
            let work = Task { @MainActor in
                // Launched in the background, nothing has loaded the session yet.
                await AppState.shared.waitUntilReady()
                await AppState.shared.refresh()
                task.setTaskCompleted(success: true)
            }
            task.expirationHandler = { work.cancel() }
        }
        return true
    }

    /// TestFlight builds 31 to 36 had a habit test. Where it was on, iOS keeps
    /// counting for it after an update: stopped here, with its numbers and any
    /// message still waiting.
    private nonisolated static func clearHabitTest() {
        MonitorScheduler.stopRetired()
        if let group = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: SharedConfig.appGroupID) {
            try? FileManager.default.removeItem(at: group.appendingPathComponent("HabitTest", isDirectory: true))
        }
        let center = UNUserNotificationCenter.current()
        center.getPendingNotificationRequests { requests in
            let ids = requests.map(\.identifier).filter { $0.hasPrefix("habit.") }
            if !ids.isEmpty { center.removePendingNotificationRequests(withIdentifiers: ids) }
        }
    }

    func application(_ application: UIApplication,
                     didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        let token = deviceToken.map { String(format: "%02x", $0) }.joined()
        Task { @MainActor in await AppState.shared.registerDevice(apnsToken: token) }
    }

    func application(_ application: UIApplication,
                     didFailToRegisterForRemoteNotificationsWithError error: Error) {
        // Simulator or missing entitlement; the app still works through pull-to-refresh and realtime.
    }

    /// Silent/background delivery: keep the device in step with the server.
    func application(_ application: UIApplication,
                     didReceiveRemoteNotification userInfo: [AnyHashable: Any],
                     fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void) {
        Task { @MainActor in
            await AppState.shared.waitUntilReady()
            await AppState.shared.refresh()
            completionHandler(.newData)
        }
    }

    /// Foreground delivery: show the banner and refresh.
    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        // The same change usually arrives over realtime too: one refresh for both.
        Task { @MainActor in AppState.shared.refreshSoon() }
        completionHandler([.banner, .sound, .list])
    }

    /// Tap or quick action.
    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let userInfo = response.notification.request.content.userInfo
        let action = response.actionIdentifier
        Task { @MainActor in
            await AppState.shared.handleNotification(userInfo: userInfo, actionIdentifier: action)
            completionHandler()
        }
    }
}
