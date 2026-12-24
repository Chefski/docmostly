import Foundation
import SwiftData

extension DocumentLocalPersistencePeer {
    func fetchDocument(_ key: DocumentStoreKey, in context: ModelContext) throws -> StoredDocument? {
        let schemaVersion = key.schemaVersion
        let serverBaseURL = key.serverBaseURL
        let userID = key.userID
        let workspaceID = key.workspaceID
        let pageID = key.pageID
        var descriptor = FetchDescriptor<StoredDocument>(predicate: #Predicate { document in
            document.schemaVersion == schemaVersion &&
                document.serverBaseURL == serverBaseURL &&
                document.userID == userID &&
                document.workspaceID == workspaceID &&
                document.pageID == pageID
        })
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }

    func fetchUpdate(
        _ key: DocumentStoreKey,
        digest: String,
        in context: ModelContext
    ) throws -> StoredDocumentUpdate? {
        let (schemaVersion, serverBaseURL) = (key.schemaVersion, key.serverBaseURL)
        let (userID, workspaceID, pageID) = (key.userID, key.workspaceID, key.pageID)
        return try fetch(#Predicate { update in
            update.pageID == pageID &&
                update.digest == digest &&
                update.schemaVersion == schemaVersion &&
                update.serverBaseURL == serverBaseURL &&
                update.userID == userID &&
                update.workspaceID == workspaceID
        }, limit: 1, in: context).first
    }

    func fetchUpdates(
        _ key: DocumentStoreKey,
        after sequence: Int64,
        in context: ModelContext
    ) throws -> [StoredDocumentUpdate] {
        let (schemaVersion, serverBaseURL) = (key.schemaVersion, key.serverBaseURL)
        let (userID, workspaceID, pageID) = (key.userID, key.workspaceID, key.pageID)
        return try fetch(#Predicate { update in
            update.pageID == pageID &&
                update.sequence > sequence &&
                update.payload != nil &&
                update.schemaVersion == schemaVersion &&
                update.serverBaseURL == serverBaseURL &&
                update.userID == userID &&
                update.workspaceID == workspaceID
        }, in: context)
    }

    /// Remote updates are stored as pushed, so these are always local or migrated ones.
    func fetchUnpushedUpdates(
        _ key: DocumentStoreKey,
        limit: Int? = nil,
        in context: ModelContext
    ) throws -> [StoredDocumentUpdate] {
        let (schemaVersion, serverBaseURL) = (key.schemaVersion, key.serverBaseURL)
        let (userID, workspaceID, pageID) = (key.userID, key.workspaceID, key.pageID)
        return try fetch(#Predicate { update in
            update.pageID == pageID &&
                update.isPushed == false &&
                update.payload != nil &&
                update.schemaVersion == schemaVersion &&
                update.serverBaseURL == serverBaseURL &&
                update.userID == userID &&
                update.workspaceID == workspaceID
        }, limit: limit, in: context)
    }

    func fetchPushedUpdates(
        _ key: DocumentStoreKey,
        through sequence: Int64,
        limit: Int,
        in context: ModelContext
    ) throws -> [StoredDocumentUpdate] {
        let (schemaVersion, serverBaseURL) = (key.schemaVersion, key.serverBaseURL)
        let (userID, workspaceID, pageID) = (key.userID, key.workspaceID, key.pageID)
        return try fetch(#Predicate { update in
            update.pageID == pageID &&
                update.sequence <= sequence &&
                update.isPushed &&
                update.schemaVersion == schemaVersion &&
                update.serverBaseURL == serverBaseURL &&
                update.userID == userID &&
                update.workspaceID == workspaceID
        }, limit: limit, in: context)
    }

    func hasUpdates(_ key: DocumentStoreKey, in context: ModelContext) throws -> Bool {
        let (schemaVersion, serverBaseURL) = (key.schemaVersion, key.serverBaseURL)
        let (userID, workspaceID, pageID) = (key.userID, key.workspaceID, key.pageID)
        return try fetch(#Predicate { update in
            update.pageID == pageID &&
                update.schemaVersion == schemaVersion &&
                update.serverBaseURL == serverBaseURL &&
                update.userID == userID &&
                update.workspaceID == workspaceID
        }, limit: 1, in: context).isEmpty == false
    }

    private func fetch(
        _ predicate: Predicate<StoredDocumentUpdate>,
        limit: Int? = nil,
        in context: ModelContext
    ) throws -> [StoredDocumentUpdate] {
        var descriptor = FetchDescriptor(predicate: predicate, sortBy: [SortDescriptor(\.sequence)])
        descriptor.fetchLimit = limit
        return try context.fetch(descriptor)
    }
}
