import Foundation

extension AppState {
    /// How long a page stays available offline after it was last opened or changed.
    static let cachedPageLifetime: TimeInterval = 90 * 24 * 60 * 60
    /// How long the server's IDs of sent comments are kept for marks an editor may still add.
    static let settledCommentLifetime: TimeInterval = 30 * 24 * 60 * 60

    /// Clears what the server can provide again. Queued changes and unsent edits stay, with the pages they belong to.
    func clearCache() async throws {
        cancelScheduledCacheWrites()
        let unsentPages = try await documentStore?.pagesWithUnsentEdits() ?? []
        if let cacheWriter {
            try await cacheWriter.perform([.clearAll(keeping: unsentPages)])
        } else {
            try cacheRepository?.clearAll(keeping: unsentPages)
        }
        try await documentStore?.removeSyncedDocuments()
        await loadSpaces()
    }

    /// Catches up on work earlier versions left behind and removes pages nobody opens. Runs once per session, and
    /// only while the server answers, because removed pages have to be loaded again.
    func startCacheMaintenance() {
        guard cacheMaintenanceTask == nil else { return }
        cacheMaintenanceTask = Task(priority: .utility) { [weak self] in
            // What cannot be corrected now is tried again in the next session.
            try? await self?.finishCommentMarks()
            await self?.queueStrandedPageEdits()
            self?.scheduleOfflineQueueReconciliation()
            // Failing here only means that old rows stay, so there is nothing to tell the user.
            try? await self?.maintainPageCache(now: .now)
        }
    }

    func maintainPageCache(now: Date) async throws {
        guard let cacheWriter, let documentStore, let cacheScope else { return }

        while try await cacheWriter.indexPagesForSearch(limit: 25) > 0 {
            try Task.checkCancellation()
        }
        let removedPageIDs = try await cacheWriter.removePages(
            unusedSince: now.addingTimeInterval(-Self.cachedPageLifetime),
            keeping: documentStore.pagesWithUnsentEdits(),
            scope: cacheScope
        )
        guard removedPageIDs.isEmpty == false else { return }
        try await documentStore.removeSyncedDocuments(ofPages: Set(removedPageIDs.map { pageID in
            CachedPageKey(serverBaseURL: cacheScope.serverBaseURL, userID: cacheScope.userID, pageID: pageID)
        }))
    }
}
