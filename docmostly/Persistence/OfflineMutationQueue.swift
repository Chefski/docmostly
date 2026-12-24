import Foundation
import SwiftData

nonisolated enum OfflinePageUpdateSupersessionResult: Equatable, Sendable {
    case superseded
    case newerPendingUpdatePreserved
}

nonisolated enum OfflinePageUpdateAcknowledgementResult: Equatable, Sendable {
    case noPendingUpdate
    case acknowledged
    case newerPendingUpdatePreserved
}

nonisolated final class OfflineMutationQueue {
    private let context: ModelContext
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    init(context: ModelContext) {
        self.context = context
    }

    @discardableResult
    func enqueue(
        _ payload: OfflineMutationPayload,
        scope: CacheScope,
        deliveryCheck: CommentDeliveryCheck? = nil
    ) throws -> OfflineMutationRecord {
        let payload = try preservingOldestPageUpdateBase(in: payload, scope: scope)
        let payloadData = try encoder.encode(payload)
        let replacementOrder = try removeCoalescedMutation(for: payload, scope: scope)
        let replayOrder = if let replacementOrder {
            replacementOrder
        } else {
            try nextReplayOrder(scope: scope)
        }
        let mutation = QueuedOfflineMutation(
            payload: payload,
            scope: scope,
            payloadData: payloadData,
            replayOrder: replayOrder
        )
        mutation.deliveryCheckData = try deliveryCheck.map(encoder.encode)
        context.insert(mutation)
        try context.save()
        return try record(from: mutation)
    }

    func acknowledgePendingPageUpdate(
        pageId: String,
        snapshotCapturedAt: Date,
        scope: CacheScope
    ) throws -> OfflinePageUpdateAcknowledgementResult {
        let coalescingKey = "\(OfflineMutationKind.updatePage.rawValue):\(pageId)"
        let serverBaseURL = scope.serverBaseURL
        let userID = scope.userID
        let descriptor = FetchDescriptor<QueuedOfflineMutation>(
            predicate: #Predicate { mutation in
                mutation.cacheServerBaseURL == serverBaseURL &&
                    mutation.cacheUserID == userID &&
                    mutation.coalescingKey == coalescingKey
            }
        )
        let matches = try context.fetch(descriptor).filter(isReadable)
        guard matches.isEmpty == false else { return .noPendingUpdate }
        guard matches.allSatisfy({ $0.createdAt <= snapshotCapturedAt }) else {
            return .newerPendingUpdatePreserved
        }

        for mutation in matches {
            context.delete(mutation)
        }
        try context.save()
        return .acknowledged
    }

    func removePendingPageLabel(pageId: String, localId: String, scope: CacheScope) throws {
        try updatePendingMutations(scope: scope) { payload in
            guard case .addPageLabels(let queuedPageId, let labels) = payload, queuedPageId == pageId else {
                return .unchanged
            }

            let filteredLabels = labels.filter { $0.id != localId }
            guard filteredLabels.count != labels.count else {
                return .unchanged
            }
            guard filteredLabels.isEmpty == false else {
                return .delete
            }
            return .replace(.addPageLabels(pageId: pageId, labels: filteredLabels))
        }
    }

    func replaceQueuedInlineCommentID(localId: String, serverId: String, scope: CacheScope) throws {
        try updatePendingMutations(scope: scope) { payload in
            let replacement = payload.replacingCommentIDs([localId: serverId])
            return replacement == payload ? .unchanged : .replace(replacement)
        }
    }

    /// The changes waiting to be sent, oldest first. Rows that cannot be decoded are left out.
    func pending(scope: CacheScope) throws -> [OfflineMutationRecord] {
        try contents(scope: scope).records
    }

    func contents(scope: CacheScope) throws -> OfflineMutationQueueContents {
        let serverBaseURL = scope.serverBaseURL
        let userID = scope.userID
        let descriptor = FetchDescriptor<QueuedOfflineMutation>(
            predicate: #Predicate { mutation in
                mutation.cacheServerBaseURL == serverBaseURL && mutation.cacheUserID == userID
            },
            sortBy: [
                SortDescriptor(\.replayOrder),
                SortDescriptor(\.createdAt)
            ]
        )
        return try context.fetch(descriptor).reduce(into: OfflineMutationQueueContents()) { contents, mutation in
            if let record = try? record(from: mutation) {
                if let settledComment = record.settledComment {
                    contents.settledComments.append(settledComment)
                } else if record.discardedAt == nil {
                    contents.records.append(record)
                } else {
                    contents.discarded.append(record)
                }
            } else {
                contents.unreadable.append(
                    UnreadableOfflineMutation(id: mutation.id, createdAt: mutation.createdAt)
                )
            }
        }
    }

    /// The change as it is now, or nil when it was sent, removed, replaced or discarded.
    func record(id: String, scope: CacheScope) throws -> OfflineMutationRecord? {
        guard let mutation = try mutation(id: id, scope: scope),
              mutation.discardedAt == nil, mutation.settledCommentID == nil else { return nil }
        return try record(from: mutation)
    }

    func remove(id: String, scope: CacheScope) throws {
        guard let mutation = try mutation(id: id, scope: scope) else { return }
        context.delete(mutation)
        try context.save()
    }

    /// Records that this change could not be sent and when to try it again.
    func markFailed(id: String, scope: CacheScope, message: String, at date: Date = .now) throws {
        guard let mutation = try mutation(id: id, scope: scope) else { return }
        // Earlier versions counted attempts without ever waiting between them.
        mutation.attemptCount = mutation.nextAttemptAt == nil ? 1 : mutation.attemptCount + 1
        mutation.lastErrorMessage = message
        mutation.nextAttemptAt = date.addingTimeInterval(
            OfflineMutationBackoff.delay(afterAttempt: mutation.attemptCount)
        )
        mutation.updatedAt = date
        try context.save()
    }

    /// Makes a failed change due now. It keeps its error until it was sent.
    func resetBackoff(id: String, scope: CacheScope) throws {
        guard let mutation = try mutation(id: id, scope: scope), mutation.nextAttemptAt != nil else { return }
        mutation.attemptCount = 0
        mutation.nextAttemptAt = .distantPast
        try context.save()
    }

    func setDiscarded(at date: Date?, id: String, scope: CacheScope) throws {
        guard let mutation = try mutation(id: id, scope: scope) else { return }
        mutation.discardedAt = date
        // The page is still sent if the user goes on editing it, but then without the title they gave up.
        if date != nil, let record = try? record(from: mutation),
           case .updatePageMetadata(let pageID, _, let baseTitle?) = record.payload {
            mutation.payloadData = try encoder.encode(OfflineMutationPayload.updatePageMetadata(
                pageId: pageID, title: baseTitle, baseTitle: baseTitle
            ))
        }
        try context.save()
    }

    /// Pass nil when the server is known not to have the comment.
    func setDeliveryCheck(_ deliveryCheck: CommentDeliveryCheck?, id: String, scope: CacheScope) throws {
        guard let mutation = try mutation(id: id, scope: scope) else { return }
        mutation.deliveryCheckData = try deliveryCheck.map { try encoder.encode($0) }
        try context.save()
    }

    /// Takes a comment out of the queue because the server has it as `serverID`.
    ///
    /// The same save makes sure that no other queued comment is taken for the same one on the server, and puts the
    /// new ID into queued pages. An inline comment that the editor marked itself leaves its two IDs behind.
    func settleComment(id: String, as serverID: String, scope: CacheScope) throws {
        guard let mutation = try mutation(id: id, scope: scope) else { return }
        guard case .createComment(
            let localID, let pageID, _, _, let type, let selection, let yjsSelection
        ) = try record(from: mutation).payload else { return }

        for other in try mutations(ofKind: .createComment, scope: scope) where other.id != id {
            guard let record = try? record(from: other), record.payload.pageID == pageID,
                  let deliveryCheck = record.deliveryCheck else { continue }
            other.deliveryCheckData = try encoder.encode(deliveryCheck.excluding(serverID))
        }
        if type == .inline, yjsSelection == nil, serverID != localID {
            mutation.settledCommentID = serverID
            mutation.updatedAt = .now
            mutation.payloadData = try encoder.encode(OfflineMutationPayload.createComment(
                localId: localID, pageId: pageID, content: "", plainText: "", type: type,
                selection: selection, yjsSelection: nil
            ))
        } else {
            context.delete(mutation)
        }
        try replaceQueuedInlineCommentID(localId: localID, serverId: serverID, scope: scope)
        try context.save()
    }

    /// Forgets the IDs of comments that were sent before `date`, when no editor can still add their marks.
    func removeSettledComments(before date: Date, exceptOnPages pageIDs: Set<String>, scope: CacheScope) throws {
        for mutation in try mutations(ofKind: .createComment, scope: scope)
        where mutation.settledCommentID != nil && mutation.updatedAt < date {
            if let pageID = try? record(from: mutation).payload.pageID, pageIDs.contains(pageID) { continue }
            context.delete(mutation)
        }
        try context.save()
    }

    private func mutations(ofKind kind: OfflineMutationKind, scope: CacheScope) throws -> [QueuedOfflineMutation] {
        let serverBaseURL = scope.serverBaseURL
        let userID = scope.userID
        let kindRaw = kind.rawValue
        return try context.fetch(FetchDescriptor<QueuedOfflineMutation>(
            predicate: #Predicate { mutation in
                mutation.cacheServerBaseURL == serverBaseURL &&
                    mutation.cacheUserID == userID &&
                    mutation.kindRaw == kindRaw
            }
        ))
    }

    private func removeCoalescedMutation(for payload: OfflineMutationPayload, scope: CacheScope) throws -> Int? {
        guard let coalescingKey = payload.coalescingKey else { return nil }

        let serverBaseURL = scope.serverBaseURL
        let userID = scope.userID
        let descriptor = FetchDescriptor<QueuedOfflineMutation>(
            predicate: #Predicate { mutation in
                mutation.cacheServerBaseURL == serverBaseURL &&
                    mutation.cacheUserID == userID &&
                    mutation.coalescingKey == coalescingKey
            }
        )
        // A row this version cannot read may hold something the new change does not replace.
        let matches = try context.fetch(descriptor).filter(isReadable)
        let replayOrder = matches.map(\.replayOrder).min()
        for mutation in matches {
            context.delete(mutation)
        }
        return replayOrder
    }

    private func preservingOldestPageUpdateBase(
        in payload: OfflineMutationPayload,
        scope: CacheScope
    ) throws -> OfflineMutationPayload {
        guard payload.kind == .updatePage, let coalescingKey = payload.coalescingKey else { return payload }

        let serverBaseURL = scope.serverBaseURL
        let userID = scope.userID
        let descriptor = FetchDescriptor<QueuedOfflineMutation>(
            predicate: #Predicate { mutation in
                mutation.cacheServerBaseURL == serverBaseURL &&
                    mutation.cacheUserID == userID &&
                    mutation.coalescingKey == coalescingKey
            },
            sortBy: [SortDescriptor(\.createdAt)]
        )
        guard let existingPayload = try context.fetch(descriptor).lazy
            .compactMap({ try? self.record(from: $0).payload })
            .first else {
            return payload
        }

        switch payload {
        case .updatePageMetadata(let pageId, let title, let baseTitle):
            // A queued body edit saw a title without changing it, so the new title starts from its own base.
            if case .updatePageMetadata(_, let queuedTitle, let queuedBaseTitle) = existingPayload,
               queuedTitle == queuedBaseTitle {
                return .updatePageMetadata(pageId: pageId, title: title, baseTitle: baseTitle ?? queuedBaseTitle)
            }
            return .updatePageMetadata(
                pageId: pageId,
                title: title,
                baseTitle: existingPayload.pageUpdateBaseTitle
            )
        case .updatePage(let pageId, let title, let document, _, let baseDocument):
            let oldestBaseDocument = if case .updatePage(_, _, _, _, let document) = existingPayload {
                document
            } else {
                baseDocument
            }
            return .updatePage(
                pageId: pageId,
                title: title,
                document: document,
                baseTitle: existingPayload.pageUpdateBaseTitle,
                baseDocument: oldestBaseDocument
            )
        case .updatePageCRDT(let pageId, let title, let document, let stateUpdate, _):
            return .updatePageCRDT(
                pageId: pageId,
                title: title,
                document: document,
                stateUpdate: stateUpdate,
                baseTitle: existingPayload.pageUpdateBaseTitle
            )
        default:
            return payload
        }
    }

    private enum PendingMutationUpdate {
        case unchanged
        case replace(OfflineMutationPayload)
        case delete
    }

    private enum PreparedPendingMutationUpdate {
        case replace(payloadData: Data, kindRaw: String, coalescingKey: String?)
        case delete
    }

    private func updatePendingMutations(
        scope: CacheScope,
        transform: (OfflineMutationPayload) throws -> PendingMutationUpdate
    ) throws {
        let serverBaseURL = scope.serverBaseURL
        let userID = scope.userID
        let descriptor = FetchDescriptor<QueuedOfflineMutation>(
            predicate: #Predicate { mutation in
                mutation.cacheServerBaseURL == serverBaseURL && mutation.cacheUserID == userID
            }
        )
        let mutations = try context.fetch(descriptor)
        var changes: [(mutation: QueuedOfflineMutation, update: PreparedPendingMutationUpdate)] = []

        for mutation in mutations {
            guard let payload = try? record(from: mutation).payload else { continue }
            switch try transform(payload) {
            case .unchanged:
                continue
            case .replace(let replacement):
                let payloadData = try encoder.encode(replacement)
                changes.append((
                    mutation,
                    .replace(
                        payloadData: payloadData,
                        kindRaw: replacement.kind.rawValue,
                        coalescingKey: replacement.coalescingKey
                    )
                ))
            case .delete:
                changes.append((mutation, .delete))
            }
        }

        guard changes.isEmpty == false else { return }
        for change in changes {
            switch change.update {
            case .replace(let payloadData, let kindRaw, let coalescingKey):
                change.mutation.kindRaw = kindRaw
                change.mutation.coalescingKey = coalescingKey
                change.mutation.payloadData = payloadData
                change.mutation.updatedAt = Date.now
            case .delete:
                context.delete(change.mutation)
            }
        }
        try context.save()
    }

    private func nextReplayOrder(scope: CacheScope) throws -> Int {
        let serverBaseURL = scope.serverBaseURL
        let userID = scope.userID
        var descriptor = FetchDescriptor<QueuedOfflineMutation>(
            predicate: #Predicate { mutation in
                mutation.cacheServerBaseURL == serverBaseURL && mutation.cacheUserID == userID
            },
            sortBy: [SortDescriptor(\.replayOrder, order: .reverse)]
        )
        descriptor.fetchLimit = 1
        return (try context.fetch(descriptor).first?.replayOrder ?? -1) + 1
    }

    private func mutation(id: String, scope: CacheScope) throws -> QueuedOfflineMutation? {
        let mutationID = id
        let serverBaseURL = scope.serverBaseURL
        let userID = scope.userID
        var descriptor = FetchDescriptor<QueuedOfflineMutation>(
            predicate: #Predicate { mutation in
                mutation.id == mutationID &&
                    mutation.cacheServerBaseURL == serverBaseURL &&
                    mutation.cacheUserID == userID
            }
        )
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }

    private func record(from mutation: QueuedOfflineMutation) throws -> OfflineMutationRecord {
        guard let kind = OfflineMutationKind(rawValue: mutation.kindRaw) else {
            throw APIError.connectionFailed("Queued offline change has an unknown operation type.")
        }

        return OfflineMutationRecord(
            id: mutation.id,
            scope: CacheScope(serverBaseURL: mutation.cacheServerBaseURL, userID: mutation.cacheUserID),
            kind: kind,
            payload: try decoder.decode(OfflineMutationPayload.self, from: mutation.payloadData),
            createdAt: mutation.createdAt,
            updatedAt: mutation.updatedAt,
            replayOrder: mutation.replayOrder,
            attemptCount: mutation.attemptCount,
            lastErrorMessage: mutation.lastErrorMessage,
            nextAttemptAt: mutation.nextAttemptAt,
            // Without a readable check nothing on the server can be taken for this comment, so it is sent.
            deliveryCheck: mutation.deliveryCheckData.flatMap { data in
                try? decoder.decode(CommentDeliveryCheck.self, from: data)
            },
            discardedAt: mutation.discardedAt,
            settledCommentID: mutation.settledCommentID
        )
    }

    private func isReadable(_ mutation: QueuedOfflineMutation) -> Bool {
        (try? record(from: mutation)) != nil
    }
}

nonisolated extension OfflineMutationQueue {
    func removeCoalescedMutations(for payload: OfflineMutationPayload, scope: CacheScope) throws {
        _ = try removeCoalescedMutation(for: payload, scope: scope)
        try context.save()
    }
}

nonisolated private extension OfflineMutationPayload {
    var pageUpdateBaseTitle: String? {
        switch self {
        case .updatePageMetadata(_, _, let baseTitle),
                .updatePage(_, _, _, let baseTitle, _),
                .updatePageCRDT(_, _, _, _, let baseTitle):
            baseTitle
        default:
            nil
        }
    }
}
