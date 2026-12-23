import Foundation

nonisolated struct OfflineMutationRecord: Identifiable, Equatable, Sendable {
    let id: String
    let scope: CacheScope
    let kind: OfflineMutationKind
    let payload: OfflineMutationPayload
    let createdAt: Date
    let updatedAt: Date
    let replayOrder: Int
    let attemptCount: Int
    let lastErrorMessage: String?
    let nextAttemptAt: Date?
    let deliveryCheck: CommentDeliveryCheck?
    let discardedAt: Date?

    /// Whether the server turned this change down, as opposed to it still waiting for its first answer.
    var hasFailed: Bool {
        nextAttemptAt != nil
    }

    func isDue(at date: Date) -> Bool {
        guard let nextAttemptAt else { return true }
        // A time further away than any backoff means the clock was moved.
        return nextAttemptAt <= date || nextAttemptAt > date.addingTimeInterval(OfflineMutationBackoff.maximumDelay)
    }
}

/// A queued change this version cannot decode. It is kept until the user discards it.
nonisolated struct UnreadableOfflineMutation: Identifiable, Equatable, Sendable {
    let id: String
    let createdAt: Date
}

nonisolated struct OfflineMutationQueueContents: Equatable, Sendable {
    var records: [OfflineMutationRecord] = []
    var unreadable: [UnreadableOfflineMutation] = []
    /// Page edits that are never sent, and whose document is removed at the next launch.
    var discarded: [OfflineMutationRecord] = []
}

nonisolated enum OfflineMutationBackoff {
    static let initialDelay: TimeInterval = 60
    static let maximumDelay: TimeInterval = 6 * 60 * 60

    static func delay(afterAttempt attemptCount: Int) -> TimeInterval {
        let doublings = min(max(attemptCount - 1, 0), 16)
        return min(initialDelay * Double(1 << doublings), maximumDelay)
    }
}
