import Foundation

nonisolated enum OfflinePageTitleReplayDecision: Equatable, Sendable {
    case alreadySynchronized
    case updateTitle
    case keepRemoteTitle
    case conflict

    static func resolve(serverTitle: String, queuedTitle: String, baseTitle: String?) -> Self {
        guard serverTitle != queuedTitle else { return .alreadySynchronized }
        guard let baseTitle else { return .conflict }

        let localTitleChanged = queuedTitle != baseTitle
        let remoteTitleChanged = serverTitle != baseTitle
        if localTitleChanged, remoteTitleChanged {
            return .conflict
        }
        return localTitleChanged ? .updateTitle : .keepRemoteTitle
    }
}

nonisolated struct OfflinePageUpdateReplayConflict: LocalizedError, Sendable {
    let pageID: String

    var errorDescription: String? {
        "Page \(pageID) changed remotely after this offline draft was captured. The local draft was retained."
    }
}
