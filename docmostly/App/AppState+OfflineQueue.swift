import Foundation

private struct PendingOfflinePageDraft {
    let title: String
    let document: ProseMirrorDocument?
}

extension AppState {
    func canQueueOfflineMutation(after error: Error) -> Bool {
        if error is CancellationError {
            return false
        }
        if error is OfflinePageUpdateReplayConflict {
            return false
        }

        guard let apiError = error as? APIError else {
            return true
        }

        switch apiError {
        case .connectionFailed, .invalidResponse:
            return true
        case .httpStatus(let status, _):
            return status == 408 || status == 429 || status >= 500
        case .missingData, .decodingFailed, .responseTooLarge:
            return false
        }
    }

    @discardableResult
    func queueOfflineMutation(
        _ payload: OfflineMutationPayload,
        deliveryCheck: CommentDeliveryCheck? = nil
    ) async throws -> OfflineMutationRecord {
        let scope = try requireCacheScope(message: "Offline changes are unavailable until you sign in.")
        let generation = sessionGeneration
        guard let record = try await enqueueOfflineMutation(payload, scope: scope, deliveryCheck: deliveryCheck) else {
            throw APIError.connectionFailed("Offline changes are unavailable until local storage is configured.")
        }
        // The change is safe in its account's queue, but nothing may be shown for it in the next session.
        guard generation == sessionGeneration else { throw CancellationError() }
        await refreshOfflineMutationCount()
        guard generation == sessionGeneration else { throw CancellationError() }
        statusMessage = "Queued offline change. It will sync when the workspace is reachable."
        return record
    }

    /// Reads the queue of the current account and updates everything the app derives from it.
    func refreshOfflineMutationCount() async {
        guard let cacheScope else {
            resetOfflineQueueState()
            return
        }

        let generation = sessionGeneration
        do {
            let contents = try await offlineQueueContents(scope: cacheScope)
            guard generation == sessionGeneration else { return }
            pendingOfflineMutationCount = contents.records.count
            nextOfflineReplayAt = contents.nextReplayDate(at: .now)
            scheduleOfflineReplayWakeUp()
            unsentOfflineChanges = contents.unsentChanges
            applyOfflineProjections(from: contents.records)
        } catch {
            guard generation == sessionGeneration else { return }
            statusMessage = error.localizedDescription
        }
    }

    func resetOfflineQueueState() {
        pendingOfflineMutationCount = 0
        nextOfflineReplayAt = nil
        offlineReplayFailureCount = 0
        cancelOfflineReplayWakeUp()
        unsentOfflineChanges = []
    }

    /// Whether a move has to wait behind queued changes: another move, or any change to the same page.
    func mustQueueMove(ofPage pageID: String) async -> Bool {
        guard pendingOfflineMutationCount > 0, let cacheScope else { return false }
        guard let records = try? await offlineQueueContents(scope: cacheScope).records else { return true }
        return records.contains { record in
            switch record.payload {
            case .movePage, .movePageToSpace: true
            default: record.payload.pageID == pageID
            }
        }
    }

    /// Whether a new comment has to wait behind one that is queued for the same page, so they arrive in order.
    func mustQueueComment(onPage pageID: String) async -> Bool {
        guard let cacheScope else { return false }
        guard let records = try? await offlineQueueContents(scope: cacheScope).records else { return false }
        return records.contains { $0.kind == .createComment && $0.payload.pageID == pageID }
    }

    func saveLocalEditableDraft(
        pageId: String,
        title: String,
        document: ProseMirrorDocument
    ) async throws -> DocmostEditablePage {
        let scope = try requireCacheScope(message: "This page is not cached for offline editing.")
        if let cacheWriter {
            return try await cacheWriter.saveLocalEditableDraft(
                pageId: pageId,
                title: title,
                document: document,
                scope: scope
            )
        }

        guard let cacheRepository else {
            throw APIError.connectionFailed("This page is not cached for offline editing.")
        }
        return try cacheRepository.saveLocalEditableDraft(
            pageId: pageId,
            title: title,
            document: document,
            scope: scope
        )
    }

