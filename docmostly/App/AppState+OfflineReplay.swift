import Foundation

/// What one replay pass has learned so far.
private struct OfflineReplayPass {
    let context: OfflineReplayContext
    /// Set when the server could not be reached, so trying again at once is pointless.
    var isServerUnreachable = false
    var attemptedRecordIDs: Set<String> = []
    /// Pages with a change that is still queued. Later changes to them wait, so they arrive in order.
    var blockedPageIDs: Set<String> = []
    var commentIDMappings: [String: String] = [:]
}

extension AppState {
    /// Starts sending queued changes if one is due and no pass is running.
    func scheduleOfflineQueueReconciliation() {
        guard offlineReplayTask == nil, let nextOfflineReplayAt, nextOfflineReplayAt <= .now else { return }

        // The request of a cancelled pass can still reach the server, so two passes never send at the same time.
        let previousPass = latestOfflineReplayTask
        let passID = UUID()
        offlineReplayID = passID
        let task = Task { [weak self] in
            await previousPass?.value
            if Task.isCancelled == false {
                await self?.replayOfflineMutations()
            }
            // A cancelled pass can finish after the next one was scheduled, and must not clear that one's handle.
            guard let self, offlineReplayID == passID else { return }
            offlineReplayTask = nil
        }
        offlineReplayTask = task
        latestOfflineReplayTask = task
    }

    func cancelOfflineReplay() {
        offlineReplayTask?.cancel()
        offlineReplayTask = nil
        offlineReplayID = nil
    }

    private func replayOfflineMutations() async {
        guard let session = sessionClient, let cacheScope else { return }
        var pass = OfflineReplayPass(context: OfflineReplayContext(
            session: session,
            scope: cacheScope,
            workspaceID: currentUser?.workspace.id
        ))

        do {
            while try await replayNextBatch(in: &pass) {}
        } catch {
            guard session.isCurrent else { return }
            statusMessage = error.localizedDescription
        }
        guard session.isCurrent else { return }
        offlineReplayFailureCount = pass.isServerUnreachable ? offlineReplayFailureCount + 1 : 0
        await refreshOfflineMutationCount()
    }

    /// Sends the queued changes this pass has not tried yet. Returns whether to look for more.
    private func replayNextBatch(in pass: inout OfflineReplayPass) async throws -> Bool {
        let records = try await offlineQueueContents(scope: pass.scope).records
        pass.blockedPageIDs = Set(
            records.filter { pass.attemptedRecordIDs.contains($0.id) }.compactMap(\.payload.pageID)
        )
        var hasAttempted = false

        for record in records where pass.attemptedRecordIDs.contains(record.id) == false {
            guard pass.session.isCurrent, Task.isCancelled == false else { return false }
            if let pageID = record.payload.pageID, pass.blockedPageIDs.contains(pageID) {
                continue
            }
            guard record.isDue(at: .now) else {
                pass.block(record)
                continue
            }
            hasAttempted = true
            pass.attemptedRecordIDs.insert(record.id)
            guard try await replay(recordID: record.id, in: &pass) else { return false }
        }
        return hasAttempted
    }

    /// Sends one change and updates the queue. Returns false when the pass has to stop.
    private func replay(recordID: String, in pass: inout OfflineReplayPass) async throws -> Bool {
        // An edit made during this pass may have replaced the change, or a sent comment changed the ID in it.
        guard let record = try await offlineMutation(id: recordID, scope: pass.scope) else { return true }
        // Another account may have signed in while the change was read.
        guard pass.session.isCurrent, Task.isCancelled == false else { return false }
        let payload = record.payload.replacingCommentIDs(pass.commentIDMappings)

        do {
            switch try await send(record, payload: payload, in: &pass) {
            case .sent:
                try await removeOfflineMutation(id: record.id, scope: pass.scope)
                guard pass.session.isCurrent else { return false }
                pendingOfflineMutationCount = max(0, pendingOfflineMutationCount - 1)
            case .settled:
                pendingOfflineMutationCount = max(0, pendingOfflineMutationCount - 1)
            case .keep:
                pass.block(record)
            }
            return true
        } catch {
            guard pass.session.isCurrent else { return false }
            return try await handleReplayFailure(error, record: record, in: &pass)
        }
    }

