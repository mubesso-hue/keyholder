import Foundation
import Testing
import UserNotifications
@testable import Keyholder

/// The clock the emergency unlock relies on when the phone is offline: it must
/// never say the wait is over early, whatever the date in Settings says.
@Suite("A clock that Settings can't move")
struct TrustedClockTests {
    private let anchorTime = Date(timeIntervalSince1970: 1_800_000_000)

    @Test("Time passes with the continuous clock, not the wall clock")
    func followsContinuousClock() {
        let anchor = TrustedClock.Anchor(serverTime: anchorTime, continuous: 1_000)
        let now = TrustedClock.earliestNow(anchor: anchor, continuous: 1_000 + 3_600)
        #expect(now == anchorTime.addingTimeInterval(3_600))
    }

    @Test("A wait that is over is over")
    func deadlinePassed() {
        let anchor = TrustedClock.Anchor(serverTime: anchorTime, continuous: 1_000)
        let deadline = anchorTime.addingTimeInterval(24 * 3_600)
        #expect(TrustedClock.hasPassed(deadline, anchor: anchor, tolerance: 60, continuous: 1_000 + 24 * 3_600))
        #expect(TrustedClock.hasPassed(deadline, anchor: anchor, tolerance: 60, continuous: 1_000 + 24 * 3_600 - 30))
    }

    @Test("A wait that isn't over is not, however far the date was moved")
    func deadlineNotPassed() {
        let anchor = TrustedClock.Anchor(serverTime: anchorTime, continuous: 1_000)
        let deadline = anchorTime.addingTimeInterval(24 * 3_600)
        #expect(!TrustedClock.hasPassed(deadline, anchor: anchor, tolerance: 60, continuous: 1_000 + 3_600))
    }

    @Test("After a reboot nothing is assumed")
    func rebootIsUnknown() {
        let anchor = TrustedClock.Anchor(serverTime: anchorTime, continuous: 50_000)
        #expect(TrustedClock.earliestNow(anchor: anchor, continuous: 120) == nil)
        #expect(!TrustedClock.hasPassed(anchorTime, anchor: anchor, tolerance: 60, continuous: 120))
    }

    @Test("Long after a reboot the estimate is early, never late")
    func afterRebootIsEarly() {
        // Anchored 50 000 s after boot, then rebooted, now 60 000 s after the new boot:
        // at least 10 000 s have passed, really more.
        let anchor = TrustedClock.Anchor(serverTime: anchorTime, continuous: 50_000)
        let now = TrustedClock.earliestNow(anchor: anchor, continuous: 60_000)
        #expect(now == anchorTime.addingTimeInterval(10_000))
    }

    @Test("Without an anchor nothing is assumed")
    func noAnchor() {
        #expect(!TrustedClock.hasPassed(anchorTime, anchor: nil, tolerance: 60, continuous: 1))
    }

    @Test("A date moved in Settings is noticed, either way, and the day comes from the trusted time")
    func movedDate() {
        let anchor = TrustedClock.Anchor(serverTime: anchorTime, continuous: 1_000)
        let real = anchorTime.addingTimeInterval(3_600)
        let forward = real.addingTimeInterval(24 * 3_600)
        let back = real.addingTimeInterval(-24 * 3_600)
        #expect(TrustedClock.looksMoved(wall: forward, anchor: anchor, continuous: 4_600))
        #expect(TrustedClock.looksMoved(wall: back, anchor: anchor, continuous: 4_600))
        #expect(TrustedClock.now(wall: forward, anchor: anchor, continuous: 4_600) == real)
    }

    @Test("Ordinary drift, or no anchor, leaves the phone's clock alone")
    func clockNotMoved() {
        let anchor = TrustedClock.Anchor(serverTime: anchorTime, continuous: 1_000)
        let wall = anchorTime.addingTimeInterval(3_600 + 20)
        #expect(!TrustedClock.looksMoved(wall: wall, anchor: anchor, continuous: 4_600))
        #expect(TrustedClock.now(wall: wall, anchor: anchor, continuous: 4_600) == wall)
        #expect(!TrustedClock.looksMoved(wall: wall, anchor: nil, continuous: 4_600))
        // Right after a reboot the counter is below the anchor's: unknown, so not moved.
        #expect(!TrustedClock.looksMoved(wall: wall, anchor: anchor, continuous: 10))
    }

