import Foundation
import Observation

@MainActor
@Observable
final class PageTreeViewModel {
    private static let maximumConcurrentLoads = 6

    private(set) var nodes: [PageTreeNode] = []
    private(set) var visibleNodes: [PageTreeVisibleNode] = []
    private var expandedIDs: Set<String> = []
    private var activeChildLoadTokens: [String: Int] = [:]
    private var nextChildLoadToken = 0
    /// Changes when another load of the whole tree replaces the running ones.
    private var treeRevision = 0
    @ObservationIgnored private var spaceID: String?
    /// Whether this space's cached pages were shown. Until then the tree is empty or only holds new pages.
    @ObservationIgnored private var hasShownTree = false
    @ObservationIgnored private var appliedChangeRevision = 0
    /// Moves that are shown but not confirmed yet, oldest first.
    @ObservationIgnored private var pendingMoves: [PendingMove] = []
    @ObservationIgnored private var nextMoveID = 0
    var isLoading = false
    var isPerformingAction = false
    var errorMessage: String?

    var isLoadingTrash = false
    var trashPages: [DocmostPage] = []
    var trashErrorMessage: String?
    @ObservationIgnored var trashSpaceID: String?

    var isLoadingSpaceActions = false
    var isFavoriteSpace = false
    var isWatchingSpace: Bool?
    var isTogglingSpaceFavorite = false
    var isTogglingSpaceWatch = false
    var spaceActionErrorMessage: String?
    @ObservationIgnored var spaceActionSpaceID: String?
    @ObservationIgnored var spaceActionLoadID = 0

    var isPerformingSpaceAction: Bool {
        isLoadingSpaceActions || isTogglingSpaceFavorite || isTogglingSpaceWatch
    }

    func loadRoot(spaceId: String, appState: AppState) async {
        showSpace(spaceId, appState: appState)
        treeRevision &+= 1
        activeChildLoadTokens.removeAll()
        let loadRevision = treeRevision
        let changeRevision = appState.pageChangeLog.revision
        isLoading = true
        errorMessage = nil
        defer {
            if loadRevision == treeRevision {
                isLoading = false
            }
        }

        do {
            async let refreshedPages = appState.loadSidebarPages(spaceId: spaceId)

            if hasShownTree == false {
                let cachedNodes = await Self.makeTree(from: appState.loadCachedPageTree(spaceId: spaceId))
                guard loadRevision == treeRevision else { return }
                show(cachedNodes, applyingChangesAfter: 0, from: appState)
                hasShownTree = true
            }

            let pages = try await refreshedPages
            guard loadRevision == treeRevision else { return }
            let refreshedNodes = pages
                .map(PageTreeNode.init(page:))
                .sortedByPosition()
                .preservingDescendants(from: nodes)
                .replacingChildren([:], isRootFresh: true)
            show(refreshedNodes, applyingChangesAfter: changeRevision, from: appState)

            await reloadExpandedNodes(loadRevision: loadRevision, appState: appState)
        } catch is CancellationError {
            return
        } catch {
            guard loadRevision == treeRevision else { return }
            errorMessage = error.localizedDescription
        }
    }

    func clearPages() {
        treeRevision &+= 1
        activeChildLoadTokens.removeAll()
        isLoading = false
        spaceID = nil
        hasShownTree = false
        nodes = []
        expandedIDs = []
        rebuildVisibleNodes()
    }

    /// Applies the changes that this app made to pages since the last call, without reloading.
    func applyPageChanges(from appState: AppState) {
        let revision = appState.pageChangeLog.revision
        guard revision != appliedChangeRevision else { return }

        show(nodes, applyingChangesAfter: appliedChangeRevision, from: appState)
        appliedChangeRevision = revision
    }

    func toggle(node: PageTreeNode, appState: AppState) async {
        guard toggleExpansion(node: node),
              let result = await loadChildren(for: node, appState: appState) else {
            return
        }
        applyLoadedChildren(result, appState: appState)
    }

    @discardableResult
    func toggleExpansion(node: PageTreeNode) -> Bool {
        if expandedIDs.contains(node.id) {
            expandedIDs.remove(node.id)
            rebuildVisibleNodes()
            return false
        }

        expandedIDs.insert(node.id)
        rebuildVisibleNodes()
        return node.hasChildren && node.isChildrenLoaded == false
    }

    func loadChildren(for node: PageTreeNode, appState: AppState) async -> PageTreeChildLoadResult? {
        guard let currentNode = nodes.node(id: node.id),
              currentNode.hasChildren,
              currentNode.isChildrenLoaded == false,
              activeChildLoadTokens[node.id] == nil else { return nil }
        let loadRevision = treeRevision
        let changeRevision = appState.pageChangeLog.revision
        nextChildLoadToken &+= 1
        let loadToken = nextChildLoadToken
        activeChildLoadTokens[node.id] = loadToken
        defer {
            if activeChildLoadTokens[node.id] == loadToken {
                activeChildLoadTokens.removeValue(forKey: node.id)
            }
        }

        do {
            return PageTreeChildLoadResult(
                parentID: node.id,
                treeRevision: loadRevision,
                changeRevision: changeRevision,
                childNodes: try await Self.children(of: currentNode, appState: appState)
            )
        } catch is CancellationError {
            return nil
        } catch {
            if loadRevision == treeRevision, activeChildLoadTokens[node.id] == loadToken {
                errorMessage = error.localizedDescription
            }
            return nil
        }
    }

