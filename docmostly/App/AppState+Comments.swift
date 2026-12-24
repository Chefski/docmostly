import Foundation

extension AppState {
    func loadComments(pageId: String) async throws -> [DocmostComment] {
        guard let apiClient = sessionClient else {
            return pageCommentsByID[pageId] ?? []
        }

        do {
            let serverComments: [DocmostComment] = try await apiClient.sendAllPages {
                .comments(pageId: pageId, cursor: $0)
            }
            // The server does not have the comments that still wait to be sent.
            let comments = serverComments + (pageCommentsByID[pageId] ?? []).filter(\.isLocallyQueued)
            pageCommentsByID[pageId] = comments
            isOffline = false
            scheduleOfflineQueueReconciliation()
            return comments
        } catch {
            guard canQueueOfflineMutation(after: error) else { throw error }
            recordRequestFailure(error)
            // Without the offline badge, an empty list would claim that the page has no comments.
            guard let comments = pageCommentsByID[pageId] ?? (isOffline ? [] : nil) else { throw error }
            return comments
        }
    }

    func addPageComment(pageId: String, text: String) async throws -> DocmostComment {
        try await addPageComment(pageId: pageId, body: CommentBody(plainText: text))
    }

    func addPageComment(pageId: String, body: CommentBody) async throws -> DocmostComment {
        try await sendOrQueueComment(pageId: pageId, body: body, type: .page)
    }

    func addCommentReply(pageId: String, parentCommentId: String, text: String) async throws -> DocmostComment {
        try await addCommentReply(
            pageId: pageId,
            parentCommentId: parentCommentId,
            body: CommentBody(plainText: text)
        )
    }

    func addCommentReply(
        pageId: String,
        parentCommentId: String,
        body: CommentBody
    ) async throws -> DocmostComment {
        guard let apiClient = sessionClient else {
            throw CommentMutationAvailabilityError.onlineRequired
        }
        let signature = commentSignature(
            pageId: pageId,
            parentCommentId: parentCommentId,
            body: body,
            type: .page,
            selection: nil
        )
        // Taken before sending, so it cannot list the reply itself.
        let deliveryCheck = signature.map(makeDeliveryCheck)

        do {
            let comment: DocmostComment
            if let delivered = try await deliveredReply(matching: signature, pageId: pageId, using: apiClient) {
                comment = delivered
            } else {
                comment = try await apiClient.send(.createComment(
                    pageId: pageId,
                    content: body.jsonString,
                    type: .page,
                    parentCommentId: parentCommentId
                ))
            }
            if let signature {
                unconfirmedReplies[signature] = nil
            }
            applyLocalComment(comment)
            isOffline = false
            scheduleOfflineQueueReconciliation()
            return comment
        } catch {
            guard apiClient.isCurrent else { throw error }
            if let signature, unconfirmedReplies[signature] == nil, RequestDelivery.mayHaveReachedServer(error) {
                unconfirmedReplies[signature] = deliveryCheck?.lost(at: .now)
            }
            guard canQueueOfflineMutation(after: error) else { throw error }
            recordRequestFailure(error)
            throw CommentMutationAvailabilityError.onlineRequired
        }
    }

    /// The server's copy of a reply that was sent before without an answer, so that trying again posts it once.
    private func deliveredReply(
        matching signature: CommentSignature?,
        pageId: String,
        using apiClient: SessionAPIClient
    ) async throws -> DocmostComment? {
        guard let signature, let deliveryCheck = unconfirmedReplies[signature] else { return nil }
        let comments: [DocmostComment] = try await apiClient.sendAllPages { .comments(pageId: pageId, cursor: $0) }
        return deliveryCheck.deliveredComment(matching: signature, in: comments)
    }

    func addInlineComment(
        pageId: String,
        text: String,
        selectedText: String,
        yjsSelection: NativeEditorYjsSelection? = nil
    ) async throws -> DocmostComment {
        try await addInlineComment(
            pageId: pageId,
            body: CommentBody(plainText: text),
            selectedText: selectedText,
            yjsSelection: yjsSelection
        )
    }

