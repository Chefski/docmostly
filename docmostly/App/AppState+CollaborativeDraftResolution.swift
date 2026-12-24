import Foundation

extension AppState {
    func pauseOfflineReplayForCollaborativeResolution() async {
        cancelOfflineReplay()
        await latestOfflineReplayTask?.value
    }

    func discardPendingCollaborativeDraft(
        pageId: String,
        through cutoff: Date
    ) async throws -> OfflinePageUpdateAcknowledgementResult {
        guard let cacheScope else { return .noPendingUpdate }
        let generation = sessionGeneration
        await pauseOfflineReplayForCollaborativeResolution()
        guard generation == sessionGeneration else { throw CancellationError() }

        do {
            let result = try await acknowledgeCollaborativeDraft(
                pageId: pageId,
                through: cutoff,
                scope: cacheScope
            )
            await resumeOfflineReplay(ofSession: generation)
            return result
        } catch {
            await resumeOfflineReplay(ofSession: generation)
            throw error
        }
    }

    func keepPendingCollaborativeDraft(
        pageId: String,
        title: String,
        document: ProseMirrorDocument,
        remoteBaseTitle: String,
        replacingThrough cutoff: Date
    ) async throws -> OfflinePageUpdateSupersessionResult {
        let scope = try requireCacheScope(message: "Offline changes are unavailable until you sign in.")
        let generation = sessionGeneration
        await pauseOfflineReplayForCollaborativeResolution()
        guard generation == sessionGeneration else { throw CancellationError() }

        let acknowledgement = try await acknowledgeCollaborativeDraft(pageId: pageId, through: cutoff, scope: scope)
        guard acknowledgement != .newerPendingUpdatePreserved else {
            return .newerPendingUpdatePreserved
        }
        // The old entry is gone, so its account needs the new one even if it has signed out by now.
        guard try await enqueueOfflineMutation(
            .updatePageMetadata(pageId: pageId, title: title, baseTitle: remoteBaseTitle),
            scope: scope
        ) != nil else {
            throw APIError.connectionFailed("Offline changes are unavailable until local storage is configured.")
        }
        guard generation == sessionGeneration else { throw CancellationError() }
        _ = try await saveLocalEditableDraft(
            pageId: pageId,
            title: title,
            document: document
        )
        await refreshOfflineMutationCount()
        return .superseded
    }

    private func resumeOfflineReplay(ofSession generation: Int) async {
        guard generation == sessionGeneration else { return }
        await refreshOfflineMutationCount()
        scheduleOfflineQueueReconciliation()
    }

    private func acknowledgeCollaborativeDraft(
        pageId: String,
        through cutoff: Date,
        scope: CacheScope
    ) async throws -> OfflinePageUpdateAcknowledgementResult {
        if let offlineQueueRepository {
            return try await offlineQueueRepository.acknowledgePendingPageUpdate(
                pageId: pageId,
                snapshotCapturedAt: cutoff,
                scope: scope
            )
        }

        guard let offlineQueue else { return .noPendingUpdate }
        return try offlineQueue.acknowledgePendingPageUpdate(
            pageId: pageId,
            snapshotCapturedAt: cutoff,
            scope: scope
        )
    }
}
