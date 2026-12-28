#if DEBUG
import Foundation
import PhotosUI
import SwiftUI

/// More of the store screenshots' made-up story, in Debug builds only, so the
/// UI tests can photograph every page and every situation (`PagesUITests`):
///
///     -StoreShot home -PageState emergency          a situation on the home screen
///     -StoreShot home -PageOpen settings            a page or sheet, open
///     -PageHolder "Grand-mère Marie ❤️"             another name for the keyholder
///     -ScreenTimeAllowed                            as if Screen Time access was given
///     -PageAllowance 45                             45 minutes a day on the Daily allowance page (off without it)
///     -PageHeavy                                    a lot more screen time on the statistics page
///     -PageReport                                   something another process draws, in place of that page's report
///     -PageBareReport                               the same, without what keeps its touches in the app
///
/// No account, no network, nothing blocked.
enum PageCheck {
    /// What's different from the story in StoreShots.swift.
    enum Situation: String {
        /// Just signed up: nobody holds your key, you hold nobody's.
        case nobody
        /// Someone holds your key and you aren't locked.
        case ready
        /// Not locked, with a streak that can still be kept.
        case grace
        /// Asked for 30 minutes, no answer yet.
        case waiting
        /// Asked for time, and the answer was no.
        case refused
        /// Everything-except: time running, and time saved for later.
        case open, saved
        /// The emergency unlock is running; or the wait after Keyholder Plus ended.
        case emergency, plusEnded
        /// The free trial ends today.
        case trial
        /// The phone hasn't checked in for a while.
        case quiet
        /// The person you hold asks for time, for apps and for more allowance.
        case requests
        /// The person you hold has 25 minutes left of the time you gave.
        case given
        /// iOS hasn't been asked about notifications.
        case offer
        /// Switching keyholders: asked, agreed, handed back, invite sent, refused,
        /// no answer, and someone new has the key (locked, then not locked).
        case switchAsked, switchYes, switchHandedBack, switchSent, switchNo, switchSilent, switchDone, switchDoneOpen
        /// The end of the 7 days: the last day, the invite out for a key handed
        /// back, nobody accepted, and the lock that ended with it.
        case switchLastDay, switchSentBack, switchRanOut, switchReleased
        /// Not locked, with the invite for the next keyholder out.
        case switchReady
        /// The person you hold asks to switch, or is choosing someone new: you
        /// said yes, or you wanted to stop.
        case switchAsks, switchLeaves, switchLeavesBack
    }

    static var situation: Situation? {
        UserDefaults.standard.string(forKey: "PageState").flatMap(Situation.init(rawValue:))
    }

    static let screenTimeAllowed = StoreShot.current != nil
        && ProcessInfo.processInfo.arguments.contains("-ScreenTimeAllowed")

    /// The allowance the Daily allowance page starts from, on picked apps.
    static func setAllowance() {
        SharedStore.allowanceDays = nil
        SharedStore.allowanceMinutes = UserDefaults.standard.integer(forKey: "PageAllowance")
        if SharedStore.allowanceMinutes > 0 { SharedStore.blockMode = .selected }
    }

    static let heavy = ProcessInfo.processInfo.arguments.contains("-PageHeavy")

    static let bareReport = ProcessInfo.processInfo.arguments.contains("-PageBareReport")
    static let report = bareReport || ProcessInfo.processInfo.arguments.contains("-PageReport")

    /// The sheet `-PageOpen` names, if it names one.
    static func sheet(_ snapshot: Snapshot) -> AppState.Sheet? {
        switch UserDefaults.standard.string(forKey: "PageOpen") {
        case "lock": return .lock
        case "breakGlass": return .breakGlass
        case "invite": return .invite
        case "accept": return .accept(code: nil)
        case "editApps": return .editApps
        case "allowance": return .allowance
        case "switch": return .switchKeyholder
        case "switchInvite": return .switchInvite
        case "invited": return .accept(code: "7KQM2XRB")
        default: return nil
        }
    }

    /// `-PageOpen home`: the home screen itself, whatever the scene would open on it.
    static var staysHome: Bool { UserDefaults.standard.string(forKey: "PageOpen") == "home" }