    func applyLoadedChildren(_ result: PageTreeChildLoadResult, appState: AppState) {
        guard result.treeRevision == treeRevision else { return }

        show(
            nodes.replacingChildren([result.parentID: result.childNodes]),
            applyingChangesAfter: result.changeRevision,
            from: appState
        )
    }
}

// MARK: - Page actions

extension PageTreeViewModel {
    func createPage(
        title: String,
        parentPageId: String?,
        spaceId: String,
        appState: AppState
    ) async -> DocmostPage? {
        await performAction {
            if let parentPageId {
                try await ensureChildrenLoaded(parentPageId: parentPageId, appState: appState)
                expandedIDs.insert(parentPageId)
                rebuildVisibleNodes()
            }

            let page = try await appState.createPage(
                spaceId: spaceId,
                parentPageId: parentPageId,
                title: title.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
            )
            applyPageChanges(from: appState)
            appState.selectPage(id: page.slugId, spaceID: page.spaceId, revealSpaceInSidebar: true)
            return page
        }
    }

    func duplicatePage(_ node: PageTreeNode, targetSpaceId: String?, appState: AppState) async -> Bool {
        let page: DocmostPage? = await performAction {
            let page = try await appState.duplicatePage(pageId: node.id, spaceId: targetSpaceId)
            applyPageChanges(from: appState)
            appState.selectPage(id: page.slugId, spaceID: page.spaceId, revealSpaceInSidebar: true)
            return page
        }
        return page != nil
    }

    func movePageToSpace(_ node: PageTreeNode, targetSpaceId: String, appState: AppState) async -> Bool {
        let moved: Bool? = await performAction {
            try await appState.movePageToSpace(pageId: node.id, spaceId: targetSpaceId)
            applyPageChanges(from: appState)
            appState.selectSpace(id: targetSpaceId, clearsPage: appState.selectedPageID == node.slugId)
            return true
        }
        return moved == true
    }

    func deletePage(_ node: PageTreeNode, appState: AppState) async {
        await performAction {
            try await appState.deletePage(pageId: node.id)
            applyPageChanges(from: appState)
            if appState.selectedPageID == node.slugId {
                appState.clearSelectedPage()
            }
            return ()
        }
    }

    /// Shows the move at once and moves the page back if the server refuses it.
    func movePage(sourceID: String, operation: PageTreeDropOperation, appState: AppState) async {
        errorMessage = nil
        if case .makeChild(let targetID) = operation, appState.isOffline == false {
            // The new position has to follow the existing subpages. If they cannot be loaded, the move still has to
            // go out or be queued, so it uses the ones that are known.
            isPerformingAction = true
            try? await ensureChildrenLoaded(parentPageId: targetID, appState: appState)
            isPerformingAction = false
        }

        let moveID: Int
        let payload: PageTreeMovePayload
        do {
            payload = try nodes.movePayload(sourceID: sourceID, operation: operation)
            moveID = showMove(payload)
        } catch {
            errorMessage = error.localizedDescription
            return
        }

        do {
            try await appState.movePage(payload)
            pendingMoves.removeAll { $0.id == moveID }
            applyPageChanges(from: appState)
        } catch {
            undoMove(id: moveID)
            guard error is CancellationError == false else { return }
            errorMessage = error.localizedDescription
        }
    }

    private func showMove(_ payload: PageTreeMovePayload) -> Int {
        let node = nodes.node(id: payload.pageId)
        nextMoveID &+= 1
        pendingMoves.append(PendingMove(
            id: nextMoveID,
            payload: payload,
            originParentID: node?.parentPageId,
            originPosition: node?.position
        ))
        nodes.move(pageID: payload.pageId, toParent: payload.parentPageId, position: payload.position)
        rebuildVisibleNodes()
        return nextMoveID
    }

    private func undoMove(id moveID: Int) {
        guard let index = pendingMoves.firstIndex(where: { $0.id == moveID }) else { return }
        let move = pendingMoves.remove(at: index)
        let pageID = move.payload.pageId

        // The page is shown where a newer move put it. If that one fails too, the page goes back to where it was
        // before both.
        if let newerIndex = pendingMoves[index...].firstIndex(where: { $0.payload.pageId == pageID }) {
            pendingMoves[newerIndex].originParentID = move.originParentID
            pendingMoves[newerIndex].originPosition = move.originPosition
            return
        }

        guard let node = nodes.node(id: pageID),
              node.parentPageId == move.payload.parentPageId,
              node.position == move.payload.position else { return }
        nodes.move(pageID: pageID, toParent: move.originParentID, position: move.originPosition)
        rebuildVisibleNodes()
    }

