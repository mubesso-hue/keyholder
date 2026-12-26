import Foundation
import Testing
@testable import Keyholder

/// What the home page says while a key passes from one keyholder to another.
@Suite("Switching keyholders")
struct KeySwitchTests {
    private let now = Date(timeIntervalSince1970: 1_790_000_000)

    private func keySwitch(_ status: KeySwitch.Status, askedBy: String = "locked", quiet: Bool = false,
                           expiresIn hours: Double? = 24, inviteFor inviteHours: Double? = nil) -> KeySwitch {
        KeySwitch(id: UUID(), status: status, askedBy: askedBy, quiet: quiet, createdAt: now,
                  expiresAt: hours.map { now.addingTimeInterval($0 * 3_600) }, closedAt: nil,
                  invite: inviteHours.map { SwitchInvite(code: "7KQM2XRB", expiresAt: now.addingTimeInterval($0 * 3_600)) })
    }

    @Test("Asked: waiting for a day, then nobody answered")
    func asked() {
        #expect(keySwitch(.pending).note(isLocked: true, at: now) == .waiting)
        #expect(keySwitch(.pending, expiresIn: -0.1).note(isLocked: true, at: now) == .unanswered)
        #expect(keySwitch(.expired, expiresIn: -0.1).note(isLocked: true, at: now) == .unanswered)
    }

    @Test("Agreed: choose who's next, then wait for them")
    func agreed() {
        #expect(keySwitch(.approved).note(isLocked: true, at: now) == .agreed)
        #expect(keySwitch(.approved, inviteFor: 24).note(isLocked: true, at: now) == .sent)
        // The invite ran out, the yes didn't: choose again.
        #expect(keySwitch(.approved, inviteFor: -1).note(isLocked: true, at: now) == .agreed)
    }

    @Test("Nobody accepted in 7 days: it ran out, on this phone's word or the server's")
    func ranOut() {
        #expect(keySwitch(.approved, expiresIn: -1).note(isLocked: true, at: now) == .ranOut)
        #expect(keySwitch(.approved, expiresIn: -1, inviteFor: -1).note(isLocked: true, at: now) == .ranOut)
        #expect(keySwitch(.ranOut, expiresIn: -1).note(isLocked: true, at: now) == .ranOut)
        // Not locked, nobody has to agree: nothing was lost.
        #expect(keySwitch(.ranOut, expiresIn: -1).note(isLocked: false, at: now) == nil)
        #expect(keySwitch(.approved, quiet: true, expiresIn: -1).note(isLocked: false, at: now) == nil)
    }

    @Test("Handed back: 7 days, then the lock ends and there is nothing to say")
    func handedBack() {
        #expect(keySwitch(.approved, askedBy: "holder", expiresIn: 168).note(isLocked: true, at: now) == .handedBack)
        #expect(keySwitch(.approved, askedBy: "holder", expiresIn: 168, inviteFor: 168).note(isLocked: true, at: now) == .sent)
        #expect(keySwitch(.approved, askedBy: "holder", expiresIn: -1).note(isLocked: true, at: now) == nil)
    }

    @Test("The deadline: the day, and the time on the last one")
    func deadline() {
        let far = now.addingTimeInterval(3 * 86_400), near = now.addingTimeInterval(20 * 3_600)
        #expect(!far.deadline(from: now).contains(far.formatted(.dateTime.hour().minute())))
        #expect(near.deadline(from: now).contains(near.formatted(.dateTime.hour().minute())))
    }

    @Test("A no, or no answer, is only news while locked")
    func refused() {
        #expect(keySwitch(.denied).note(isLocked: true, at: now) == .refused)
        #expect(keySwitch(.denied).note(isLocked: false, at: now) == nil)
        #expect(keySwitch(.expired).note(isLocked: false, at: now) == nil)
        #expect(keySwitch(.pending).note(isLocked: false, at: now) == nil)
    }

    @Test("Not locked: nothing to say until there is an invite")
    func notLocked() {
        #expect(keySwitch(.approved, quiet: true).note(isLocked: false, at: now) == nil)
        #expect(keySwitch(.approved, quiet: true, inviteFor: 24).note(isLocked: false, at: now) == .sent)
        #expect(keySwitch(.done).note(isLocked: false, at: now) == .done)
    }

    @Test("Withdrawn, or a state this build doesn't know, says nothing")
    func nothing() throws {
        #expect(keySwitch(.cancelled).note(isLocked: true, at: now) == nil)
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        decoder.dateDecodingStrategy = .iso8601
        let json = #"{"id":"5A000000-0000-4000-8000-000000000061","key_id":"5A000000-0000-4000-8000-000000000021","status":"paused","asked_by":"locked","quiet":false,"created_at":"2026-12-25T10:00:00Z","expires_at":null,"decided_at":null,"closed_at":null}"#
        let decoded = try decoder.decode(KeySwitch.self, from: Data(json.utf8))
        #expect(decoded.status == .other)
        let ranOut = try decoder.decode(KeySwitch.self, from: Data(json.replacingOccurrences(of: "paused", with: "ran_out").utf8))
        #expect(ranOut.status == .ranOut)
        #expect(decoded.note(isLocked: true, at: now) == nil)
        #expect(!decoded.isPending(at: now) && !decoded.isAgreed(at: now))
    }
}
