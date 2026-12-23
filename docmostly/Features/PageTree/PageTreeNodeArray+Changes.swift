import Foundation

nonisolated extension Array where Element == PageTreeNode {
    /// Applies a page change to a tree that shows `spaceID`. Applying it twice has the same result as once.
    mutating func apply(_ change: PageChange, spaceID: String) {
        switch change {
        case .inserted(let page):
            guard page.spaceId == spaceID, node(id: page.id) == nil else { return }
            insertByPosition(PageTreeNode(page: page))
        case .removed(let pageID):
            self = removing(id: pageID)
        case .saved(let pageID, let title):
            let shownTitle = PageTreeNode.shownTitle(for: title)
            guard let node = node(id: pageID), node.title != shownTitle else { return }
            updateNode(id: pageID) { $0.title = shownTitle }
        case .iconChanged(let pageID, let icon):
            guard let node = node(id: pageID), node.icon != icon else { return }
            updateNode(id: pageID) { $0.icon = icon }
        case .moved(let payload):
            move(pageID: payload.pageId, toParent: payload.parentPageId, position: payload.position)
        case .movedToSpace(let pageID, let targetSpaceID):
            guard targetSpaceID != spaceID else { return }
            self = removing(id: pageID)
        }
    }

    /// Moves a page and its subpages.
    mutating func move(pageID: String, toParent parentID: String?, position: String?) {
        guard var movedNode = node(id: pageID) else {
            // The page is not loaded, so its new parent has to be asked for its children again.
            if let parentID {
                updateNode(id: parentID) { parent in
                    parent.hasChildren = true
                    parent.isChildrenLoaded = false
                }
            }
            return
        }
        guard movedNode.parentPageId != parentID || movedNode.position != position else { return }
        if let parentID, parentID == pageID || containsDescendant(ancestorID: pageID, descendantID: parentID) {
            return
        }

        movedNode.parentPageId = parentID
        movedNode.position = position
        self = removing(id: pageID)
        insertByPosition(movedNode)
    }

    /// Replaces the children of the given parents with what the server just returned.
    ///
    /// The server's answer wins over older parts of the tree, so a page that moved in the meantime is only shown at
    /// its new place. Subpages that are already known stay visible until they are loaded again.
    /// - Parameter isRootFresh: Whether the top level of this tree was also just loaded.
    func replacingChildren(
        _ childrenByParentID: [String: [PageTreeNode]],
        isRootFresh: Bool = false
    ) -> [PageTreeNode] {
        var freshParentIDs: [String: String?] = [:]
        for (parentID, children) in childrenByParentID {
            for child in children {
                freshParentIDs[child.id] = .some(parentID)
            }
        }
        if isRootFresh {
            for node in self {
                freshParentIDs[node.id] = .some(nil)
            }
        }

        /// An answer that puts a page below its own subpage came between two moves. Dropping the page would hide both.
        func isOutdated(_ node: PageTreeNode) -> Bool {
            guard let freshParentID = freshParentIDs[node.id] else { return false }
            return freshParentID.map { node.children.node(id: $0) == nil } ?? true
        }

        var placedFreshIDs: Set<String> = []

        func walk(
            _ nodes: [PageTreeNode],
            isFresh: Bool,
            parentID: String?,
            ancestorIDs: Set<String>
        ) -> [PageTreeNode] {
            nodes.compactMap { node in
                guard ancestorIDs.contains(node.id) == false else { return nil }
                if isFresh {
                    guard placedFreshIDs.insert(node.id).inserted else { return nil }
                } else if isOutdated(node) {
                    return nil
                }

                var nextNode = node
                if let parentID {
                    nextNode.parentPageId = parentID
                }
                let freshChildren = childrenByParentID[node.id]
                let children = freshChildren?.preservingDescendants(from: node.children) ?? node.children
                nextNode.children = children.isEmpty ? [] : walk(
                    children,
                    isFresh: freshChildren != nil,
                    parentID: node.id,
                    ancestorIDs: ancestorIDs.union([node.id])
                )
                if freshChildren != nil {
                    nextNode.hasChildren = nextNode.children.isEmpty == false
                    nextNode.isChildrenLoaded = true
                }
                return nextNode
            }
        }

        return walk(self, isFresh: isRootFresh, parentID: nil, ancestorIDs: [])
    }

    /// The expanded pages whose children are shown and have to come from the server, starting below `parentIDs`,
    /// or at the top level when that is nil.
    func expandedNodes(below parentIDs: Set<String>?, expandedIDs: Set<String>) -> [PageTreeNode] {
        guard let parentIDs else {
            return filter { expandedIDs.contains($0.id) && $0.hasChildren }
        }
        return parentIDs
            .compactMap { node(id: $0) }
            .flatMap(\.children)
            .filter { expandedIDs.contains($0.id) && $0.hasChildren }
    }

    /// Adds a page among its siblings. A parent whose children are unknown only learns that it has some, because
    /// showing just this one would hide the others.
    private mutating func insertByPosition(_ node: PageTreeNode) {
        guard let parentID = node.parentPageId else {
            self = (self + [node]).sortedByPosition()
            return
        }

        updateNode(id: parentID) { parent in
            let isEveryChildKnown = parent.isChildrenLoaded || parent.hasChildren == false
            parent.hasChildren = true
            guard isEveryChildKnown || parent.children.isEmpty == false else { return }
            parent.children = (parent.children + [node]).sortedByPosition()
            parent.isChildrenLoaded = isEveryChildKnown
        }
    }
}