    /// The page `-PageOpen` names, if it names one.
    static func path(_ snapshot: Snapshot) -> [AppState.Route]? {
        switch UserDefaults.standard.string(forKey: "PageOpen") {
        case "keys": return [.keys]
        case "settings": return [.settings]
        case "account": return [.settings, .account]
        case "feedback": return [.settings, .feedback]
        case "statistics": return [.statistics]
        default: return nil
        }
    }

    /// The invite behind any code: from someone already locked, or not.
    static func invite(code: String) -> InvitePreview {
        InvitePreview(code: code, mode: .holdMine, inviterId: UUID(), inviterName: "Robin", usable: true,
                      alreadyLocked: situation != .nobody)
    }

    /// The refused request, in the situation that has one.
    static func refusal(in snapshot: Snapshot, now: Date) -> UnlockRequest? {
        guard situation == .refused, let block = snapshot.block, let holder = snapshot.keyholder else { return nil }
        return UnlockRequest(id: UUID(), blockId: block.id, requesterId: snapshot.me.id, holderId: holder.profile.id,
                             requestedMinutes: 30, status: .denied, decision: .denied, approvedMinutes: nil,
                             unlockUntil: nil, createdAt: now.addingTimeInterval(-600),
                             decidedAt: now.addingTimeInterval(-60), kind: .time, change: nil)
    }

    /// The story in the situation asked for. Changed as JSON: the models are
    /// what the server sends, and stay constants in the app.
    static func changed(_ snapshot: Snapshot, now: Date) -> Snapshot {
        let holderName = UserDefaults.standard.string(forKey: "PageHolder")
        guard situation != nil || holderName != nil,
              let data = try? JSONEncoder().encode(snapshot),
              var story = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return snapshot }

        func at(hours: Double) -> Double { now.addingTimeInterval(hours * 3_600).timeIntervalSinceReferenceDate }
        func change(_ key: String, _ values: [String: Any]) {
            var part = story[key] as? [String: Any] ?? [:]
            part.merge(values) { _, new in new }
            story[key] = part
        }
        func ask(_ values: [String: Any]) -> [String: Any] {
            var request: [String: Any] = [
                "id": "5A000000-0000-4000-8000-000000000051",
                "blockId": "5A000000-0000-4000-8000-000000000011",
                "requesterId": "5A000000-0000-4000-8000-000000000001",
                "holderId": "5A000000-0000-4000-8000-000000000002",
                "status": "pending", "createdAt": at(hours: -0.2),
            ]
            request.merge(values) { _, new in new }
            return request
        }

        func keySwitch(_ status: String, _ values: [String: Any] = [:]) -> [String: Any] {
            var it: [String: Any] = [
                "id": "5A000000-0000-4000-8000-000000000061", "status": status, "askedBy": "locked", "quiet": false,
                "createdAt": at(hours: -0.1), "expiresAt": at(hours: status == "pending" ? 23.9 : 167),
            ]
            it.merge(values) { _, new in new }
            return it
        }
        let invite: [String: Any] = ["code": "7KQM2XRB", "expiresAt": at(hours: 167)]
        func holdKey(_ name: String) {
            guard var keyholder = story["keyholder"] as? [String: Any],
                  var profile = keyholder["profile"] as? [String: Any] else { return }
            profile["displayName"] = name
            keyholder["profile"] = profile
            story["keyholder"] = keyholder
        }
        func heldSwitch(_ value: [String: Any]) {
            guard var held = story["held"] as? [[String: Any]], !held.isEmpty else { return }
            held[0]["keySwitch"] = value
            story["held"] = held
        }

        if let holderName { holdKey(holderName) }

