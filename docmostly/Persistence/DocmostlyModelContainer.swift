import Foundation
import SwiftData

enum DocmostlyModelContainer {
    static func make(isStoredInMemoryOnly: Bool = false) -> ModelContainer {
        do {
            return try open(ModelConfiguration(schema: schema, isStoredInMemoryOnly: isStoredInMemoryOnly))
        } catch {
            fatalError("Could not create Docmostly model container: \(error)")
        }
    }

    /// Opens the store at `url`, upgrading it when an earlier version wrote it.
    static func open(storeAt url: URL) throws -> ModelContainer {
        try open(ModelConfiguration(schema: schema, url: url))
    }

    private static func open(_ configuration: ModelConfiguration) throws -> ModelContainer {
        try ModelContainer(for: schema, configurations: [configuration])
    }

    private static var schema: Schema {
        Schema([
            CachedSpace.self,
            CachedPageTreeItem.self,
            CachedPage.self,
            CachedCRDTDocument.self,
            StoredDocument.self,
            StoredDocumentUpdate.self,
            StoredDocumentPeerState.self,
            CachedAttachment.self,
            QueuedOfflineMutation.self
        ])
    }
}
