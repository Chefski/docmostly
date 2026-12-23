import Foundation
import SwiftData

actor CacheReadRepository {
    private let modelContainer: ModelContainer

    init(modelContainer: ModelContainer) {
        self.modelContainer = modelContainer
    }

    func loadSpaces(scope: CacheScope) throws -> [DocmostSpace] {
        try repository().loadSpaces(scope: scope)
    }

    func loadPageTree(spaceId: String, parentPageId: String?, scope: CacheScope) throws -> [DocmostPage] {
        try repository().loadPageTree(spaceId: spaceId, parentPageId: parentPageId, scope: scope)
    }

    func loadEntirePageTree(spaceId: String, scope: CacheScope) throws -> [DocmostPage] {
        try repository().loadEntirePageTree(spaceId: spaceId, scope: scope)
    }

    func loadEditablePage(idOrSlugId: String, scope: CacheScope) throws -> DocmostEditablePage? {
        try repository().loadEditablePage(idOrSlugId: idOrSlugId, scope: scope)
    }

    func loadAttachmentLinks(pageId: String, scope: CacheScope) throws -> [DocmostAttachmentLink] {
        try repository().loadAttachmentLinks(pageId: pageId, scope: scope)
    }

    func loadRecentPageValues(limit: Int, scope: CacheScope) throws -> [DocmostPage] {
        try repository().loadRecentPageValues(limit: limit, scope: scope)
    }

    func loadPages(
        createdBy creatorID: String,
        spaceId: String?,
        limit: Int,
        scope: CacheScope
    ) throws -> [DocmostPage] {
        try repository().loadPages(createdBy: creatorID, spaceId: spaceId, limit: limit, scope: scope)
    }

    func searchCachedPages(
        _ request: CachedSearchRequest,
        scope: CacheScope
    ) throws -> [DocmostSearchResult] {
        try repository().searchCachedPages(request, scope: scope)
    }

    private func repository() -> CacheRepository {
        CacheRepository(context: ModelContext(modelContainer))
    }
}