    @Test("The server's Date header is read")
    func httpDate() {
        let date = TrustedClock.date(httpHeader: "Tue, 08 Dec 2026 06:40:00 GMT")
        #expect(date == ISO8601DateFormatter().date(from: "2026-12-08T06:40:00Z"))
        #expect(TrustedClock.date(httpHeader: "nonsense") == nil)
    }
}

@Suite("Who may lock")
struct AccessStateTests {
    private func access(enforced: Bool = true, hasAccess: Bool, active: Bool? = nil,
                        source: AccessState.Source, status: AccessState.Status? = nil,
                        product: String? = nil, expires: Date? = nil, willRenew: Bool = true) -> AccessState {
        AccessState(enforced: enforced, hasAccess: hasAccess, active: active ?? hasAccess, source: source,
                    status: status, productId: product, expiresAt: expires, willRenew: willRenew)
    }

    private func decode(_ json: String) throws -> AccessState {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(AccessState.self, from: Data(json.utf8))
    }

    @Test("Nobody is held back while the server isn't asking for Keyholder Plus")
    func notEnforced() {
        #expect(access(enforced: false, hasAccess: true, active: false, source: .none).canLock)
    }

    @Test("Enforced: a subscription, a trial, lifetime or a grant opens locking")
    func enforced() {
        #expect(!access(hasAccess: false, source: .none).canLock)
        #expect(!access(hasAccess: false, source: .none, status: .expired).canLock)
        #expect(access(hasAccess: true, source: .subscription, status: .trial).canLock)
        #expect(access(hasAccess: true, source: .lifetime, status: .active).canLock)
        #expect(access(hasAccess: true, source: .grant).canLock)
    }

