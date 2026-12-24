import Foundation
import SwiftData

/// Work on documents that are not open. It runs on this actor, so it cannot interleave with a commit.
extension DocumentLocalPersistencePeer {
    /// The pages of every account with body edits that the server may not have.
    func pagesWithUnsentEdits() throws -> Set<CachedPageKey> {
        let context = ModelContext(modelContainer)
        var pages = Set(try unsentDocumentKeys(in: context).map { key in
            CachedPageKey(serverBaseURL: key.serverBaseURL, userID: key.userID, pageID: key.pageID)
        })
        // Earlier versions kept the edited body in the queue. This includes rows that cannot be decoded.
        let kind = OfflineMutationKind.updatePage.rawValue
        let queued = try context.fetch(FetchDescriptor<QueuedOfflineMutation>(
            predicate: #Predicate { $0.kindRaw == kind }
        ))
        for mutation in queued {
            guard let coalescingKey = mutation.coalescingKey, coalescingKey.hasPrefix("\(kind):") else { continue }
            pages.insert(CachedPageKey(
                serverBaseURL: mutation.cacheServerBaseURL,
                userID: mutation.cacheUserID,
                pageID: String(coalescingKey.dropFirst(kind.count + 1))
            ))
        }
        return pages
    }

    /// Queues the pages whose edits are stored but no longer queued, and returns their IDs.
    ///
    /// Earlier versions removed a page from the queue after a relaunch without sending its edits.
    func queueStrandedEdits(scope: CacheScope, workspaceID: String) throws -> [String] {
        let context = ModelContext(modelContainer)
        let unsentPageIDs = Set(try unsentDocumentKeys(in: context).filter { key in
            key.serverBaseURL == scope.serverBaseURL && key.userID == scope.userID && key.workspaceID == workspaceID
        }.map(\.pageID))
        guard unsentPageIDs.isEmpty == false else { return [] }

        let queue = OfflineMutationQueue(context: context)
        let contents = try queue.contents(scope: scope)
        let queuedPageIDs = Set((contents.records + contents.discarded).filter { $0.kind == .updatePage }
            .compactMap(\.payload.pageID))
        let cache = CacheRepository(context: context)
        let strandedPageIDs = unsentPageIDs.subtracting(queuedPageIDs).sorted()
        for pageID in strandedPageIDs {
            // The same title on both sides means that only the body needs sending.
            let title = try cache.loadPage(idOrSlugId: pageID, scope: scope)?.title ?? ""
            try queue.enqueue(.updatePageMetadata(pageId: pageID, title: title, baseTitle: title), scope: scope)
        }
        return strandedPageIDs
    }

    /// Removes documents the server can provide again. Anything with unsent edits stays, and so does anything that
    /// was opened since launch.
    func removeSyncedDocuments(ofPages pages: Set<CachedPageKey>? = nil) throws {
        let context = ModelContext(modelContainer)
        let keptKeys = openedKeys.union(try unsentDocumentKeys(in: context))
        for document in try context.fetch(FetchDescriptor<StoredDocument>()) {
            let key = document.key
            let pageKey = CachedPageKey(serverBaseURL: key.serverBaseURL, userID: key.userID, pageID: key.pageID)
            guard keptKeys.contains(key) == false, pages?.contains(pageKey) != false else { continue }
            try deleteDocument(key, in: context)
        }
        try context.save()
    }

    /// Discards a queued page edit: the change, its title, and the local copy of the page with the edits in it.
    ///
    /// The copy of a page that was opened since launch is removed by `finishDiscards` at the next launch.
    func discardEdits(to key: DocumentStoreKey, queuedAs changeID: String, scope: CacheScope) throws {
        let context = ModelContext(modelContainer)
        let queue = OfflineMutationQueue(context: context)
        let hasUnsentEdits = try unsentDocumentKeys(in: context).contains(key)
        if hasUnsentEdits, openedKeys.contains(key) == false {
            try deletePage(key, in: context)
        } else if let payload = try queue.record(id: changeID, scope: scope)?.payload {
            try discardTitle(of: payload, page: key, hasUnsentEdits: hasUnsentEdits, in: context)
        }
        if hasUnsentEdits, openedKeys.contains(key) {
            try queue.setDiscarded(at: .now, id: changeID, scope: scope)
            return
        }
        try queue.remove(id: changeID, scope: scope)
        try context.save()
    }

