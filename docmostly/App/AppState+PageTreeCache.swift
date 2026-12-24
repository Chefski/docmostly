import Foundation

extension AppState {
    func loadCachedPageTree(spaceId: String) async -> [DocmostPage] {
        guard let cacheScope else { return [] }

        if let cacheReader {
            return (try? await cacheReader.loadEntirePageTree(spaceId: spaceId, scope: cacheScope)) ?? []
        }
        return (try? cacheRepository?.loadEntirePageTree(spaceId: spaceId, scope: cacheScope)) ?? []
    }

    func cachedPageResponse(_ pages: [DocmostPage], limit: Int) -> PaginatedResponse<DocmostPage> {
        PaginatedResponse(
            items: pages,
            meta: PaginationMeta(
                limit: limit,
                hasNextPage: false,
                hasPrevPage: false,
                nextCursor: nil,
                prevCursor: nil
            )
        )
    }

    func recentCachedPages(spaceId: String?, limit: Int) async -> [DocmostPage] {
        guard let spaceId else { return await recentCachedPages(limit: limit) }

        // Other spaces can fill the most recent pages, so widen the search until this space has enough.
        var candidateLimit = limit * 3
        while true {
            let candidates = await recentCachedPages(limit: candidateLimit)
            let pages = candidates.filter { $0.spaceId == spaceId }.prefix(limit)
            if pages.count == limit || candidates.count < candidateLimit {
                return Array(pages)
            }
            candidateLimit *= 4
        }
    }
}
