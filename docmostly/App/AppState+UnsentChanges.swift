import Foundation

extension AppState {
    /// Sends a change that failed earlier again, now.
    func retryUnsentChange(id: String) async throws {
        guard let cacheScope else { return }
        // A pass that is running may already have skipped this change.
        let generation = sessionGeneration
        await offlineReplayTask?.value
        guard generation == sessionGeneration else { throw CancellationError() }
        if let offlineQueueRepository {
            try await offlineQueueRepository.resetBackoff(id: id, scope: cacheScope)
        } else {
            try offlineQueue?.resetBackoff(id: id, scope: cacheScope)
        }
        guard generation == sessionGeneration else { throw CancellationError() }
        await refreshOfflineMutationCount()
        scheduleOfflineQueueReconciliation()
        await offlineReplayTask?.value
    }

    /// Removes a queued change and what belongs to it from this device. The caller has asked for confirmation.
    ///
    /// A page that was opened since launch keeps its edits until the next one, see `discardEdits(to:queuedAs:scope:)`.
    func discardUnsentChange(id: String) async throws {
        // Everything that says whose change this is, read before another account can sign in.
        guard let cacheScope else { return }
        let workspaceID = currentUser?.workspace.id
        let generation = sessionGeneration

        await pauseOfflineReplayForCollaborativeResolution()
        guard generation == sessionGeneration else { throw CancellationError() }
        defer {
            if generation == sessionGeneration {
                scheduleOfflineQueueReconciliation()
            }
        }

        // A change that cannot be read has no record, and only its row to remove.
        let record = try? await offlineMutation(id: id, scope: cacheScope)
        guard generation == sessionGeneration else { throw CancellationError() }
        if let documentStore, let workspaceID, let record, record.kind == .updatePage,
           let pageID = record.payload.pageID {
            let key = DocumentStoreKey(
                serverBaseURL: cacheScope.serverBaseURL,
                userID: cacheScope.userID,
                workspaceID: workspaceID,
                pageID: pageID
            )
            try await documentStore.discardEdits(to: key, queuedAs: id, scope: cacheScope)
        } else {
            try await removeOfflineMutation(id: id, scope: cacheScope)
        }

        guard generation == sessionGeneration else { return }
        if let record {
            removeOfflineProjection(record.payload)
        }
        await refreshOfflineMutationCount()
    }

    /// Removes pages whose edits were discarded earlier. Runs before pages can be opened in this session.
    func finishDiscardingPageEdits() async {
        guard let documentStore, let cacheScope, let workspaceID = currentUser?.workspace.id else { return }
        let generation = sessionGeneration
        do {
            try await documentStore.finishDiscards(scope: cacheScope, workspaceID: workspaceID)
        } catch {
            guard generation == sessionGeneration else { return }
            statusMessage = error.localizedDescription
        }
    }

    /// Queues edits that an earlier version left on this device without sending them.
    func queueStrandedPageEdits() async {
        guard let session = sessionClient, let documentStore, let cacheScope,
              let workspaceID = currentUser?.workspace.id else { return }
        do {
            let queuedPageIDs = try await documentStore.queueStrandedEdits(scope: cacheScope, workspaceID: workspaceID)
            guard session.isCurrent, queuedPageIDs.isEmpty == false else { return }
            await refreshOfflineMutationCount()
        } catch {
            guard session.isCurrent else { return }
            statusMessage = error.localizedDescription
        }
    }
}