    func addInlineComment(
        pageId: String,
        body: CommentBody,
        selectedText: String,
        yjsSelection: NativeEditorYjsSelection? = nil
    ) async throws -> DocmostComment {
        try await sendOrQueueComment(
            pageId: pageId,
            body: body,
            type: .inline,
            selection: selectedText,
            yjsSelection: yjsSelection
        )
    }

    /// Posts a comment, or queues it when the server cannot take it now or its answer never arrives.
    private func sendOrQueueComment(
        pageId: String,
        body: CommentBody,
        type: DocmostCommentType,
        selection: String? = nil,
        yjsSelection: NativeEditorYjsSelection? = nil
    ) async throws -> DocmostComment {
        let content = body.jsonString
        let payload = OfflineMutationPayload.createComment(
            localId: "offline-comment-\(UUID().uuidString)",
            pageId: pageId,
            content: content,
            plainText: body.plainText,
            type: type,
            selection: selection,
            yjsSelection: yjsSelection
        )
        guard let apiClient = sessionClient else {
            return try await queueComment(payload)
        }

        // One comment at a time, so that they arrive in the order they were written and each knows the ones before.
        let scope = cacheScope
        let page = scope.map { scope in
            CachedPageKey(serverBaseURL: scope.serverBaseURL, userID: scope.userID, pageID: pageId)
        }
        await waitForCommentTurn(on: page)
        defer { endCommentTurn(on: page) }
        let mustQueue = await mustQueueComment(onPage: pageId)
        guard apiClient.isCurrent else {
            // It was not sent yet, and belongs to the account that wrote it.
            if let scope {
                try await enqueueOfflineMutation(payload, scope: scope)
            }
            throw CancellationError()
        }
        if mustQueue {
            let comment = try await queueComment(payload)
            scheduleOfflineQueueReconciliation()
            return comment
        }

        let signature = commentSignature(
            pageId: pageId,
            parentCommentId: nil,
            body: body,
            type: type,
            selection: selection
        )
        // Taken before sending, so it cannot list the comment itself.
        let deliveryCheck = signature.map(makeDeliveryCheck)
        do {
            let comment: DocmostComment = try await apiClient.sendChange(
                queuedAs: payload,
                deliveryCheck: deliveryCheck
            ) {
                try await $0.send(.createComment(
                    pageId: pageId,
                    content: content,
                    type: type,
                    selection: selection,
                    yjsSelection: yjsSelection
                ))
            }
            applyLocalComment(comment)
            isOffline = false
            scheduleOfflineQueueReconciliation()
            return comment
        } catch {
            guard apiClient.isCurrent, canQueueComment(after: error) else { throw error }
            recordRequestFailure(error)
            return try await queueComment(
                payload,
                deliveryCheck: RequestDelivery.mayHaveReachedServer(error) ? deliveryCheck?.lost(at: .now) : nil
            )
        }
    }

    private func waitForCommentTurn(on page: CachedPageKey?) async {
        guard let page else { return }
        guard commentTurns[page] != nil else {
            commentTurns[page] = []
            return
        }
        await withCheckedContinuation { commentTurns[page]?.append($0) }
    }

    private func endCommentTurn(on page: CachedPageKey?) {
        guard let page, let waiting = commentTurns[page] else { return }
        guard let next = waiting.first else {
            commentTurns[page] = nil
            return
        }
        commentTurns[page]?.removeFirst()
        next.resume()
    }

    /// An answer that cannot be read still means that the server took the comment, so it must not be posted again.
    private func canQueueComment(after error: any Error) -> Bool {
        switch error {
        case APIError.decodingFailed, APIError.missingData, APIError.responseTooLarge:
            offlineQueueRepository != nil || offlineQueue != nil
        default:
            canQueueOfflineMutation(after: error)
        }
    }

