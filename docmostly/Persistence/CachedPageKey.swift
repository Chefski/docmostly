import Foundation

/// Identifies a page in the cache of one account.
nonisolated struct CachedPageKey: Hashable, Sendable {
    let serverBaseURL: String
    let userID: String
    let pageID: String
}

extension CachedPage {
    var pageKey: CachedPageKey {
        CachedPageKey(serverBaseURL: cacheServerBaseURL, userID: cacheUserID, pageID: id)
    }
}

extension CachedAttachment {
    var pageKey: CachedPageKey {
        CachedPageKey(serverBaseURL: cacheServerBaseURL, userID: cacheUserID, pageID: pageId)
    }
}

extension CachedCRDTDocument {
    var pageKey: CachedPageKey {
        CachedPageKey(serverBaseURL: cacheServerBaseURL, userID: cacheUserID, pageID: pageId)
    }
}