    @Test("A source or status this build doesn't know reads as nothing")
    func unknownValues() throws {
        let decoded = try decode(#"{"enforced":true,"has_access":false,"active":false,"source":"something_new","status":"paused","product_id":null,"expires_at":null,"will_renew":false}"#)
        #expect(decoded.source == .none)
        #expect(decoded.status == .unknown)
        #expect(!decoded.canLock)
    }

    @Test("An older server's reply still decodes")
    func olderServer() throws {
        let decoded = try decode(#"{"enforced":false,"has_access":true,"kind":"none","product_id":null,"expires_at":null,"auto_renew":false}"#)
        #expect(decoded.canLock)
        #expect(decoded.source == .none)
        #expect(decoded.status == nil)
        #expect(!decoded.hasPlus)
    }

    @Test("Paid for, renewing, ended")
    func flags() {
        #expect(access(hasAccess: true, source: .lifetime, status: .active).hasPlus)
        #expect(!access(hasAccess: true, source: .grant).hasPlus)
        #expect(access(hasAccess: true, source: .subscription, status: .active).isRenewingSubscription)
        #expect(!access(hasAccess: true, source: .subscription, status: .active, willRenew: false).isRenewingSubscription)
        #expect(access(hasAccess: false, source: .none, status: .expired).hasEnded)
        #expect(access(hasAccess: false, source: .none, status: .refunded).hasEnded)
        #expect(!access(hasAccess: false, source: .none).hasEnded)
    }

    @Test("The plan line says what is true")
    func summary() {
        #expect(access(hasAccess: false, source: .none).summary == "Not subscribed")
        #expect(access(hasAccess: false, source: .none, status: .expired).summary == "Ended")
        #expect(access(hasAccess: false, source: .none, status: .refunded).summary == "Refunded")
        #expect(access(hasAccess: true, source: .grant).summary == "Free access")
        #expect(access(hasAccess: true, source: .lifetime, status: .active, product: "keyholder.lifetime.a").summary == "Lifetime")
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(access(hasAccess: true, source: .subscription, status: .trial, expires: date).summary.hasPrefix("Free trial · ends"))
        #expect(access(hasAccess: true, source: .subscription, status: .trial, expires: date, willRenew: false).summary.hasPrefix("Free trial · stops"))
        #expect(access(hasAccess: true, source: .subscription, status: .active, product: "keyholder.plus.annual.a", expires: date).summary.hasPrefix("Yearly · renews"))
        #expect(access(hasAccess: true, source: .subscription, status: .active, product: "keyholder.plus.monthly.a", expires: date, willRenew: false).summary.hasPrefix("Monthly · ends"))
        #expect(access(hasAccess: true, source: .subscription, status: .billingIssue, product: "keyholder.plus.monthly.a", expires: date).summary == "Monthly · payment problem")
    }
}

@Suite("Invite links")
struct InviteLinkTests {
    @Test("The app's own link carries the code")
    func customScheme() {
        #expect(InviteLink.code(from: URL(string: "keyholder://invite/abcd2345")!) == "ABCD2345")
    }

    @Test("Other links are not invites")
    func otherLinks() {
        #expect(InviteLink.code(from: URL(string: "keyholder://settings")!) == nil)
        #expect(InviteLink.code(from: URL(string: "https://example.com/invite/ABCD2345")!) == nil)
    }

    @Test("Codes are cleaned of anything but letters and digits")
    func cleaning() {
        #expect(InviteLink.clean(" ab-cd 23/45 ") == "ABCD2345")
        #expect(InviteLink.clean("ABCDEFGHJKLMNPQRSTUVWXYZ").count == 16)
    }
}

@Suite("The page over a locked app")
struct ShieldPageTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test("Time to use comes before anything else")
    func timeFirst() {
        #expect(ShieldPage.current(mode: .selected, creditLeft: 720, savedCredit: 0, askedAt: now, now: now)
                == .timeReady(seconds: 720, saved: false))
        #expect(ShieldPage.current(mode: .allExcept, creditLeft: 0, savedCredit: 600, askedAt: nil, now: now)
                == .timeReady(seconds: 600, saved: true))
    }

    @Test("A clock the notification helper heard of is time to use, after a focus time")
    func clockHeardOf() {
        let until = now.addingTimeInterval(900)
        #expect(ShieldPage.current(mode: .allExcept, creditLeft: 0, savedCredit: 0, askedAt: now, clockUntil: until, now: now)
                == .timeReady(seconds: 900, saved: false))
        #expect(ShieldPage.current(mode: .allExcept, creditLeft: 0, savedCredit: 0, askedAt: nil,
                                   clockUntil: now.addingTimeInterval(-1), now: now) == .locked)
        let focus = now.addingTimeInterval(600)
        #expect(ShieldPage.current(mode: .allExcept, creditLeft: 0, savedCredit: 0, askedAt: nil,
                                   focusUntil: focus, clockUntil: until, now: now) == .focus(until: focus))
    }

    @Test("Less than a minute is not offered")
    func scraps() {
        #expect(ShieldPage.current(mode: .selected, creditLeft: 40, savedCredit: 40, askedAt: nil, now: now) == .locked)
    }

    @Test("A request shows as waiting for an hour")
    func waiting() {
        let asked = now.addingTimeInterval(-600)
        #expect(ShieldPage.current(mode: .selected, creditLeft: 0, savedCredit: 0, askedAt: asked, now: now) == .asked(at: asked))
        #expect(ShieldPage.current(mode: .selected, creditLeft: 0, savedCredit: 0,
                                   askedAt: now.addingTimeInterval(-3700), now: now) == .locked)
    }

    @Test("A page still saying Use my time once it's used up doesn't ask the keyholder")
    func outlivedItsTime() {
        #expect(!ShieldPage.locked.asks(afterOfferingTime: true))
        #expect(ShieldPage.locked.asks(afterOfferingTime: false))
        #expect(!ShieldPage.asked(at: now).asks(afterOfferingTime: false))
        #expect(!ShieldPage.timeReady(seconds: 720, saved: false).asks(afterOfferingTime: true))
        #expect(ShieldPage.timeReady(seconds: 720, saved: true).offersTime)
        #expect(!ShieldPage.locked.offersTime)
        let text = ShieldPage.locked.text(holder: "Sarah", notice: "Your time is over. You can ask for more.")
        #expect(text.subtitle == "Your time is over. You can ask for more.")
        #expect(text.primary == "Ask Sarah")
    }

    @Test("Title, one line and the buttons: nothing else")
    func words() {
        let locked = ShieldPage.locked.text(holder: "Sarah")
        #expect(locked.primary == "Ask Sarah")
        #expect(locked.subtitle == "Sarah holds the key to this app.")

        let ready = ShieldPage.timeReady(seconds: 720, saved: false).text(holder: "Sarah")
        #expect(ready.title == "You have 12 min")
        #expect(ready.subtitle == "Sarah gave you time until midnight.")
        #expect(ready.primary == "Use my time")
    }

    @Test("A name too long for the button is left out of it, and stays in the line",
          arguments: ["Grand-mère Marie ❤️", "Marie-Antoinette", "WWWWWWWWWW", String(repeating: "a", count: 40)])
    func longName(_ name: String) {
        let locked = ShieldPage.locked.text(holder: name)
        #expect(locked.primary == "Ask for time")
        #expect(locked.subtitle == "\(name) holds the key to this app.")
    }

    @Test("Everyday names stay on the button", arguments: ["Sam", "Sarah", "Caroline", "Marc ❤️"])
    func shortName(_ name: String) {
        #expect(ShieldPage.locked.text(holder: name).primary == "Ask \(name)")
    }

    @Test("What the last press came to replaces the line")
    func notice() {
        let text = ShieldPage.asked(at: now).text(holder: "Sarah", notice: "No answer yet. Checked at 14:07.", emergencyEnds: "30/11, 14:00")
        #expect(text.subtitle.hasPrefix("No answer yet. Checked at 14:07."))
        #expect(text.subtitle.contains("emergency unlock ends 30/11, 14:00"))
        #expect(ShieldPage.asked(at: now).text(holder: "Sarah", notice: "No answer yet.").subtitle == "No answer yet.")
    }

    @Test("Minutes read naturally")
    func minutes() {
        #expect(ShieldPage.minutes(59) == "1 min")
        #expect(ShieldPage.minutes(3600) == "1 h")
        #expect(ShieldPage.minutes(3900) == "1 h 5 min")
    }
}

