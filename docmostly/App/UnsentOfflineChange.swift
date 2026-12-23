import Foundation

/// A queued change the server did not take, as shown to the person who made it.
nonisolated struct UnsentOfflineChange: Identifiable, Equatable, Sendable {
    let id: String
    /// Nil when this version of the app cannot read the change.
    let payload: OfflineMutationPayload?
    let errorMessage: String?
    let queuedAt: Date
    /// Later changes to the same page, which are only sent after this one.
    let waitingChangeCount: Int

    var canRetry: Bool {
        payload != nil
    }

    var isPageEdit: Bool {
        payload?.kind == .updatePage
    }

    var title: String {
        guard let payload else { return "Unreadable change" }
        return switch payload {
        case .updatePage, .updatePageCRDT: "Page edit"
        case .updatePageMetadata(_, let title, let baseTitle):
            title == baseTitle ? "Page edit" : "Page edit and new title"
        case .createComment: "Comment"
        case .resolveComment(_, _, let resolved): resolved ? "Resolved comment" : "Reopened comment"
        case .addPageLabels: "Added labels"
        case .removePageLabel: "Removed label"
        case .addFavorite: "Added favorite"
        case .removeFavorite: "Removed favorite"
        case .watchPage: "Started watching a page"
        case .unwatchPage: "Stopped watching a page"
        case .watchSpace: "Started watching a space"
        case .unwatchSpace: "Stopped watching a space"
        case .movePage: "Moved page"
        case .movePageToSpace: "Moved page to another space"
        }
    }

    /// What the person wrote, so they can recognize the change and copy it before discarding it.
    var authoredText: String? {
        switch payload {
        case .updatePage(_, let title, _, _, _),
                .updatePageCRDT(_, let title, _, _, _),
                .updatePageMetadata(_, let title, _):
            title.isEmpty ? nil : title
        case .createComment(_, _, _, let plainText, _, _, _):
            plainText
        case .addPageLabels(_, let labels):
            labels.map(\.name).formatted(.list(type: .and))
        default:
            nil
        }
    }
}

nonisolated extension OfflineMutationQueueContents {
    /// When the next change can be sent. Changes behind one that has to wait do not count.
    func nextReplayDate(at now: Date) -> Date? {
        var waitingPageIDs: Set<String> = []
        var nextDate: Date?
        for record in records {
            let pageID = record.payload.pageID
            if let pageID, waitingPageIDs.contains(pageID) {
                continue
            }
            guard record.isDue(at: now) == false, let nextAttemptAt = record.nextAttemptAt else {
                return .distantPast
            }
            if let pageID {
                waitingPageIDs.insert(pageID)
            }
            nextDate = min(nextDate ?? nextAttemptAt, nextAttemptAt)
        }
        return nextDate
    }

    var unsentChanges: [UnsentOfflineChange] {
        let failedChanges = records.enumerated().filter(\.element.hasFailed).map { index, record in
            let pageID = record.payload.pageID
            return UnsentOfflineChange(
                id: record.id,
                payload: record.payload,
                errorMessage: record.lastErrorMessage,
                queuedAt: record.createdAt,
                waitingChangeCount: pageID == nil ? 0 : records[(index + 1)...].count { later in
                    later.payload.pageID == pageID && later.hasFailed == false
                }
            )
        }
        let unreadableChanges = unreadable.map { change in
            UnsentOfflineChange(
                id: change.id,
                payload: nil,
                errorMessage: "This version of the app cannot read this change. A newer one may be able to send it.",
                queuedAt: change.createdAt,
                waitingChangeCount: 0
            )
        }
        return failedChanges + unreadableChanges
    }
}
