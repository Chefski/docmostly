import Foundation
import Observation

@MainActor
@Observable
final class PageReaderViewModel {
    var comments: [DocmostComment] = [] {
        didSet {
            rebuildCommentBuckets()
        }
    }
    private(set) var openComments: [DocmostComment] = []
    private(set) var resolvedComments: [DocmostComment] = []
    var attachmentLinks: [DocmostAttachmentLink] = []
    var pageShare: DocmostPageShare?
    var pageRestrictionInfo: DocmostPageRestrictionInfo?
    var pagePermissionMembers: [DocmostPagePermissionMember] = []
    var isLoading = false
    var errorMessage: String?
    var commentErrorMessage: String?
    var sharingErrorMessage: String?
    var isLoadingSharingState = false
    var isUpdatingShare = false
    var draftComment = CommentComposerState()
    /// Not observed, because views create missing drafts while they render. The drafts themselves are observable.
    @ObservationIgnored var replyDraftsByCommentID: [String: CommentComposerState] = [:]
    var editDraftsByCommentID: [String: CommentComposerState] = [:]
    var commentErrorsByID: [String: String] = [:]
    private var postingCommentPageIDs: Set<String> = []
    var postingReplyIDs: Set<String> = []
    var editingCommentIDs: Set<String> = []
    var updatingCommentIDs: Set<String> = []
    var deletingCommentIDs: Set<String> = []
    var resolvingCommentIDs: Set<String> = []
    var breadcrumbs: [DocmostPage] = []
    var labels: [DocmostLabel] = []
    var backlinkCounts = DocmostBacklinkCounts.empty
    var backlinkPagesByDirection: [DocmostBacklinkDirection: [DocmostBacklinkPage]] = [:]
    var backlinkNextCursorByDirection: [DocmostBacklinkDirection: String?] = [:]
    var backlinkHasNextPageByDirection: [DocmostBacklinkDirection: Bool] = [:]
    var loadingBacklinkDirections: Set<PageReaderBacklinkLoadKey> = []
    var backlinkPageID: String?
    var backlinkErrorMessage: String?
    var isFavoritePage = false
    var isWatchingPage: Bool?
    var isTogglingFavorite = false
    var isTogglingWatch = false
    var isUpdatingLabels = false
    var engagementErrorMessage: String?
    var labelEditorErrorMessage: String?

    /// The page that everything above belongs to.
    @ObservationIgnored var companionPageID: String?
    /// Changes whenever the results of earlier companion loads stop being wanted.
    @ObservationIgnored var companionLoadID = 0
    /// Changes when the user edits labels, favorite, or watch state, so a load that was already running keeps it.
    @ObservationIgnored var engagementEditRevision = 0
    /// Unsent comments of pages that are not on screen.
    @ObservationIgnored var draftCommentsByPageID: [String: CommentComposerState] = [:]

    var openCommentCount: Int {
        openComments.count
    }

    var resolvedCommentCount: Int {
        resolvedComments.count
    }

    func toggleFavorite(pageID: String, appState: AppState) async {
        guard isShowing(pageID), isTogglingFavorite == false else { return }

        isTogglingFavorite = true
        engagementEditRevision &+= 1
        engagementErrorMessage = nil
        let wasFavorite = isFavoritePage
        isFavoritePage.toggle()
        defer {
            if isShowing(pageID) {
                isTogglingFavorite = false
                engagementEditRevision &+= 1
            }
        }

        do {
            if wasFavorite {
                try await appState.removeFavorite(type: .page, pageId: pageID)
            } else {
                try await appState.addFavorite(type: .page, pageId: pageID)
            }
        } catch {
            guard isShowing(pageID) else { return }
            isFavoritePage = wasFavorite
            engagementErrorMessage = error.localizedDescription
        }
    }

    func toggleWatch(pageID: String, appState: AppState) async {
        guard isShowing(pageID), isTogglingWatch == false else { return }

        isTogglingWatch = true
        engagementEditRevision &+= 1
        engagementErrorMessage = nil
        defer {
            if isShowing(pageID) {
                isTogglingWatch = false
                engagementEditRevision &+= 1
            }
        }

        do {
            let response: WatchStatusResponse
            if isWatchingPage == true {
                response = try await appState.unwatchPage(pageId: pageID)
            } else {
                response = try await appState.watchPage(pageId: pageID)
            }
            guard isShowing(pageID) else { return }
            isWatchingPage = response.watching
        } catch {
            guard isShowing(pageID) else { return }
            engagementErrorMessage = error.localizedDescription
        }
    }

