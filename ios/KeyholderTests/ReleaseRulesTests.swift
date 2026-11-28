import Foundation
import Testing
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
}

@Suite("Who may lock")
struct AccessStateTests {
    private func access(enforced: Bool, hasAccess: Bool, kind: AccessState.Kind,
                        product: String? = nil, expires: Date? = nil, autoRenew: Bool = true) -> AccessState {
        AccessState(enforced: enforced, hasAccess: hasAccess, kind: kind, productId: product,
                    expiresAt: expires, autoRenew: autoRenew)
    }

    @Test("Nobody is held back while the server isn't asking for a subscription")
    func notEnforced() {
        #expect(access(enforced: false, hasAccess: false, kind: .none).canLock)
    }

    @Test("Enforced: a subscription, a free week or a grant opens locking")
    func enforced() {
        #expect(!access(enforced: true, hasAccess: false, kind: .none).canLock)
        #expect(!access(enforced: true, hasAccess: false, kind: .ended).canLock)
        #expect(access(enforced: true, hasAccess: true, kind: .trial).canLock)
        #expect(access(enforced: true, hasAccess: true, kind: .grant).canLock)
    }

    @Test("A kind this build doesn't know reads as none")
    func unknownKind() throws {
        let json = #"{"enforced":true,"has_access":false,"kind":"something_new","product_id":null,"expires_at":null,"auto_renew":false}"#
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let decoded = try decoder.decode(AccessState.self, from: Data(json.utf8))
        #expect(decoded.kind == .none)
        #expect(!decoded.canLock)
    }

    @Test("The plan line says what is true")
    func summary() {
        #expect(access(enforced: true, hasAccess: false, kind: .none).summary == "Not subscribed")
        #expect(access(enforced: true, hasAccess: false, kind: .ended).summary == "Ended")
        #expect(access(enforced: true, hasAccess: true, kind: .grant).summary == "Free access")
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(access(enforced: true, hasAccess: true, kind: .trial, expires: date).summary.hasPrefix("Free week · ends"))
        #expect(access(enforced: true, hasAccess: true, kind: .trial, expires: date, autoRenew: false).summary.hasPrefix("Free week · stops"))
        #expect(access(enforced: true, hasAccess: true, kind: .active, product: "x.plus.yearly", expires: date).summary.hasPrefix("Yearly · renews"))
        #expect(access(enforced: true, hasAccess: true, kind: .active, product: "x.plus.monthly", expires: date, autoRenew: false).summary.hasPrefix("Monthly · ends"))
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
