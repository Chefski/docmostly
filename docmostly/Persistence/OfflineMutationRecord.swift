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
    let settledCommentID: String?

    /// Whether the server turned this change down, as opposed to it still waiting for its first answer.
    var hasFailed: Bool {
        nextAttemptAt != nil
    }

    var settledComment: SettledComment? {
        guard let settledCommentID, case .createComment(let localID, let pageID, _, _, _, _, _) = payload else {
            return nil
        }
        return SettledComment(pageID: pageID, localID: localID, serverID: settledCommentID)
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

/// A comment that was sent, although its page may still be marked with the local ID.
nonisolated struct SettledComment: Equatable, Sendable {
    let pageID: String
    let localID: String
    let serverID: String
}

nonisolated struct OfflineMutationQueueContents: Equatable, Sendable {
    var records: [OfflineMutationRecord] = []
    var unreadable: [UnreadableOfflineMutation] = []
    /// Page edits that are never sent, and whose document is removed at the next launch.
    var discarded: [OfflineMutationRecord] = []
    var settledComments: [SettledComment] = []
}

nonisolated enum OfflineMutationBackoff {
    static let initialDelay: TimeInterval = 60
    static let maximumDelay: TimeInterval = 6 * 60 * 60

    static func delay(afterAttempt attemptCount: Int) -> TimeInterval {
        let doublings = min(max(attemptCount - 1, 0), 16)
        return min(initialDelay * Double(1 << doublings), maximumDelay)
    }
}