    func addLabel(named draftName: String, pageID: String, appState: AppState) async {
        guard isShowing(pageID), isUpdatingLabels == false else { return }

        let normalizedName = DocmostLabelNameValidator.normalized(draftName)
        if let validationMessage = DocmostLabelNameValidator.validationMessage(
            for: normalizedName,
            existingLabels: labels
        ) {
            labelEditorErrorMessage = validationMessage
            return
        }

        isUpdatingLabels = true
        engagementEditRevision &+= 1
        labelEditorErrorMessage = nil
        defer { finishUpdatingLabels(pageID: pageID) }

        do {
            let updatedLabels = try await appState.addPageLabels(pageId: pageID, names: [normalizedName])
            guard isShowing(pageID) else { return }
            labels = updatedLabels
        } catch {
            guard isShowing(pageID) else { return }
            labelEditorErrorMessage = error.localizedDescription
        }
    }

    func removeLabel(_ label: DocmostLabel, pageID: String, appState: AppState) async {
        guard isShowing(pageID), isUpdatingLabels == false else { return }

        isUpdatingLabels = true
        engagementEditRevision &+= 1
        labelEditorErrorMessage = nil
        defer { finishUpdatingLabels(pageID: pageID) }

        do {
            try await appState.removePageLabel(pageId: pageID, labelId: label.id)
            guard isShowing(pageID) else { return }
            labels.removeAll { $0.id == label.id }
        } catch {
            guard isShowing(pageID) else { return }
            labelEditorErrorMessage = error.localizedDescription
        }
    }

    private func finishUpdatingLabels(pageID: String) {
        guard isShowing(pageID) else { return }
        isUpdatingLabels = false
        engagementEditRevision &+= 1
    }

    /// Whether a comment on the page on screen is on its way. It stays true while the reader visits another page.
    var isPostingComment: Bool {
        guard let companionPageID else { return postingCommentPageIDs.isEmpty == false }
        return postingCommentPageIDs.contains(companionPageID)
    }

    func postComment(pageID: String, appState: AppState) async {
        let draft = draftComment
        guard draft.isEmpty == false, postingCommentPageIDs.contains(pageID) == false else { return }
        let body = draft.body

        postingCommentPageIDs.insert(pageID)
        commentErrorMessage = nil
        defer { postingCommentPageIDs.remove(pageID) }

        do {
            let comment = try await appState.addPageComment(pageId: pageID, body: body)
            draft.reset(ifStill: body)
            guard isShowing(pageID) else { return }
            applyCreatedComment(comment)
        } catch {
            guard isShowing(pageID) else { return }
            commentErrorMessage = error.localizedDescription
        }
    }

    func postReply(to parentComment: DocmostComment, pageID: String, appState: AppState) async {
        let draft = replyDraft(for: parentComment.id)
        guard canSubmitReply(to: parentComment, draft: draft) else {
            return
        }
        let body = draft.body

        postingReplyIDs.insert(parentComment.id)
        commentErrorMessage = nil
        commentErrorsByID[parentComment.id] = nil
        defer { postingReplyIDs.remove(parentComment.id) }

        do {
            let reply = try await appState.addCommentReply(
                pageId: pageID,
                parentCommentId: parentComment.id,
                body: body
            )
            guard isShowing(pageID) else {
                draft.reset(ifStill: body)
                return
            }
            applyCreatedReply(reply, parentCommentID: parentComment.id, postedBody: body)
        } catch {
            guard isShowing(pageID) else { return }
            commentErrorMessage = error.localizedDescription
            commentErrorsByID[parentComment.id] = error.localizedDescription
        }
    }

    func isResolvingComment(id: String) -> Bool {
        resolvingCommentIDs.contains(id)
    }

    func isPostingReply(to commentID: String) -> Bool {
        postingReplyIDs.contains(commentID)
    }

    func isEditingComment(id: String) -> Bool {
        editingCommentIDs.contains(id)
    }

    func isUpdatingComment(id: String) -> Bool {
        updatingCommentIDs.contains(id)
    }

    func isDeletingComment(id: String) -> Bool {
        deletingCommentIDs.contains(id)
    }

    func canSubmitReply(to parentComment: DocmostComment, draft: CommentComposerState? = nil) -> Bool {
        let replyDraft = draft ?? self.replyDraft(for: parentComment.id)
        return parentComment.parentCommentId == nil
            && parentComment.isLocallyQueued == false
            && postingReplyIDs.contains(parentComment.id) == false
            && replyDraft.isEmpty == false
    }

    func replyDraft(for commentID: String) -> CommentComposerState {
        if let draft = replyDraftsByCommentID[commentID] {
            return draft
        }

        let draft = CommentComposerState()
        replyDraftsByCommentID[commentID] = draft
        return draft
    }

