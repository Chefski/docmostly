import Foundation

/// Loading of everything shown around a page: comments, attachments, breadcrumbs, labels, and favorite state.
extension PageReaderViewModel {
    /// Whether `pageID` is the page on screen. A result for any other page came too late and must be dropped.
    func isShowing(_ pageID: String) -> Bool {
        companionPageID == nil || companionPageID == pageID
    }

    /// Makes `pageID` the page on screen and forgets what belongs to the previous one.
    ///
    /// This never suspends, so a page cannot appear together with another page's companions. Showing the same page
    /// again changes nothing. State that is keyed by comment ID stays, because it cannot match another page.
    func showCompanions(of pageID: String) {
        guard companionPageID != pageID else { return }

        if let companionPageID {
            draftCommentsByPageID[companionPageID] = draftComment.isEmpty ? nil : draftComment
        }
        draftComment = draftCommentsByPageID.removeValue(forKey: pageID) ?? CommentComposerState()
        companionPageID = pageID
        companionLoadID &+= 1

        isLoading = false
        errorMessage = nil
        comments = []
        commentErrorMessage = nil
        isPostingComment = false
        attachmentLinks = []
        breadcrumbs = []
        labels = []
        isUpdatingLabels = false
        labelEditorErrorMessage = nil
        isFavoritePage = false
        isTogglingFavorite = false
        isWatchingPage = nil
        isTogglingWatch = false
        engagementErrorMessage = nil
        backlinkCounts = .empty
        backlinkPageID = pageID
        backlinkPagesByDirection = [:]
        backlinkNextCursorByDirection = [:]
        backlinkHasNextPageByDirection = [:]
        loadingBacklinkDirections = []
        backlinkErrorMessage = nil
        resetSharingState()
    }

    /// Loads the companions of the page on screen and shows each part as it arrives. Does nothing for another page.
    ///
    /// Parts that fail to load keep their current content, so reloading a page never blanks it.
    func loadCompanions(pageID: String, appState: AppState) async {
        guard isShowing(pageID) else { return }
        showCompanions(of: pageID)
        companionLoadID &+= 1
        let loadID = companionLoadID
        isLoading = true
        errorMessage = nil
        defer {
            if loadID == companionLoadID {
                isLoading = false
            }
        }

        async let commentsLoad: Void = loadComments(pageID: pageID, loadID: loadID, appState: appState)
        async let engagementLoad: Void = loadEngagement(pageID: pageID, loadID: loadID, appState: appState)
        async let attachmentsLoad: Void = loadAttachments(pageID: pageID, loadID: loadID, appState: appState)
        _ = await (commentsLoad, engagementLoad, attachmentsLoad)
    }

    func captureLoad<Value: Sendable>(
        _ operation: () async throws -> Value
    ) async -> PageReaderLoadOutcome<Value> {
        do {
            return PageReaderLoadOutcome(value: try await operation(), errorMessage: nil)
        } catch {
            return .init(value: nil, errorMessage: error is CancellationError ? nil : error.localizedDescription)
        }
    }
}

private extension PageReaderViewModel {
    func isCurrentLoad(_ loadID: Int) -> Bool {
        loadID == companionLoadID && Task.isCancelled == false
    }

    func loadComments(pageID: String, loadID: Int, appState: AppState) async {
        let outcome = await captureLoad {
            try await appState.loadComments(pageId: pageID)
        }
        guard isCurrentLoad(loadID) else { return }

        if let loadedComments = outcome.value {
            comments = loadedComments
        }
        commentErrorMessage = outcome.errorMessage
    }

    func loadAttachments(pageID: String, loadID: Int, appState: AppState) async {
        let links = await appState.attachmentLinks(pageId: pageID)
        guard isCurrentLoad(loadID) else { return }

        let shownLinksByID = Dictionary(attachmentLinks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        attachmentLinks = links.map { link in
            shownLinksByID[link.id].map(link.fillingMissingDetails(from:)) ?? link
        }

        let detailedLinks = await appState.loadAttachmentDetails(pageId: pageID, fallbackLinks: attachmentLinks)
        guard isCurrentLoad(loadID) else { return }
        attachmentLinks = detailedLinks
    }

    func loadEngagement(pageID: String, loadID: Int, appState: AppState) async {
        let editRevision = engagementEditRevision
        async let loadedBreadcrumbs = captureLoad {
            try await appState.loadPageBreadcrumbs(pageId: pageID)
        }
        async let loadedLabels = captureLoad {
            try await appState.loadPageLabels(pageId: pageID)
        }
        async let loadedBacklinkCounts = captureLoad {
            try await appState.loadPageBacklinkCounts(pageId: pageID)
        }
        async let loadedFavoriteIDs = captureLoad {
            try await appState.loadFavoriteIds(type: .page)
        }
        async let loadedWatchStatus = captureLoad {
            try await appState.loadPageWatchStatus(pageId: pageID)
        }

        let breadcrumbsOutcome = await loadedBreadcrumbs
        let labelsOutcome = await loadedLabels
        let backlinkCountsOutcome = await loadedBacklinkCounts
        let favoriteIDsOutcome = await loadedFavoriteIDs
        let watchStatusOutcome = await loadedWatchStatus
        guard isCurrentLoad(loadID) else { return }

        breadcrumbs = breadcrumbsOutcome.value ?? breadcrumbs
        backlinkCounts = backlinkCountsOutcome.value ?? backlinkCounts
        // The user may have changed these while the older state was on its way.
        if editRevision == engagementEditRevision {
            labels = labelsOutcome.value ?? labels
            isFavoritePage = favoriteIDsOutcome.value?.contains(pageID) ?? isFavoritePage
            isWatchingPage = watchStatusOutcome.value?.watching ?? isWatchingPage
        }
        engagementErrorMessage = [
            breadcrumbsOutcome.errorMessage,
            labelsOutcome.errorMessage,
            backlinkCountsOutcome.errorMessage,
            favoriteIDsOutcome.errorMessage,
            watchStatusOutcome.errorMessage
        ].compactMap(\.self).first
    }
}

struct PageReaderLoadOutcome<Value: Sendable>: Sendable {
    let value: Value?
    let errorMessage: String?
}