    /// Removes the copies of pages whose edits were discarded while they could still be open.
    func finishDiscards(scope: CacheScope, workspaceID: String) throws {
        let context = ModelContext(modelContainer)
        let queue = OfflineMutationQueue(context: context)
        for change in try queue.contents(scope: scope).discarded {
            guard let pageID = change.payload.pageID, let discardedAt = change.discardedAt else { continue }
            let key = DocumentStoreKey(
                serverBaseURL: scope.serverBaseURL, userID: scope.userID, workspaceID: workspaceID, pageID: pageID
            )
            guard openedKeys.contains(key) == false else { continue }
            if try hasUnsentEdits(to: key, after: discardedAt, in: context) {
                // The user went on editing the page, so it is sent after all.
                try queue.setDiscarded(at: nil, id: change.id, scope: scope)
            } else {
                try deletePage(key, in: context)
                try queue.remove(id: change.id, scope: scope)
            }
        }
        try context.save()
    }

    private func hasUnsentEdits(
        to key: DocumentStoreKey,
        after date: Date,
        in context: ModelContext
    ) throws -> Bool {
        if try fetchUnpushedUpdates(key, in: context).contains(where: { $0.committedAt > date }) {
            return true
        }
        let drafts = FetchDescriptor<StoredDocument>(predicate: #Predicate { $0.retainedDraftData != nil })
        return try context.fetch(drafts).contains { document in
            document.key == key && (document.retainedDraftUpdatedAt ?? .distantPast) > date
        }
    }

    /// Puts the title from before the discarded change back into the cached page.
    private func discardTitle(
        of payload: OfflineMutationPayload,
        page key: DocumentStoreKey,
        hasUnsentEdits: Bool,
        in context: ModelContext
    ) throws {
        guard let change = payload.titleChange, change.title != change.baseTitle else { return }
        guard let baseTitle = change.baseTitle else {
            // The old title is not known. The server can provide the page again, unless edits still depend on it.
            if hasUnsentEdits == false {
                try deleteCachedPage(key, in: context)
            }
            return
        }
        let (serverBaseURL, userID, pageID) = (key.serverBaseURL, key.userID, key.pageID)
        let title = change.title
        for page in try context.fetch(FetchDescriptor<CachedPage>(predicate: #Predicate { page in
            page.cacheServerBaseURL == serverBaseURL && page.cacheUserID == userID && page.id == pageID &&
                page.title == title
        })) {
            page.title = baseTitle
        }
    }

    /// Stores an edit that the app made by itself, and returns whether it did.
    ///
    /// A page whose edits were discarded gets none: `finishDiscards` would take it for the user going on with the page
    /// and send everything after all. Neither does a page that was removed meanwhile.
    func appendCorrection(_ updates: [Data], to key: DocumentStoreKey, scope: CacheScope) throws -> Bool {
        let context = ModelContext(modelContainer)
        let discarded = try OfflineMutationQueue(context: context).contents(scope: scope).discarded
        guard discarded.contains(where: { $0.payload.pageID == key.pageID }) == false,
              try fetchDocument(key, in: context) != nil else { return false }
        for update in updates {
            _ = try append(update, origin: .local, key: key)
        }
        return true
    }