    private func commentSignature(
        pageId: String,
        parentCommentId: String?,
        body: CommentBody,
        type: DocmostCommentType,
        selection: String?
    ) -> CommentSignature? {
        guard let userID = currentUser?.user.id ?? cacheScope?.userID else { return nil }
        return CommentSignature(
            creatorID: userID,
            pageID: pageId,
            parentCommentID: parentCommentId,
            body: body,
            type: type,
            selection: selection
        )
    }

    /// Lists the comments known on this device, which may be fewer than the server has.
    private func makeDeliveryCheck(for signature: CommentSignature) -> CommentDeliveryCheck {
        CommentDeliveryCheck(
            knownCommentIDs: signature.matchingIDs(in: pageCommentsByID[signature.pageID] ?? []),
            sentAt: .now
        )
    }

    func resolveComment(commentId: String, pageId: String, resolved: Bool) async throws -> DocmostComment {
        guard let apiClient = sessionClient else {
            return try await queueCommentResolution(commentId: commentId, pageId: pageId, resolved: resolved)
        }

        do {
            let comment: DocmostComment = try await apiClient.sendChange(
                queuedAs: .resolveComment(commentId: commentId, pageId: pageId, resolved: resolved)
            ) {
                try await $0.send(.resolveComment(commentId: commentId, pageId: pageId, resolved: resolved))
            }
            applyLocalComment(comment)
            isOffline = false
            scheduleOfflineQueueReconciliation()
            return comment
        } catch {
            guard canQueueOfflineMutation(after: error) else { throw error }
            recordRequestFailure(error)
            return try await queueCommentResolution(commentId: commentId, pageId: pageId, resolved: resolved)
        }
    }

    func updateComment(_ existingComment: DocmostComment, text: String) async throws -> DocmostComment {
        try await updateComment(existingComment, body: CommentBody(plainText: text))
    }

    func updateComment(_ existingComment: DocmostComment, body: CommentBody) async throws -> DocmostComment {
        guard existingComment.isNativelyEditable else {
            throw CommentMutationAvailabilityError.unsupportedRichContentEdit
        }

        let content = body.jsonString
        guard let apiClient = sessionClient else {
            throw CommentMutationAvailabilityError.onlineRequired
        }

        do {
            let comment: DocmostComment = try await apiClient.send(.updateComment(
                commentId: existingComment.id,
                content: content
            ))
            applyLocalComment(comment)
            isOffline = false
            scheduleOfflineQueueReconciliation()
            return comment
        } catch {
            guard canQueueOfflineMutation(after: error) else { throw error }
            recordRequestFailure(error)
            throw CommentMutationAvailabilityError.onlineRequired
        }
    }

    func deleteComment(commentId: String) async throws {
        guard let apiClient = sessionClient else {
            throw CommentMutationAvailabilityError.onlineRequired
        }

        do {
            try await apiClient.sendVoid(.deleteComment(commentId: commentId))
            removeLocalCommentThread(id: commentId)
            isOffline = false
            scheduleOfflineQueueReconciliation()
        } catch {
            guard canQueueOfflineMutation(after: error) else { throw error }
            recordRequestFailure(error)
            throw CommentMutationAvailabilityError.onlineRequired
        }
    }

    func currentUserCanDeleteComment(_ comment: DocmostComment) -> Bool {
        if currentUser?.user.id == comment.creatorId {
            return true
        }

        guard let spaceId = comment.spaceId else {
            return false
        }

        return spaces.first { $0.id == spaceId }?.membership?.role == "admin"
    }