        switch situation {
        case nil: break
        case .switchAsked: story["mySwitch"] = keySwitch("pending")
        case .switchYes: story["mySwitch"] = keySwitch("approved")
        case .switchHandedBack: story["mySwitch"] = keySwitch("approved", ["askedBy": "holder"])
        case .switchSent: story["mySwitch"] = keySwitch("approved", ["invite": invite])
        case .switchNo: story["mySwitch"] = keySwitch("denied", ["closedAt": at(hours: -0.1)])
        case .switchSilent: story["mySwitch"] = keySwitch("expired", ["closedAt": at(hours: -0.1)])
        case .switchLastDay: story["mySwitch"] = keySwitch("approved", ["askedBy": "holder", "expiresAt": at(hours: 20)])
        case .switchSentBack: story["mySwitch"] = keySwitch("approved", ["askedBy": "holder", "invite": invite])
        case .switchRanOut: story["mySwitch"] = keySwitch("ran_out", ["closedAt": at(hours: -0.1)])
        case .switchReleased:
            story["keyholder"] = nil
            story["block"] = nil
            // `StreakState.isOnGrace` reads the phone's own clock, not the story's.
            change("streak", ["graceUntil": Date().addingTimeInterval(23 * 3_600).timeIntervalSinceReferenceDate])
        case .switchDone, .switchDoneOpen:
            story["mySwitch"] = keySwitch("done", ["closedAt": at(hours: -0.1)])
            holdKey("Robin")
            if situation == .switchDoneOpen { story["block"] = nil }
        case .switchReady:
            story["block"] = nil
            story["mySwitch"] = keySwitch("approved", ["quiet": true, "invite": invite])
        case .switchAsks: heldSwitch(keySwitch("pending"))
        case .switchLeaves: heldSwitch(keySwitch("approved"))
        case .switchLeavesBack: heldSwitch(keySwitch("approved", ["askedBy": "holder"]))
        case .given:
            guard var held = story["held"] as? [[String: Any]], var block = held.first?["block"] as? [String: Any] else { break }
            block["creditSeconds"] = 1_500
            held[0]["block"] = block
            story["held"] = held
        case .nobody:
            story["keyholder"] = nil
            story["block"] = nil
            story["held"] = [Any]()
            story["streak"] = ["pausedSeconds": 0, "bestSeconds": 0]
            change("access", ["hasAccess": false, "active": false, "source": "none", "willRenew": false])
        case .ready, .offer:
            story["block"] = nil
        case .refused:
            break // Not in the snapshot: see refusal(in:now:).
        case .grace:
            story["block"] = nil
            // `StreakState.isOnGrace` reads the phone's own clock, not the story's.
            change("streak", ["graceUntil": Date().addingTimeInterval(20 * 3_600).timeIntervalSinceReferenceDate])
        case .waiting:
            story["myPendingRequest"] = ask(["requestedMinutes": 30, "kind": "time"])
        case .open:
            change("block", ["mode": "all_except", "allowedCount": 6, "unlockUntil": at(hours: 0.4)])
        case .saved:
            change("block", ["mode": "all_except", "allowedCount": 6, "creditSeconds": 900])
        case .emergency:
            change("block", ["breakGlassStartedAt": at(hours: -1), "breakGlassEndsAt": at(hours: 23)])
        case .plusEnded:
            change("block", ["breakGlassStartedAt": at(hours: -1), "breakGlassEndsAt": at(hours: 23), "plusEndedWait": true])
            change("access", ["hasAccess": false, "active": false, "status": "expired", "willRenew": false])
        case .trial:
            change("access", ["status": "trial", "expiresAt": at(hours: 5)])
        case .quiet:
            change("block", ["verified": false])
        case .requests:
            guard var held = story["held"] as? [[String: Any]], !held.isEmpty else { break }
            held[0]["pendingAppChange"] = ask([
                "id": "5A000000-0000-4000-8000-000000000052", "kind": "apps",
                "change": ["mode": "selected", "openedApps": 2, "openedCategories": 1, "openedWebsites": 3],
            ])
            held[0]["pendingAllowance"] = ask(["id": "5A000000-0000-4000-8000-000000000053", "minutes": 60])
            story["held"] = held
        }

        guard let edited = try? JSONSerialization.data(withJSONObject: story),
              let changed = try? JSONDecoder().decode(Snapshot.self, from: edited) else {
            fatalError("PageCheck: the made-up situation \(situation?.rawValue ?? "") doesn't match the models")
        }
        return changed
    }
}

/// Stands in for the screen time report, which the simulator never starts.
/// The photo picker is drawn by another process too, and takes touches the same way.
struct OtherProcess: View {
    @MainActor private static var started = 0
    /// The first one started is 1: one that stayed keeps its number.
    @State private var number = 0

    var body: some View {
        PhotosPicker(selection: .constant([]), matching: .images) { EmptyView() }
            .photosPickerStyle(.inline)
            .photosPickerAccessoryVisibility(.hidden)
            .overlay { Text(verbatim: "Report \(number)") }
            .onAppear {
                guard number == 0 else { return }
                Self.started += 1
                number = Self.started
            }
    }
}
#endif
