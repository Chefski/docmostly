import Foundation
import SwiftData

actor OfflineMutationQueueRepository {
    private let modelContainer: ModelContainer

    init(modelContainer: ModelContainer) {
        self.modelContainer = modelContainer
    }

    @discardableResult
    func enqueue(
        _ payload: OfflineMutationPayload,
        scope: CacheScope,
        deliveryCheck: CommentDeliveryCheck? = nil
    ) throws -> OfflineMutationRecord {
        try queue().enqueue(payload, scope: scope, deliveryCheck: deliveryCheck)
    }

    func pending(scope: CacheScope) throws -> [OfflineMutationRecord] {
        try queue().pending(scope: scope)
    }

    func contents(scope: CacheScope) throws -> OfflineMutationQueueContents {
        try queue().contents(scope: scope)
    }

    func record(id: String, scope: CacheScope) throws -> OfflineMutationRecord? {
        try queue().record(id: id, scope: scope)
    }

    func remove(id: String, scope: CacheScope) throws {
        try queue().remove(id: id, scope: scope)
    }

    func removeCoalescedMutations(for payload: OfflineMutationPayload, scope: CacheScope) throws {
        try queue().removeCoalescedMutations(for: payload, scope: scope)
    }

    func acknowledgePendingPageUpdate(
        pageId: String,
        snapshotCapturedAt: Date,
        scope: CacheScope
    ) throws -> OfflinePageUpdateAcknowledgementResult {
        try queue().acknowledgePendingPageUpdate(
            pageId: pageId,
            snapshotCapturedAt: snapshotCapturedAt,
            scope: scope
        )
    }

    func removePendingPageLabel(pageId: String, localId: String, scope: CacheScope) throws {
        try queue().removePendingPageLabel(pageId: pageId, localId: localId, scope: scope)
    }

    func settleComment(id: String, as serverID: String, scope: CacheScope) throws {
        try queue().settleComment(id: id, as: serverID, scope: scope)
    }

    func removeSettledComments(before date: Date, exceptOnPages pageIDs: Set<String>, scope: CacheScope) throws {
        try queue().removeSettledComments(before: date, exceptOnPages: pageIDs, scope: scope)
    }

    func markFailed(id: String, scope: CacheScope, message: String) throws {
        try queue().markFailed(id: id, scope: scope, message: message)
    }

    func resetBackoff(id: String, scope: CacheScope) throws {
        try queue().resetBackoff(id: id, scope: scope)
    }

    func setDeliveryCheck(_ deliveryCheck: CommentDeliveryCheck?, id: String, scope: CacheScope) throws {
        try queue().setDeliveryCheck(deliveryCheck, id: id, scope: scope)
    }

    private func queue() -> OfflineMutationQueue {
        OfflineMutationQueue(context: ModelContext(modelContainer))
    }
}