    private func handleReplayFailure(
        _ error: any Error,
        record: OfflineMutationRecord,
        in pass: inout OfflineReplayPass
    ) async throws -> Bool {
        switch OfflineMutationReplayFailureDisposition(error: error, payload: record.payload) {
        case .stopWithoutMutation:
            recordRequestFailure(error)
            pass.isServerUnreachable = Self.isCancellation(error) == false
            return false
        case .dropRecord:
            try await removeOfflineMutation(id: record.id, scope: pass.scope)
            guard pass.session.isCurrent else { return false }
            removeOfflineProjection(record.payload)
            statusMessage = "Dropped queued offline change: \(error.localizedDescription)"
            return true
        case .retainForRetry:
            pass.block(record)
            try await markOfflineMutationFailed(
                id: record.id,
                scope: pass.scope,
                message: error.localizedDescription
            )
            guard pass.session.isCurrent else { return false }
            recordRequestFailure(error)
            return OfflineMutationReplayFailureDisposition.stopsReplay(after: error) == false
        }
    }

    private func send(
        _ record: OfflineMutationRecord,
        payload: OfflineMutationPayload,
        in pass: inout OfflineReplayPass
    ) async throws -> OfflineReplayOutcome {
        let session = pass.session
        switch payload {
        case .updatePageMetadata(let pageId, let title, let baseTitle):
            return try await replayPageUpdate(
                pageId: pageId,
                title: title,
                baseTitle: baseTitle,
                queuedDocument: nil,
                in: pass.context
            )
        case .updatePageCRDT(let pageId, let title, let document, _, let baseTitle),
                .updatePage(let pageId, let title, let document, let baseTitle, _):
            return try await replayPageUpdate(
                pageId: pageId,
                title: title,
                baseTitle: baseTitle,
                queuedDocument: document,
                in: pass.context
            )
        case .createComment:
            if let mapping = try await replayCommentCreation(
                payload,
                record: record,
                in: pass.context
            ) {
                pass.commentIDMappings[mapping.localID] = mapping.serverID
            }
            return .settled
        case .resolveComment(let commentId, let pageId, let resolved):
            let comment: DocmostComment = try await session.send(.resolveComment(
                commentId: commentId,
                pageId: pageId,
                resolved: resolved
            ))
            applyReplayedComment(comment)
        case .addPageLabels(let pageId, let labels):
            pageLabelsByID[pageId] = try await session.send(.addPageLabels(pageId: pageId, names: labels.map(\.name)))
        case .removePageLabel(let pageId, let labelId):
            try await session.sendVoid(.removePageLabel(pageId: pageId, labelId: labelId))
            pageLabelsByID[pageId]?.removeAll { $0.id == labelId }
        case .addFavorite, .removeFavorite, .watchPage, .unwatchPage, .watchSpace, .unwatchSpace:
            try await replayEngagement(payload, using: session)
        case .movePage(let pageId, let parentPageId, let position):
            try await session.sendVoid(.movePage(pageId: pageId, parentPageId: parentPageId, position: position))
        case .movePageToSpace(let pageId, let spaceId):
            try await session.sendVoid(.movePageToSpace(pageId: pageId, spaceId: spaceId))
        }
        return .sent
    }
}

private extension OfflineReplayPass {
    var session: SessionAPIClient {
        context.session
    }

    var scope: CacheScope {
        context.scope
    }

    mutating func block(_ record: OfflineMutationRecord) {
        if let pageID = record.payload.pageID {
            blockedPageIDs.insert(pageID)
        }
    }
}