/// A phone that never hears its lock ended (no notifications, app not opened)
/// lets go when it checks in. Anything less than a clear answer keeps the lock.
@Suite("Time heard of from a notification")
struct GivenTimeNewsTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let block = "9D812E98-0000-4000-8000-000000000001"

    private func answer(_ values: [String: Any]) -> [String: Any] {
        ["ok": true, "active": true, "block_id": block.lowercased()].merging(values) { _, new in new }
    }

    @Test("Picked apps: what's left, what's used and when it ends")
    func pickedApps() throws {
        let news = try #require(GivenTimeNews(answer([
            "credit_seconds": 300, "credit_used_seconds": 1200, "credit_expires_at": 1_800_050_000.0,
            "unlock_until": NSNull(), "waiting": false,
        ]), blockID: block, now: now))
        #expect(news.left == 300)
        #expect(news.used == 1200)
        #expect(news.saysExpiry)
        #expect(news.expiresAt == Date(timeIntervalSince1970: 1_800_050_000))
        #expect(news.clockUntil == nil)
        #expect(news.waiting == false)
    }

    @Test("Everything-except: a clock that runs; one that's over is nothing")
    func clock() throws {
        let running = try #require(GivenTimeNews(answer(["unlock_until": 1_800_000_900.0]), blockID: block, now: now))
        #expect(running.clockUntil == now.addingTimeInterval(900))
        // Time saved went into it: nothing is left to offer when it ends.
        #expect(running.left == 0)
        let over = try #require(GivenTimeNews(answer(["unlock_until": 1_799_999_000.0]), blockID: block, now: now))
        #expect(over.clockUntil == nil)
    }

    @Test("Nothing about another block, no lock, or no answer worth reading")
    func notOurs() {
        #expect(GivenTimeNews(answer(["credit_seconds": 300]), blockID: UUID().uuidString, now: now) == nil)
        #expect(GivenTimeNews(answer(["credit_seconds": 300]), blockID: nil, now: now) == nil)
        #expect(GivenTimeNews(["ok": true, "active": false], blockID: block, now: now) == nil)
        #expect(GivenTimeNews([:], blockID: block, now: now) == nil)
    }
}

@Suite("How much time can be asked for or given")
struct UnlockDurationTests {
    @Test("From 5 minutes, offered first, to 24 hours")
    func limits() {
        #expect(UnlockDuration.presets.first == .minutes(5))
        #expect(UnlockDuration.custom(5).minutes() == 5)
        #expect(UnlockDuration.custom(0).minutes() == 5)
        #expect(UnlockDuration.custom(2000).minutes() == 1440)
        #expect(UnlockDuration.minutes(5).label == "5 min")
    }