    private func queueComment(
        _ payload: OfflineMutationPayload,
        deliveryCheck: CommentDeliveryCheck? = nil
    ) async throws -> DocmostComment {
        guard case .createComment(
            let localId, let pageId, let content, let plainText, let type, let selection, _
        ) = payload else {
            throw CommentMutationAvailabilityError.onlineRequired
        }
        try await queueOfflineMutation(payload, deliveryCheck: deliveryCheck)

        let comment = DocmostComment(
            id: localId,
            content: plainText,
            selection: selection,
            type: type.rawValue,
            creatorId: currentUser?.user.id ?? "offline",
            pageId: pageId,
            workspaceId: currentUser?.workspace.id,
            createdAt: Date.now,
            creator: currentUser?.user,
            body: CommentBody(jsonString: content) ?? CommentBody(plainText: plainText)
        )
        applyLocalComment(comment)
        return comment
    }

    private func queueCommentResolution(
        commentId: String,
        pageId: String,
        resolved: Bool
    ) async throws -> DocmostComment {
        try await queueOfflineMutation(.resolveComment(commentId: commentId, pageId: pageId, resolved: resolved))

        let updatedComment = projectedResolvedComment(commentId: commentId, pageId: pageId, resolved: resolved)
        applyLocalComment(updatedComment)
        return updatedComment
    }

    private func applyLocalComment(_ comment: DocmostComment) {
        var comments = pageCommentsByID[comment.pageId] ?? []
        if let index = comments.firstIndex(where: { $0.id == comment.id }) {
            comments[index] = comment
        } else {
            comments.append(comment)
        }
        pageCommentsByID[comment.pageId] = comments
    }

    private func removeLocalCommentThread(id commentId: String) {
        for pageId in pageCommentsByID.keys {
            guard var comments = pageCommentsByID[pageId] else { continue }
            let idsToRemove = Set(commentThreadIDs(rootID: commentId, in: comments))
            guard idsToRemove.isEmpty == false else { continue }
            comments.removeAll { idsToRemove.contains($0.id) }
            pageCommentsByID[pageId] = comments
        }
    }

    private func commentThreadIDs(rootID: String, in comments: [DocmostComment]) -> [String] {
        var ids = [rootID]
        var pending = [rootID]

        while let parentID = pending.popLast() {
            let childIDs = comments
                .filter { $0.parentCommentId == parentID }
                .map(\.id)
            ids.append(contentsOf: childIDs)
            pending.append(contentsOf: childIDs)
        }

        return ids
    }

    private func projectedResolvedComment(commentId: String, pageId: String, resolved: Bool) -> DocmostComment {
        if let comments = pageCommentsByID[pageId],
           let existing = comments.first(where: { $0.id == commentId }) {
            return DocmostComment(
                id: existing.id,
                content: existing.content,
                selection: existing.selection,
                type: existing.type,
                creatorId: existing.creatorId,
                pageId: existing.pageId,
                parentCommentId: existing.parentCommentId,
                resolvedById: resolved ? currentUser?.user.id : nil,
                resolvedAt: resolved ? Date.now : nil,
                workspaceId: existing.workspaceId,
                createdAt: existing.createdAt,
                editedAt: existing.editedAt,
                deletedAt: existing.deletedAt,
                creator: existing.creator,
                resolvedBy: resolved ? currentUser?.user : nil,
                body: existing.body,
                isNativelyEditable: existing.isNativelyEditable
            )
        }

        return DocmostComment(
            id: commentId,
            content: nil,
            selection: nil,
            type: nil,
            creatorId: currentUser?.user.id ?? "offline",
            pageId: pageId,
            resolvedById: resolved ? currentUser?.user.id : nil,
            resolvedAt: resolved ? Date.now : nil,
            workspaceId: currentUser?.workspace.id,
            resolvedBy: resolved ? currentUser?.user : nil
        )
    }
}

private enum CommentMutationAvailabilityError: LocalizedError {
    case onlineRequired
    case unsupportedRichContentEdit

    var errorDescription: String? {
        switch self {
        case .onlineRequired:
            "This comment action requires an active connection."
        case .unsupportedRichContentEdit:
            "This comment contains formatting that native editing cannot preserve."
        }
    }
}