    /// Shows a queued draft instead of the server's copy. A queue that cannot be read never hides the page.
    func overlayPendingPageUpdate(on page: DocmostEditablePage) async -> DocmostEditablePage {
        guard let cacheScope,
              let records = try? await offlineQueueContents(scope: cacheScope).records else {
            return page
        }
        guard let draft = records.reversed().lazy.compactMap({ record -> PendingOfflinePageDraft? in
            guard let pageID = record.payload.pageID, pageID == page.id || pageID == page.slugId else { return nil }
            switch record.payload {
            case .updatePage(_, let title, let document, _, _), .updatePageCRDT(_, let title, let document, _, _):
                return PendingOfflinePageDraft(title: title, document: document)
            case .updatePageMetadata(_, let title, let baseTitle):
                // A marker for body edits carries the title it saw, which must not hide a newer one.
                return PendingOfflinePageDraft(title: title == baseTitle ? page.title : title, document: nil)
            default:
                return nil
            }
        }).first else {
            return page
        }

        return DocmostEditablePage(
            id: page.id,
            slugId: page.slugId,
            title: draft.title,
            content: draft.document ?? page.content ?? ProseMirrorDocument(),
            icon: page.icon,
            spaceId: page.spaceId,
            createdAt: page.createdAt,
            updatedAt: page.updatedAt,
            permissions: page.permissions,
            creator: page.creator,
            lastUpdatedBy: page.lastUpdatedBy
        )
    }
}

// MARK: - Queue storage

extension AppState {
    /// Adds a change to a specific account's queue, which need not be the one that is signed in.
    @discardableResult
    func enqueueOfflineMutation(
        _ payload: OfflineMutationPayload,
        scope: CacheScope,
        deliveryCheck: CommentDeliveryCheck? = nil
    ) async throws -> OfflineMutationRecord? {
        if let offlineQueueRepository {
            return try await offlineQueueRepository.enqueue(payload, scope: scope, deliveryCheck: deliveryCheck)
        }
        return try offlineQueue?.enqueue(payload, scope: scope, deliveryCheck: deliveryCheck)
    }

    func offlineQueueContents(scope: CacheScope) async throws -> OfflineMutationQueueContents {
        if let offlineQueueRepository {
            return try await offlineQueueRepository.contents(scope: scope)
        }
        return try offlineQueue?.contents(scope: scope) ?? OfflineMutationQueueContents()
    }

    func offlineMutation(id: String, scope: CacheScope) async throws -> OfflineMutationRecord? {
        if let offlineQueueRepository {
            return try await offlineQueueRepository.record(id: id, scope: scope)
        }
        return try offlineQueue?.record(id: id, scope: scope)
    }

    func removeOfflineMutation(id: String, scope: CacheScope) async throws {
        if let offlineQueueRepository {
            try await offlineQueueRepository.remove(id: id, scope: scope)
        } else {
            try offlineQueue?.remove(id: id, scope: scope)
        }
    }

    func removeQueuedOfflineMutation(_ record: OfflineMutationRecord) async throws {
        try await removeOfflineMutation(id: record.id, scope: record.scope)
        await refreshOfflineMutationCount()
    }

    func markOfflineMutationFailed(id: String, scope: CacheScope, message: String) async throws {
        if let offlineQueueRepository {
            try await offlineQueueRepository.markFailed(id: id, scope: scope, message: message)
        } else {
            try offlineQueue?.markFailed(id: id, scope: scope, message: message)
        }
    }

    func saveDeliveryCheck(_ deliveryCheck: CommentDeliveryCheck?, record: OfflineMutationRecord) async throws {
        if let offlineQueueRepository {
            try await offlineQueueRepository.setDeliveryCheck(deliveryCheck, id: record.id, scope: record.scope)
        } else {
            try offlineQueue?.setDeliveryCheck(deliveryCheck, id: record.id, scope: record.scope)
        }
    }

    func settleComment(_ record: OfflineMutationRecord, as serverID: String) async throws {
        if let offlineQueueRepository {
            try await offlineQueueRepository.settleComment(id: record.id, as: serverID, scope: record.scope)
        } else {
            try offlineQueue?.settleComment(id: record.id, as: serverID, scope: record.scope)
        }
    }

    /// Forgets queued changes that `payload` replaces, because the server already has a newer state.
    func removeCoalescedOfflineMutations(for payload: OfflineMutationPayload, scope: CacheScope) async throws {
        if let offlineQueueRepository {
            try await offlineQueueRepository.removeCoalescedMutations(for: payload, scope: scope)
        } else {
            try offlineQueue?.removeCoalescedMutations(for: payload, scope: scope)
        }
    }

    func clearPendingPageUpdate(pageId: String, title: String, document: ProseMirrorDocument) async throws {
        guard let cacheScope else { return }
        try await removeCoalescedOfflineMutations(
            for: .updatePage(pageId: pageId, title: title, document: document),
            scope: cacheScope
        )
        await refreshOfflineMutationCount()
    }

    func removePendingOfflineLabelProjection(pageId: String, labelId: String) async throws {
        guard let cacheScope else { return }
        if let offlineQueueRepository {
            try await offlineQueueRepository.removePendingPageLabel(pageId: pageId, localId: labelId, scope: cacheScope)
        } else {
            try offlineQueue?.removePendingPageLabel(pageId: pageId, localId: labelId, scope: cacheScope)
        }
        await refreshOfflineMutationCount()
    }
}