    func beginEditing(_ comment: DocmostComment) {
        guard comment.isNativelyEditable else { return }
        editDraftsByCommentID[comment.id] = CommentComposerState(body: comment.body)
        editingCommentIDs.insert(comment.id)
        commentErrorsByID[comment.id] = nil
    }

    func cancelEditing(commentID: String) {
        editDraftsByCommentID[commentID] = nil
        editingCommentIDs.remove(commentID)
    }

    func updateComment(_ comment: DocmostComment, appState: AppState) async {
        guard comment.isNativelyEditable else { return }
        guard let draft = editDraftsByCommentID[comment.id], draft.isEmpty == false else { return }
        let body = draft.body
        guard updatingCommentIDs.contains(comment.id) == false else { return }

        updatingCommentIDs.insert(comment.id)
        commentErrorMessage = nil
        commentErrorsByID[comment.id] = nil
        defer { updatingCommentIDs.remove(comment.id) }

        do {
            let updatedComment = try await appState.updateComment(comment, body: body)
            applyEditedComment(updatedComment)
        } catch {
            guard isShowing(comment.pageId) else { return }
            commentErrorMessage = error.localizedDescription
            commentErrorsByID[comment.id] = error.localizedDescription
        }
    }

    func deleteComment(
        _ comment: DocmostComment,
        appState: AppState,
        removeInlineComment: ((String) async -> Void)? = nil
    ) async {
        guard deletingCommentIDs.contains(comment.id) == false else { return }

        deletingCommentIDs.insert(comment.id)
        commentErrorMessage = nil
        commentErrorsByID[comment.id] = nil
        defer { deletingCommentIDs.remove(comment.id) }

        do {
            try await appState.deleteComment(commentId: comment.id)
            removeComment(id: comment.id)
            if comment.type == DocmostCommentType.inline.rawValue {
                await removeInlineComment?(comment.id)
            }
        } catch {
            guard isShowing(comment.pageId) else { return }
            commentErrorMessage = error.localizedDescription
            commentErrorsByID[comment.id] = error.localizedDescription
        }
    }

    func toggleResolved(
        _ comment: DocmostComment,
        pageID: String,
        appState: AppState,
        markInlineCommentResolved: ((String, Bool) async -> Void)? = nil
    ) async {
        guard resolvingCommentIDs.contains(comment.id) == false else { return }

        let targetResolvedState = comment.isResolved == false
        let optimisticComment = comment.projectingResolution(
            resolved: targetResolvedState,
            resolvedBy: appState.currentUser?.user
        )
        resolvingCommentIDs.insert(comment.id)
        commentErrorMessage = nil
        commentErrorsByID[comment.id] = nil
        applyUpdatedComment(optimisticComment)
        await markInlineCommentResolved?(comment.id, targetResolvedState)
        defer {
            resolvingCommentIDs.remove(comment.id)
        }

        do {
            let updatedComment = try await appState.resolveComment(
                commentId: comment.id,
                pageId: pageID,
                resolved: targetResolvedState
            )
            applyUpdatedComment(updatedComment)
        } catch {
            applyUpdatedComment(comment)
            await markInlineCommentResolved?(comment.id, comment.isResolved)
            guard isShowing(pageID) else { return }
            commentErrorMessage = error.localizedDescription
            commentErrorsByID[comment.id] = error.localizedDescription
        }
    }

    func applyCreatedComment(_ comment: DocmostComment) {
        if let index = comments.firstIndex(where: { $0.id == comment.id }) {
            comments[index] = comment
        } else {
            comments.append(comment)
        }
    }

    func applyCreatedReply(_ reply: DocmostComment, parentCommentID: String, postedBody: CommentBody) {
        applyCreatedComment(reply)
        replyDraftsByCommentID[parentCommentID]?.reset(ifStill: postedBody)
        commentErrorsByID[parentCommentID] = nil
    }

    func applyUpdatedComment(_ comment: DocmostComment) {
        if let index = comments.firstIndex(where: { $0.id == comment.id }) {
            comments[index] = comment
        }
    }

    func applyEditedComment(_ comment: DocmostComment) {
        applyUpdatedComment(comment)
        editDraftsByCommentID[comment.id] = nil
        editingCommentIDs.remove(comment.id)
        commentErrorsByID[comment.id] = nil
    }