    /// Replaces the local IDs of sent comments in a draft that no session holds a copy of.
    func replaceCommentIDsInDraft(of key: DocumentStoreKey, comments: [SettledComment]) throws {
        guard openedKeys.contains(key) == false else { return }
        let context = ModelContext(modelContainer)
        let drafts = FetchDescriptor<StoredDocument>(predicate: #Predicate { $0.retainedDraftData != nil })
        guard let document = try context.fetch(drafts).first(where: { $0.key == key }),
              let data = document.retainedDraftData,
              let draft = try ProseMirrorDocument.decode(from: data).replacingCommentIDs(of: comments) else { return }
        document.retainedDraftData = try JSONEncoder().encode(draft)
        try context.save()
    }

    private func deletePage(_ key: DocumentStoreKey, in context: ModelContext) throws {
        try deleteDocument(key, in: context)
        try deleteCachedPage(key, in: context)
    }

    private func deleteCachedPage(_ key: DocumentStoreKey, in context: ModelContext) throws {
        let (serverBaseURL, userID, pageID) = (key.serverBaseURL, key.userID, key.pageID)
        try context.delete(model: CachedPage.self, where: #Predicate { page in
            page.cacheServerBaseURL == serverBaseURL && page.cacheUserID == userID && page.id == pageID
        })
        try context.delete(model: CachedAttachment.self, where: #Predicate { attachment in
            attachment.cacheServerBaseURL == serverBaseURL &&
                attachment.cacheUserID == userID &&
                attachment.pageId == pageID
        })
        try context.delete(model: CachedCRDTDocument.self, where: #Predicate { document in
            document.cacheServerBaseURL == serverBaseURL && document.cacheUserID == userID && document.pageId == pageID
        })
    }

    private func unsentDocumentKeys(in context: ModelContext) throws -> Set<DocumentStoreKey> {
        var updates = FetchDescriptor<StoredDocumentUpdate>(
            predicate: #Predicate { $0.isPushed == false && $0.payload != nil }
        )
        updates.propertiesToFetch = [\.schemaVersion, \.serverBaseURL, \.userID, \.workspaceID, \.pageID]
        let drafts = FetchDescriptor<StoredDocument>(predicate: #Predicate { $0.retainedDraftData != nil })
        return Set(try context.fetch(updates).map(\.key)).union(try context.fetch(drafts).map(\.key))
    }

    private func deleteDocument(_ key: DocumentStoreKey, in context: ModelContext) throws {
        let (schemaVersion, serverBaseURL) = (key.schemaVersion, key.serverBaseURL)
        let (userID, workspaceID, pageID) = (key.userID, key.workspaceID, key.pageID)
        try context.delete(model: StoredDocumentUpdate.self, where: #Predicate { update in
            update.pageID == pageID &&
                update.schemaVersion == schemaVersion &&
                update.serverBaseURL == serverBaseURL &&
                update.userID == userID &&
                update.workspaceID == workspaceID
        })
        try context.delete(model: StoredDocumentPeerState.self, where: #Predicate { peer in
            peer.pageID == pageID &&
                peer.schemaVersion == schemaVersion &&
                peer.serverBaseURL == serverBaseURL &&
                peer.userID == userID &&
                peer.workspaceID == workspaceID
        })
        try context.delete(model: StoredDocument.self, where: #Predicate { document in
            document.pageID == pageID &&
                document.schemaVersion == schemaVersion &&
                document.serverBaseURL == serverBaseURL &&
                document.userID == userID &&
                document.workspaceID == workspaceID
        })
    }
}

private extension StoredDocument {
    var key: DocumentStoreKey {
        DocumentStoreKey(
            schemaVersion: schemaVersion,
            serverBaseURL: serverBaseURL,
            userID: userID,
            workspaceID: workspaceID,
            pageID: pageID
        )
    }
}

private extension StoredDocumentUpdate {
    var key: DocumentStoreKey {
        DocumentStoreKey(
            schemaVersion: schemaVersion,
            serverBaseURL: serverBaseURL,
            userID: userID,
            workspaceID: workspaceID,
            pageID: pageID
        )
    }
}
