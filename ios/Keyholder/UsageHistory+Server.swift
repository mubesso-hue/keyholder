import Foundation

extension UsageHistory {
    /// From the server's rows, oldest first.
    init(requests: [UnlockRequest], credit: [CreditEvent], locks: [(id: UUID, start: Date, end: Date?)], now: Date) {
        asks = requests.map(Ask.init)
        self.locks = locks.map { Lock(start: $0.start, end: $0.end) }
        let ends = locks.compactMap { lock in lock.end.map { (lock.id, $0) } }
        uses = Self.uses(from: credit, lockEnds: Dictionary(ends) { $1 }, now: now)
    }
}

extension UsageHistory.Ask {
    init(_ request: UnlockRequest) {
        let answer: Answer = switch request.status {
        case .approved: .yes
        case .denied: .no
        case .pending: .waiting
        case .cancelled: .withdrawn
        case .expired: .unanswered
        }
        self.init(at: request.createdAt, answeredAt: request.decidedAt, holderID: request.holderId,
                  asked: request.requestedMinutes, given: request.approvedMinutes, answer: answer)
    }
}
