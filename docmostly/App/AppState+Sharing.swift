import Foundation

extension AppState {
    func loadAttachmentDetails(
        pageId: String,
        fallbackLinks: [DocmostAttachmentLink]
    ) async -> [DocmostAttachmentLink] {
        let incompleteLinks = fallbackLinks.filter { $0.createdAt == nil }
        guard incompleteLinks.isEmpty == false, let apiClient, let session = sessionClient else {
            return fallbackLinks
        }

        let attachments = await Self.loadAttachments(ids: incompleteLinks.map(\.id), using: apiClient)
        guard attachments.isEmpty == false, session.isCurrent else { return fallbackLinks }

        isOffline = false
        let links = fallbackLinks.map { link in
            attachments[link.id].map(DocmostAttachmentLink.init(attachment:)) ?? link
        }
        if let cacheScope {
            scheduleCacheWrite(.saveAttachmentLinks(pageId: pageId, links: links, scope: cacheScope))
        }
        return links
    }

    /// Loads attachment details a few at a time. Attachments that fail to load are left out.
    private static func loadAttachments(
        ids: [String],
        using apiClient: DocmostAPIClient
    ) async -> [String: DocmostAttachment] {
        let maximumConcurrentRequests = 6
        return await withTaskGroup(of: (String, DocmostAttachment?).self) { group in
            var remainingIDs = ids[...]
            func addNextRequest() {
                guard let id = remainingIDs.popFirst() else { return }
                group.addTask {
                    (id, try? await apiClient.send(.attachmentInfo(attachmentId: id)))
                }
            }

            for _ in 0..<maximumConcurrentRequests {
                addNextRequest()
            }
            var attachments: [String: DocmostAttachment] = [:]
            for await (id, attachment) in group {
                attachments[id] = attachment
                addNextRequest()
            }
            return attachments
        }
    }

    func loadPageShare(pageId: String) async throws -> DocmostPageShare? {
        guard let apiClient = sessionClient else {
            throw APIError.connectionFailed("Public sharing requires a network connection.")
        }

        do {
            let share: DocmostPageShare? = try await apiClient.send(
                .shareForPage(pageId: pageId),
                as: DocmostPageShare?.self
            )
            isOffline = false
            return share
        } catch APIError.httpStatus(let status, _) where status == 404 {
            isOffline = false
            return nil
        } catch {
            throw error
        }
    }

    func createPageShare(pageId: String) async throws -> DocmostPageShare {
        guard let apiClient = sessionClient else {
            throw APIError.connectionFailed("Creating public shares requires a network connection.")
        }

        let share: DocmostPageShare = try await apiClient.send(.createShare(pageId: pageId))
        isOffline = false
        return share
    }

    func updatePageShare(
        shareId: String,
        includeSubPages: Bool? = nil,
        searchIndexing: Bool? = nil
    ) async throws -> DocmostPageShare {
        guard let apiClient = sessionClient else {
            throw APIError.connectionFailed("Updating public shares requires a network connection.")
        }

        let share: DocmostPageShare = try await apiClient.send(.updateShare(
            shareId: shareId,
            includeSubPages: includeSubPages,
            searchIndexing: searchIndexing
        ))
        isOffline = false
        return share
    }

    func deletePageShare(shareId: String) async throws {
        guard let apiClient = sessionClient else {
            throw APIError.connectionFailed("Deleting public shares requires a network connection.")
        }

        try await apiClient.sendVoid(.deleteShare(shareId: shareId))
        isOffline = false
    }

    func loadPageRestrictionInfo(pageId: String) async throws -> DocmostPageRestrictionInfo? {
        guard let apiClient = sessionClient else {
            throw APIError.connectionFailed("Page restrictions require a network connection.")
        }

        do {
            let info: DocmostPageRestrictionInfo = try await apiClient.send(.pageRestrictionInfo(pageId: pageId))
            isOffline = false
            return info
        } catch APIError.httpStatus(let status, _) where status == 404 {
            isOffline = false
            return nil
        }
    }

    func loadPagePermissionMembers(pageId: String) async throws -> [DocmostPagePermissionMember] {
        guard let apiClient = sessionClient else {
            throw APIError.connectionFailed("Page permissions require a network connection.")
        }

        let members: [DocmostPagePermissionMember] = try await apiClient.sendAllPages {
            .pagePermissions(pageId: pageId, cursor: $0, limit: 100)
        }
        isOffline = false
        return members
    }
}
