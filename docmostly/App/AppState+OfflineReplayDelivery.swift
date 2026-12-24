import Foundation

enum OfflineReplayOutcome {
    case sent
    /// The change was sent and has already left the queue.
    case settled
    /// The change stays queued without having failed, because newer edits to the page still have to follow it.
    case keep
}

/// The account whose changes are being sent. It is fixed when the pass starts, unlike the one that is signed in.
struct OfflineReplayContext {
    let session: SessionAPIClient
    let scope: CacheScope
    let workspaceID: String?

    func documentKey(pageID: String) -> DocumentStoreKey? {
        workspaceID.map { workspaceID in
            DocumentStoreKey(
                serverBaseURL: scope.serverBaseURL,
                userID: scope.userID,
                workspaceID: workspaceID,
                pageID: pageID
            )
        }
    }
}

private enum OfflineBodySynchronization {
    case synchronized
    case newerEditsPending
    case draftBlocked
}

// MARK: - Pages

extension AppState {
    /// Sends a page's unsent body edits and its title. `queuedDocument` is the body older versions kept in the queue.
    func replayPageUpdate(
        pageId: String,
        title: String,
        baseTitle: String?,
        queuedDocument: ProseMirrorDocument?,
        in context: OfflineReplayContext
    ) async throws -> OfflineReplayOutcome {
        let body = try await synchronizeQueuedBody(
            pageId: pageId,
            title: title,
            queuedDocument: queuedDocument,
            in: context
        )
        try await replayPageTitle(pageId: pageId, title: title, baseTitle: baseTitle, using: context.session)
        return switch body {
        case .synchronized: .sent
        case .newerEditsPending: .keep
        case .draftBlocked: throw OfflinePageReplayError.draftCannotBeMerged
        }
    }

    private func synchronizeQueuedBody(
        pageId: String,
        title: String,
        queuedDocument: ProseMirrorDocument?,
        in context: OfflineReplayContext
    ) async throws -> OfflineBodySynchronization {
        let session = context.session
        guard let documentSessionRegistry, let key = context.documentKey(pageID: pageId) else {
            // A title needs no document store. A body does, and must not count as sent without one.
            guard queuedDocument == nil else { throw OfflinePageReplayError.documentStorageUnavailable }
            return .synchronized
        }
        // A mark that cannot be corrected now must not hold up the text. It is tried again later.
        _ = try? await correctCommentMarks(onPage: key, scope: context.scope)
        // This reads the store, so edits from before a relaunch count and a changed title opens no session.
        if queuedDocument == nil, try await documentSessionRegistry.hasUnsentChanges(for: key) == false {
            return .synchronized
        }

        let seedDocument = if let queuedDocument {
            queuedDocument
        } else {
            try await bodyForDocumentSession(pageId: pageId, in: context)
        }
        guard session.isCurrent else { throw CancellationError() }
        let documentSession = try await documentSessionRegistry.session(
            for: key,
            title: title,
            document: NativeEditorDocument(proseMirrorDocument: seedDocument)
        )
        if try await documentSession.hasPendingSynchronization() {
            try await exchangeUpdates(of: documentSession, pageId: pageId, using: session)
        }

        // A draft only becomes part of the shared document during the exchange, with its marks. Text that somebody else
        // added to the marked text arrives with the old mark as well.
        if (try? await correctCommentMarks(onPage: key, scope: context.scope)) == true {
            try await exchangeUpdates(of: documentSession, pageId: pageId, using: session)
        }
        // Asked once and never waited for: a draft that cannot be merged stays unsent for good.
        guard try await documentSessionRegistry.hasUnsentChanges(for: key) else { return .synchronized }
        return try await documentSession.hasPendingSynchronization() ? .newerEditsPending : .draftBlocked
    }

    private func exchangeUpdates(
        of documentSession: DocumentSession,
        pageId: String,
        using session: SessionAPIClient
    ) async throws {
        let response: CollaborationTokenResponse = try await session.send(.collabToken)
        guard let token = response.token else { throw OfflinePageReplayError.collaborationTokenMissing }
        try await offlineCRDTSynchronizer.synchronize(
            pageID: pageId,
            session: documentSession,
            url: try collaborationWebSocketURL(),
            token: token,
            user: currentUser?.user
        )
    }

    private func bodyForDocumentSession(
        pageId: String,
        in context: OfflineReplayContext
    ) async throws -> ProseMirrorDocument {
        let cachedPage = if let cacheReader {
            try await cacheReader.loadEditablePage(idOrSlugId: pageId, scope: context.scope)
        } else {
            try cacheRepository?.loadEditablePage(idOrSlugId: pageId, scope: context.scope)
        }
        if let cachedPage {
            return cachedPage.content ?? ProseMirrorDocument()
        }
        let page: DocmostEditablePage = try await context.session.send(.pageInfo(pageId: pageId, format: .json))
        return page.content ?? ProseMirrorDocument()
    }

    private func replayPageTitle(
        pageId: String,
        title: String,
        baseTitle: String?,
        using session: SessionAPIClient
    ) async throws {
        guard title != baseTitle else { return }
        let serverPage: DocmostEditablePage = try await session.send(.pageInfo(pageId: pageId, format: .json))
        switch OfflinePageTitleReplayDecision.resolve(
            serverTitle: serverPage.title,
            queuedTitle: title,
            baseTitle: baseTitle
        ) {
        case .alreadySynchronized, .keepRemoteTitle:
            return
        case .updateTitle:
            let _: DocmostEditablePage = try await session.send(.updatePage(pageId: pageId, title: title))
        case .conflict:
            throw OfflinePageUpdateReplayConflict(pageID: pageId)
        }
    }