    func removeComment(id: String) {
        let idsToRemove = Set(commentThreadIDs(rootID: id))
        comments.removeAll { idsToRemove.contains($0.id) }
        for commentID in idsToRemove {
            resolvingCommentIDs.remove(commentID)
            postingReplyIDs.remove(commentID)
            editingCommentIDs.remove(commentID)
            updatingCommentIDs.remove(commentID)
            deletingCommentIDs.remove(commentID)
            replyDraftsByCommentID[commentID] = nil
            editDraftsByCommentID[commentID] = nil
            commentErrorsByID[commentID] = nil
        }
    }

    private func rebuildCommentBuckets() {
        let topLevelComments = comments.filter { $0.parentCommentId == nil }
        openComments = topLevelComments.filter { $0.isResolved == false }
        resolvedComments = topLevelComments.filter(\.isResolved)
    }

    private func commentThreadIDs(rootID: String) -> [String] {
        var ids = [rootID]
        var pending = [rootID]

        while let parentID = pending.popLast() {
            let childIDs = comments
                .filter { $0.parentCommentId == parentID }
                .map(\.id)
            ids.append(contentsOf: childIDs)
            pending.append(contentsOf: childIDs)
        }

        return ids
    }

    func isLoadingBacklinks(pageID: String, direction: DocmostBacklinkDirection) -> Bool {
        loadingBacklinkDirections.contains(PageReaderBacklinkLoadKey(pageID: pageID, direction: direction))
    }
}

extension PageReaderViewModel {
    func resetSharingState() {
        pageShare = nil
        pageRestrictionInfo = nil
        pagePermissionMembers = []
        sharingErrorMessage = nil
        isLoadingSharingState = false
        isUpdatingShare = false
    }

    func loadSharingState(pageID: String, appState: AppState) async {
        guard isShowing(pageID) else { return }
        isLoadingSharingState = true
        sharingErrorMessage = nil
        defer {
            if isShowing(pageID) {
                isLoadingSharingState = false
            }
        }

        async let loadedShare = captureLoad {
            try await appState.loadPageShare(pageId: pageID)
        }
        async let loadedRestriction = captureLoad {
            try await appState.loadPageRestrictionInfo(pageId: pageID)
        }

        let shareOutcome = await loadedShare
        guard isShowing(pageID) else { return }
        pageShare = shareOutcome.value ?? nil

        let restrictionOutcome = await loadedRestriction
        guard isShowing(pageID) else { return }
        pageRestrictionInfo = restrictionOutcome.value ?? nil

        if let info = pageRestrictionInfo, info.hasDirectRestriction {
            let membersOutcome = await captureLoad {
                try await appState.loadPagePermissionMembers(pageId: pageID)
            }
            guard isShowing(pageID) else { return }
            pagePermissionMembers = membersOutcome.value ?? []
            sharingErrorMessage = membersOutcome.errorMessage
        } else {
            pagePermissionMembers = []
        }

        sharingErrorMessage = sharingErrorMessage ??
            shareOutcome.errorMessage ??
            restrictionOutcome.errorMessage
    }

    func setPublicSharing(_ isEnabled: Bool, pageID: String, appState: AppState) async {
        guard isShowing(pageID), isUpdatingShare == false else { return }

        isUpdatingShare = true
        sharingErrorMessage = nil
        defer {
            if isShowing(pageID) {
                isUpdatingShare = false
            }
        }

        do {
            if isEnabled {
                let share = try await appState.createPageShare(pageId: pageID)
                guard isShowing(pageID) else { return }
                pageShare = share
            } else if let shareID = pageShare?.id {
                try await appState.deletePageShare(shareId: shareID)
                guard isShowing(pageID) else { return }
                pageShare = nil
            }
        } catch {
            guard isShowing(pageID) else { return }
            sharingErrorMessage = error.localizedDescription
        }
    }

    func updateShareOptions(
        pageID: String,
        includeSubPages: Bool? = nil,
        searchIndexing: Bool? = nil,
        appState: AppState
    ) async {
        guard isShowing(pageID), isUpdatingShare == false, let shareID = pageShare?.id else { return }

        isUpdatingShare = true
        sharingErrorMessage = nil
        defer {
            if isShowing(pageID) {
                isUpdatingShare = false
            }
        }

        do {
            let share = try await appState.updatePageShare(
                shareId: shareID,
                includeSubPages: includeSubPages,
                searchIndexing: searchIndexing
            )
            guard isShowing(pageID) else { return }
            pageShare = share
        } catch {
            guard isShowing(pageID) else { return }
            sharingErrorMessage = error.localizedDescription
            await loadSharingState(pageID: pageID, appState: appState)
        }
    }
}

nonisolated struct PageReaderBacklinkLoadKey: Hashable, Sendable {
    let pageID: String
    let direction: DocmostBacklinkDirection
}
