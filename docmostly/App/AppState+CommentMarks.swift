import Foundation

/// Marks for comments that were written before the server gave them an ID.
///
/// Without a collaborative selection the editor marks the text itself, with the comment's local ID. Once the comment
/// is sent, that ID belongs to nothing, so it is replaced in the shared document.
extension AppState {
    /// Replaces the local IDs of sent comments in a page's stored document, and in its editor if it is open.
    ///
    /// The change is made on a copy, like one from another participant, and stored as an unsent edit. Merging it can
    /// therefore not undo what the user or anybody else writes meanwhile. The two IDs stay stored, so a mark that is
    /// added later, or a correction that fails, is dealt with the next time the page is sent.
    ///
    /// Returns whether there is a correction to send.
    @discardableResult
    func correctCommentMarks(onPage key: DocumentStoreKey, scope: CacheScope) async throws -> Bool {
        guard let documentStore, let crdtDocumentEngineFactory else { return false }
        let comments = try await offlineQueueContents(scope: scope).settledComments
            .filter { $0.pageID == key.pageID }
        guard comments.isEmpty == false else { return false }

        try await documentStore.replaceCommentIDsInDraft(of: key, comments: comments)
        let state = try await documentStore.storedState(key)
        // Replaced IDs stay in the history. Only what was added since the last check can hold one that still shows.
        let checkpoint = commentMarkCheckpoints[key]
        guard state.mentions(anyOf: comments.map(\.localID), after: checkpoint) else { return false }
        let generation = sessionGeneration

        let engine = try await crdtDocumentEngineFactory.makeDocumentEngine(
            pageID: key.pageID,
            title: "",
            document: NativeEditorDocument()
        )
        for update in state.payloads {
            try await engine.applyRemoteUpdate(update)
        }
        guard let snapshot = try await engine.currentDocumentSnapshot() else { return false }
        guard let document = snapshot.document.proseMirrorDocument.replacingCommentIDs(of: comments) else {
            if generation == sessionGeneration {
                commentMarkCheckpoints[key] = CommentMarkCheckpoint(
                    sequence: state.lastCommittedSequence,
                    commentIDs: Set(comments.map(\.localID))
                )
            }
            return false
        }
        let committed = try await engine.flushPendingLocalChangesForCommit(
            title: snapshot.title ?? "",
            document: NativeEditorDocument(proseMirrorDocument: document)
        )

        for update in committed.updates {
            _ = try await documentStore.append(update, origin: .local, key: key)
        }
        guard let coordinator = documentSessionRegistry?.existingSession(for: key)?.syncCoordinator else { return true }
        for update in committed.updates {
            _ = try await coordinator.receive(.update(update))
        }
        return true
    }

    /// Corrects a page and queues it. A failure costs nothing the user wrote: the text and the comment both exist,
    /// and the correction is repeated later.
    func correctAndQueueCommentMarks(onPage pageID: String, scope: CacheScope, workspaceID: String?) async {
        guard let documentStore, let workspaceID else { return }
        let key = DocumentStoreKey(
            serverBaseURL: scope.serverBaseURL,
            userID: scope.userID,
            workspaceID: workspaceID,
            pageID: pageID
        )
        try? await correctCommentMarks(onPage: key, scope: scope)
        _ = try? await documentStore.queueStrandedEdits(scope: scope, workspaceID: workspaceID)
    }

    /// Repeats corrections that were cut short, such as when the app was closed right after a comment was sent.
    func finishCommentMarks() async {
        guard let session = sessionClient, let cacheScope, let workspaceID = currentUser?.workspace.id else { return }
        try? await offlineQueueRepository?.removeSettledComments(
            before: .now.addingTimeInterval(-Self.settledCommentLifetime),
            scope: cacheScope
        )
        let comments = try? await offlineQueueContents(scope: cacheScope).settledComments
        for pageID in Set((comments ?? []).map(\.pageID)) {
            guard session.isCurrent, Task.isCancelled == false else { return }
            await correctAndQueueCommentMarks(onPage: pageID, scope: cacheScope, workspaceID: workspaceID)
        }
    }
}

/// Up to where a stored document is known to show none of these local comment IDs.
nonisolated struct CommentMarkCheckpoint: Equatable, Sendable {
    let sequence: Int64
    let commentIDs: Set<String>
}

private extension DocumentStoredState {
    /// Everything that is stored, oldest first. Applying an update twice changes nothing.
    var payloads: [Data] {
        [recoverySnapshot, snapshot].compactMap(\.self) + updates.map(\.payload)
    }

    /// Looks for the IDs in the encoded state, which saves opening pages that have none.
    func mentions(anyOf ids: [String], after checkpoint: CommentMarkCheckpoint?) -> Bool {
        let patterns = ids.map { Data($0.utf8) }
        let candidates = if let checkpoint, checkpoint.commentIDs.isSuperset(of: ids) {
            updates.filter { $0.sequence > checkpoint.sequence }.map(\.payload)
        } else {
            payloads
        }
        return candidates.contains { payload in
            patterns.contains { payload.range(of: $0) != nil }
        }
    }
}

nonisolated extension ProseMirrorDocument {
    /// This document with the server's IDs, or nil when it has none of the local ones.
    func replacingCommentIDs(of comments: [SettledComment]) -> ProseMirrorDocument? {
        var document = self
        var didReplace = false
        for comment in comments {
            let replacement = document.replacingCommentID(comment.localID, with: comment.serverID)
            document = replacement.document
            didReplace = didReplace || replacement.didReplace
        }
        return didReplace ? document : nil
    }
}