    @Test("Five minutes are counted minute by minute, and shut a minute after they could be used up")
    func counted() {
        #expect(UsageMarks.marks(minutes: 5) == [1, 2, 3, 4])
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(GivenTime.checkTime(left: 300, now: now) == now.addingTimeInterval(360))
    }
}

@Suite("Letting go of a lock the server has ended")
struct LockEndedTests {
    @Test("Only a clear answer ends it")
    func clearAnswerOnly() {
        #expect(ShieldUnlock.saysEnded(["ok": true, "active": false]))
        #expect(!ShieldUnlock.saysEnded(["ok": true, "active": true, "block_id": "x"]))
        #expect(!ShieldUnlock.saysEnded(["ok": true]))
        #expect(!ShieldUnlock.saysEnded(["active": false]))
        #expect(!ShieldUnlock.saysEnded(["error": "refused"]))
        #expect(!ShieldUnlock.saysEnded(nil))
    }
}

/// The home screen offers to turn notifications on only when iOS has said it
/// was never asked. Before iOS has answered, the offer used to flash.
@Suite("Offering notifications")
struct NotificationOfferTests {
    @Test("Nothing is offered until iOS has answered")
    func unknown() {
        #expect(!AppState.offersNotifications(nil, someoneToHearFrom: true))
    }

    @Test("Offered when never asked, once there is someone to hear from")
    func neverAsked() {
        #expect(AppState.offersNotifications(.notDetermined, someoneToHearFrom: true))
        #expect(!AppState.offersNotifications(.notDetermined, someoneToHearFrom: false))
    }

    @Test("Not offered after an answer", arguments: [UNAuthorizationStatus.authorized, .denied, .provisional])
    func answered(status: UNAuthorizationStatus) {
        #expect(!AppState.offersNotifications(status, someoneToHearFrom: true))
    }
}

@Suite("Home on a short screen")
struct ShortScreenTests {
    /// The height between the status bar and the home bar.
    private static func isShort(_ height: CGFloat) -> Bool { HomeScene.Layout.isShort(pageHeight: height) }

    @Test("Words go on cards on iPhone SE and mini")
    func short() {
        #expect(Self.isShort(647))
        #expect(Self.isShort(728))
    }

    @Test("Not on iPhone 14, 15 and XR, nor before the page has a height")
    func tall() {
        #expect(!Self.isShort(763))
        #expect(!Self.isShort(759))
        #expect(!Self.isShort(814))
        #expect(!Self.isShort(0))
    }
}

@Suite("A no on the home page")
struct RefusalTests {
    private static let paris: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Paris")!
        return calendar
    }()
    /// 25 December 2026, 15:00 in Paris.
    private let answered = Date(timeIntervalSince1970: 1_798_207_200)

    private func request(_ status: RequestStatus, kind: RequestKind? = .time) -> UnlockRequest {
        UnlockRequest(id: UUID(), blockId: UUID(), requesterId: UUID(), holderId: UUID(), requestedMinutes: 30,
                      status: status, decision: nil, approvedMinutes: nil, unlockUntil: nil,
                      createdAt: answered.addingTimeInterval(-600), decidedAt: answered, kind: kind, change: nil)
    }

    @Test("It shows until midnight")
    func untilMidnight() {
        let no = request(.denied)
        #expect(no.isRefused(onTheDayOf: answered.addingTimeInterval(60), calendar: Self.paris))
        #expect(no.isRefused(onTheDayOf: answered.addingTimeInterval(8 * 3_600), calendar: Self.paris))
        #expect(!no.isRefused(onTheDayOf: answered.addingTimeInterval(10 * 3_600), calendar: Self.paris))
    }

    @Test("Only for a no, and only about time")
    func onlyRefusals() {
        for status in [RequestStatus.pending, .approved, .cancelled, .expired] {
            #expect(!request(status).isRefused(onTheDayOf: answered, calendar: Self.paris))
        }
        #expect(!request(.denied, kind: .apps).isRefused(onTheDayOf: answered, calendar: Self.paris))
        #expect(request(.denied, kind: nil).isRefused(onTheDayOf: answered, calendar: Self.paris))
    }
}
