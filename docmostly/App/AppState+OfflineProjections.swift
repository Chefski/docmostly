import Foundation

/// Shows queued changes in the app before the server has them.
extension AppState {
    func setProjectedFavorite(
        type: FavoriteType,
        pageId: String?,
        spaceId: String?,
        templateId: String?,
        isFavorite: Bool
    ) {
        guard let targetID = pageId ?? spaceId ?? templateId else { return }
        var favoriteIDs = favoriteIDsByType[type] ?? []
        if isFavorite {
            favoriteIDs.insert(targetID)
        } else {
            favoriteIDs.remove(targetID)
        }
        favoriteIDsByType[type] = favoriteIDs
    }

    func clearOfflineProjections() {
        pageCommentsByID.removeAll(keepingCapacity: true)
        pageLabelsByID.removeAll(keepingCapacity: true)
        favoriteIDsByType.removeAll(keepingCapacity: true)
        pageWatchStatusByID.removeAll(keepingCapacity: true)
        spaceWatchStatusByID.removeAll(keepingCapacity: true)
    }

    /// Takes back what a queued change showed ahead of the server, once it will not be sent.
    func removeOfflineProjection(_ payload: OfflineMutationPayload) {
        switch payload {
        case .createComment(let localId, let pageId, _, _, _, _, _):
            pageCommentsByID[pageId]?.removeAll { $0.id == localId }
        case .resolveComment(_, let pageId, _):
            pageCommentsByID[pageId] = nil
        case .addPageLabels(let pageId, let labels):
            let localIDs = Set(labels.map(\.id))
            pageLabelsByID[pageId]?.removeAll { localIDs.contains($0.id) }
        case .removePageLabel(let pageId, _):
            pageLabelsByID[pageId] = nil
        case .addFavorite(let type, let pageId, let spaceId, let templateId):
            setProjectedFavorite(
                type: type, pageId: pageId, spaceId: spaceId, templateId: templateId, isFavorite: false
            )
        case .removeFavorite(let type, let pageId, let spaceId, let templateId):
            setProjectedFavorite(type: type, pageId: pageId, spaceId: spaceId, templateId: templateId, isFavorite: true)
        case .watchPage(let pageId), .unwatchPage(let pageId):
            pageWatchStatusByID[pageId] = nil
        case .watchSpace(let spaceId), .unwatchSpace(let spaceId):
            spaceWatchStatusByID[spaceId] = nil
        case .updatePage, .updatePageCRDT, .updatePageMetadata:
            removeTitleProjection(payload)
        case .movePage, .movePageToSpace:
            break
        }
    }

    private func removeTitleProjection(_ payload: OfflineMutationPayload) {
        guard let pageID = payload.pageID, let change = payload.titleChange,
              let baseTitle = change.baseTitle, change.title != baseTitle else { return }
        recordPageChange(.saved(pageID: pageID, title: baseTitle))
    }

    func applyOfflineProjections(from records: [OfflineMutationRecord]) {
        for record in records {
            applyOfflineProjection(record.payload)
        }
    }

    // swiftlint:disable cyclomatic_complexity
    private func applyOfflineProjection(_ payload: OfflineMutationPayload) {
        switch payload {
        case .createComment(let localId, let pageId, let content, let plainText, let type, let selection, _):
            applyProjectedCommentCreation(
                localId: localId,
                pageId: pageId,
                body: CommentBody(jsonString: content) ?? CommentBody(plainText: plainText),
                type: type,
                selection: selection
            )
        case .resolveComment(let commentId, let pageId, let resolved):
            applyProjectedCommentResolution(commentId: commentId, pageId: pageId, resolved: resolved)
        case .addPageLabels(let pageId, let labels):
            applyProjectedPageLabels(pageId: pageId, labels: labels)
        case .removePageLabel(let pageId, let labelId):
            pageLabelsByID[pageId]?.removeAll { $0.id == labelId }
        case .addFavorite(let type, let pageId, let spaceId, let templateId):
            setProjectedFavorite(
                type: type,
                pageId: pageId,
                spaceId: spaceId,
                templateId: templateId,
                isFavorite: true
            )
        case .removeFavorite(let type, let pageId, let spaceId, let templateId):
            setProjectedFavorite(
                type: type,
                pageId: pageId,
                spaceId: spaceId,
                templateId: templateId,
                isFavorite: false
            )
        case .watchPage(let pageId):
            pageWatchStatusByID[pageId] = true
        case .unwatchPage(let pageId):
            pageWatchStatusByID[pageId] = false
        case .watchSpace(let spaceId):
            spaceWatchStatusByID[spaceId] = true
        case .unwatchSpace(let spaceId):
            spaceWatchStatusByID[spaceId] = false
        case .updatePage, .updatePageCRDT, .updatePageMetadata, .movePage, .movePageToSpace:
            break
        }
    }
    // swiftlint:enable cyclomatic_complexity

    private func applyProjectedCommentCreation(
        localId: String,
        pageId: String,
        body: CommentBody,
        type: DocmostCommentType,
        selection: String?
    ) {
        let comment = DocmostComment(
            id: localId,
            content: body.plainText,
            selection: selection,
            type: type.rawValue,
            creatorId: currentUser?.user.id ?? "offline",
            pageId: pageId,
            workspaceId: currentUser?.workspace.id,
            createdAt: Date.now,
            creator: currentUser?.user,
            body: body
        )
        applyReplayedComment(comment)
    }

    private func applyProjectedPageLabels(pageId: String, labels: [OfflinePageLabel]) {
        var projectedLabels = pageLabelsByID[pageId] ?? []
        var existingIDs = Set(projectedLabels.map(\.id))
        var existingNames = Set(projectedLabels.map(\.name))
        let now = Date.now
        for label in labels {
            guard existingIDs.contains(label.id) == false, existingNames.contains(label.name) == false else {
                continue
            }

            projectedLabels.append(DocmostLabel(
                id: label.id,
                name: label.name,
                type: .page,
                workspaceId: currentUser?.workspace.id,
                createdAt: now,
                updatedAt: now
            ))
            existingIDs.insert(label.id)
            existingNames.insert(label.name)
        }
        pageLabelsByID[pageId] = projectedLabels
    }

    private func applyProjectedCommentResolution(commentId: String, pageId: String, resolved: Bool) {
        if var comments = pageCommentsByID[pageId],
           let index = comments.firstIndex(where: { $0.id == commentId }) {
            let existing = comments[index]
            comments[index] = DocmostComment(
                id: existing.id,
                content: existing.content,
                selection: existing.selection,
                type: existing.type,
                creatorId: existing.creatorId,
                pageId: existing.pageId,
                parentCommentId: existing.parentCommentId,
                resolvedById: resolved ? currentUser?.user.id : nil,
                resolvedAt: resolved ? Date.now : nil,
                workspaceId: existing.workspaceId,
                createdAt: existing.createdAt,
                editedAt: existing.editedAt,
                deletedAt: existing.deletedAt,
                creator: existing.creator,
                resolvedBy: resolved ? currentUser?.user : nil
            )
            pageCommentsByID[pageId] = comments
        }
    }

    func applyReplayedComment(_ comment: DocmostComment, replacingLocalID localID: String? = nil) {
        var comments = pageCommentsByID[comment.pageId] ?? []
        if let localID, let index = comments.firstIndex(where: { $0.id == localID }) {
            comments[index] = comment
        } else if let index = comments.firstIndex(where: { $0.id == comment.id }) {
            comments[index] = comment
        } else {
            comments.append(comment)
        }
        pageCommentsByID[comment.pageId] = comments
    }
}