    func documentStoreKey(pageID: String) -> DocumentStoreKey? {
        guard let cacheScope, let workspaceID = currentUser?.workspace.id else { return nil }
        return DocumentStoreKey(
            serverBaseURL: cacheScope.serverBaseURL,
            userID: cacheScope.userID,
            workspaceID: workspaceID,
            pageID: pageID
        )
    }
}

// MARK: - Comments

extension AppState {
    /// Posts a queued comment unless an earlier attempt certainly did.
    func replayCommentCreation(
        _ payload: OfflineMutationPayload,
        record: OfflineMutationRecord,
        in context: OfflineReplayContext
    ) async throws -> (localID: String, serverID: String)? {
        guard case .createComment(
            let localId, let pageId, let content, let plainText, let type, let selection, _
        ) = payload else {
            return nil
        }
        let signature = CommentSignature(
            creatorID: record.scope.userID,
            pageID: pageId,
            body: CommentBody(jsonString: content) ?? CommentBody(plainText: plainText),
            type: type,
            selection: selection
        )

        let serverComments: [DocmostComment] = try await context.session.sendAllPages {
            .comments(pageId: pageId, cursor: $0)
        }
        let comment: DocmostComment
        if let delivered = record.deliveryCheck?.deliveredComment(matching: signature, in: serverComments),
           try await isCertain(delivered, matching: signature, using: context.session) {
            comment = delivered
        } else {
            comment = try await postQueuedComment(
                payload,
                record: record,
                knownCommentIDs: signature.matchingIDs(in: serverComments),
                using: context.session
            )
        }

        try await settleComment(record, as: comment.id)
        guard context.session.isCurrent else { throw CancellationError() }
        applyReplayedComment(comment, replacingLocalID: localId)
        guard type == .inline, comment.id != localId else { return nil }
        await correctAndQueueCommentMarks(
            onPage: pageId,
            scope: context.scope,
            workspaceID: context.workspaceID
        )
        return (localId, comment.id)
    }

    private func isCertain(
        _ comment: DocmostComment,
        matching signature: CommentSignature,
        using session: SessionAPIClient
    ) async throws -> Bool {
        guard signature.type == .inline else { return true }
        let page: DocmostEditablePage = try await session.send(.pageInfo(pageId: signature.pageID, format: .json))
        return page.content.map(signature.hasOnePlace) ?? false
    }

    private func postQueuedComment(
        _ payload: OfflineMutationPayload,
        record: OfflineMutationRecord,
        knownCommentIDs: Set<String>,
        using session: SessionAPIClient
    ) async throws -> DocmostComment {
        guard case .createComment(
            _, let pageId, let content, _, let type, let selection, let yjsSelection
        ) = payload else {
            throw APIError.missingData
        }
        // Saved before sending, so an answer that never arrives does not lead to a second comment, even if the app
        // is closed in between.
        let deliveryCheck = CommentDeliveryCheck(knownCommentIDs: knownCommentIDs, sentAt: .now)
        try await saveDeliveryCheck(deliveryCheck, record: record)
        do {
            return try await session.send(.createComment(
                pageId: pageId,
                content: content,
                type: type,
                selection: selection,
                yjsSelection: yjsSelection
            ))
        } catch {
            let mayHaveArrived = RequestDelivery.mayHaveReachedServer(error)
            try await saveDeliveryCheck(mayHaveArrived ? deliveryCheck.lost(at: .now) : nil, record: record)
            throw error
        }
    }
}

// MARK: - Favorites and watching

extension AppState {
    func replayEngagement(_ payload: OfflineMutationPayload, using session: SessionAPIClient) async throws {
        switch payload {
        case .addFavorite(let type, let pageId, let spaceId, let templateId):
            try await session.sendVoid(
                .addFavorite(type: type, pageId: pageId, spaceId: spaceId, templateId: templateId)
            )
            setProjectedFavorite(type: type, pageId: pageId, spaceId: spaceId, templateId: templateId, isFavorite: true)
        case .removeFavorite(let type, let pageId, let spaceId, let templateId):
            try await session.sendVoid(
                .removeFavorite(type: type, pageId: pageId, spaceId: spaceId, templateId: templateId)
            )
            setProjectedFavorite(
                type: type, pageId: pageId, spaceId: spaceId, templateId: templateId, isFavorite: false
            )
        case .watchPage(let pageId):
            let response: WatchStatusResponse = try await session.send(.watchPage(pageId: pageId))
            pageWatchStatusByID[pageId] = response.watching
        case .unwatchPage(let pageId):
            let response: WatchStatusResponse = try await session.send(.unwatchPage(pageId: pageId))
            pageWatchStatusByID[pageId] = response.watching
        case .watchSpace(let spaceId):
            let response: WatchStatusResponse = try await session.send(.watchSpace(spaceId: spaceId))
            spaceWatchStatusByID[spaceId] = response.watching
        case .unwatchSpace(let spaceId):
            let response: WatchStatusResponse = try await session.send(.unwatchSpace(spaceId: spaceId))
            spaceWatchStatusByID[spaceId] = response.watching
        default:
            return
        }
    }
}
