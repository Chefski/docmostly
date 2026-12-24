import Foundation
import SwiftData

@Model
final class QueuedOfflineMutation {
    var id: String = ""
    var cacheServerBaseURL: String = ""
    var cacheUserID: String = ""
    var kindRaw: String = ""
    var coalescingKey: String?
    var payloadData: Data = Data()
    var createdAt: Date = Date.now
    var updatedAt: Date = Date.now
    var replayOrder: Int = 0
    var attemptCount: Int = 0
    var lastErrorMessage: String?
    /// When a change that failed by itself is tried again. Nil while it has not failed since it was queued.
    var nextAttemptAt: Date?
    /// An encoded `CommentDeliveryCheck`. Nil while the change cannot have reached the server.
    var deliveryCheckData: Data?
    /// Set when the user discarded a page edit whose document could not be removed yet.
    var discardedAt: Date?
    /// The server's ID of an inline comment that was sent. The row then only remembers which ID replaces the local one
    /// that the editor marked the page with.
    var settledCommentID: String?

    init(
        id: String = UUID().uuidString,
        payload: OfflineMutationPayload,
        scope: CacheScope,
        payloadData: Data,
        replayOrder: Int,
        createdAt: Date = Date.now
    ) {
        self.id = id
        cacheServerBaseURL = scope.serverBaseURL
        cacheUserID = scope.userID
        kindRaw = payload.kind.rawValue
        coalescingKey = payload.coalescingKey
        self.payloadData = payloadData
        self.replayOrder = replayOrder
        self.createdAt = createdAt
        updatedAt = createdAt
    }
}