    private func ensureChildrenLoaded(parentPageId: String, appState: AppState) async throws {
        guard let parent = nodes.node(id: parentPageId),
              parent.hasChildren,
              parent.isChildrenLoaded == false else { return }
        let changeRevision = appState.pageChangeLog.revision
        let children = try await Self.children(of: parent, appState: appState)
        show(
            nodes.replacingChildren([parentPageId: children]),
            applyingChangesAfter: changeRevision,
            from: appState
        )
    }

    private func performAction<Result>(_ action: () async throws -> Result) async -> Result? {
        isPerformingAction = true
        errorMessage = nil
        defer { isPerformingAction = false }

        do {
            return try await action()
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }
}

// MARK: - Tree loading

private extension PageTreeViewModel {
    func showSpace(_ newSpaceID: String, appState: AppState) {
        guard spaceID != newSpaceID else {
            applyPageChanges(from: appState)
            return
        }

        spaceID = newSpaceID
        hasShownTree = false
        appliedChangeRevision = appState.pageChangeLog.revision
        nodes = []
        rebuildVisibleNodes()
        clearTrash()
    }

    /// Shows a tree together with the changes it may not contain yet.
    func show(_ newNodes: [PageTreeNode], applyingChangesAfter revision: Int, from appState: AppState) {
        guard let spaceID else { return }

        var updatedNodes = newNodes
        // Offline, a load returns the cache, which contains none of this session's changes.
        for change in appState.pageChangeLog.changes(after: appState.isOffline ? 0 : revision) {
            updatedNodes.apply(change, spaceID: spaceID)
        }
        for move in pendingMoves {
            updatedNodes.move(
                pageID: move.payload.pageId,
                toParent: move.payload.parentPageId,
                position: move.payload.position
            )
        }
        guard updatedNodes != nodes else { return }
        nodes = updatedNodes
        rebuildVisibleNodes()
    }

    /// Reloads the subpages of every expanded page, one level of the tree at a time.
    func reloadExpandedNodes(loadRevision: Int, appState: AppState) async {
        var requestedIDs: Set<String> = []
        var previousLevelIDs: Set<String>?

        while true {
            let parents = nodes.expandedNodes(below: previousLevelIDs, expandedIDs: expandedIDs)
                .filter { requestedIDs.insert($0.id).inserted }
            guard parents.isEmpty == false else { return }

            let changeRevision = appState.pageChangeLog.revision
            let outcomes = await Self.loadChildren(of: parents, appState: appState)
            guard loadRevision == treeRevision, Task.isCancelled == false else { return }

            var childrenByParentID: [String: [PageTreeNode]] = [:]
            for (parentID, outcome) in outcomes {
                switch outcome {
                case .success(let children):
                    childrenByParentID[parentID] = children
                case .failure(let error):
                    // The page keeps its cached subpages and loads them again the next time it is expanded.
                    guard error is CancellationError == false else { continue }
                    errorMessage = errorMessage ?? error.localizedDescription
                }
            }
            show(
                nodes.replacingChildren(childrenByParentID),
                applyingChangesAfter: changeRevision,
                from: appState
            )
            previousLevelIDs = Set(parents.map(\.id))
        }
    }

    static func loadChildren(
        of parents: [PageTreeNode],
        appState: AppState
    ) async -> [String: Result<[PageTreeNode], any Error>] {
        await withTaskGroup(of: (String, Result<[PageTreeNode], any Error>).self) { group in
            var remainingParents = parents[...]
            func addNextLoad() {
                guard let parent = remainingParents.popFirst() else { return }
                group.addTask {
                    (parent.id, await childrenOutcome(of: parent, appState: appState))
                }
            }

            for _ in 0..<maximumConcurrentLoads {
                addNextLoad()
            }
            var outcomes: [String: Result<[PageTreeNode], any Error>] = [:]
            for await (parentID, outcome) in group {
                outcomes[parentID] = outcome
                addNextLoad()
            }
            return outcomes
        }
    }

    static func childrenOutcome(
        of parent: PageTreeNode,
        appState: AppState
    ) async -> Result<[PageTreeNode], any Error> {
        do {
            return .success(try await children(of: parent, appState: appState))
        } catch {
            return .failure(error)
        }
    }

    static func children(of parent: PageTreeNode, appState: AppState) async throws -> [PageTreeNode] {
        try await appState.loadSidebarPages(spaceId: parent.spaceId, pageId: parent.id)
            .map(PageTreeNode.init(page:))
            .sortedByPosition()
    }

    /// Builds the tree of a whole space, which can hold thousands of cached pages.
    @concurrent
    nonisolated static func makeTree(from pages: [DocmostPage]) async -> [PageTreeNode] {
        pages
            .filter { $0.parentPageId == nil }
            .map(PageTreeNode.init(page:))
            .sortedByPosition()
            .hydratingCachedDescendants(from: pages)
    }

    func rebuildVisibleNodes() {
        visibleNodes = nodes.visibleNodes(expandedIDs: expandedIDs)
    }
}

private struct PendingMove {
    let id: Int
    let payload: PageTreeMovePayload
    var originParentID: String?
    var originPosition: String?
}

private extension String {
    var nilIfEmpty: String? {
        isEmpty ? nil : self
    }
}
