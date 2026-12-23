import Foundation

nonisolated extension NativeEditorDocument {
    /// Changes the kind of a block without losing what it holds besides its visible text.
    ///
    /// List items and quotes keep their further paragraphs, code, and images in `rawNode`, which is saved only while
    /// its type matches the kind. Switching between list kinds keeps them in the item. Any other kind has no place for
    /// them, so they become blocks of their own.
    mutating func changeKind(ofBlockAt index: Int, to kind: NativeEditorBlockKind) {
        let currentType = Self.containerType(for: blocks[index].kind)
        let newType = Self.containerType(for: kind)

        if newType != currentType, blocks[index].rawNode?.type == currentType {
            if Self.isListItemType(currentType), let newType, Self.isListItemType(newType) {
                blocks[index].rawNode?.type = newType
                blocks[index].rawNode?.attrs?["checked"] = nil
            } else {
                let liftedBlocks = additionalBlocks(inBlockAt: index)
                blocks[index].rawNode = blocks[index].rawNode.flatMap(Self.firstTextContainer(in:))
                blocks.insert(contentsOf: liftedBlocks, at: blocks.index(after: index))
            }
        }

        blocks[index].kind = kind
        if kind.isEditable == false {
            // These kinds are saved from `rawNode` when they have one, which would still be the old text.
            blocks[index].rawNode = nil
            blocks[index].inlineContent = nil
        }
    }

    /// The preserved children of a list item or quote other than its visible text, as blocks. Lists inside a list item
    /// are left out because they already are blocks.
    func additionalBlocks(inBlockAt index: Int) -> [NativeEditorBlock] {
        let block = blocks[index]
        guard
            let rawNode = block.rawNode,
            let containerType = Self.containerType(for: block.kind),
            rawNode.type == containerType
        else {
            return []
        }

        var children = rawNode.content ?? []
        if let textIndex = children.firstIndex(where: { ["paragraph", "heading", "codeBlock"].contains($0.type) }) {
            children.remove(at: textIndex)
        }
        if Self.isListItemType(containerType) {
            children.removeAll(where: \.isListContainer)
        }
        return children.flatMap(Self.blocks(from:))
    }

    private static func containerType(for kind: NativeEditorBlockKind) -> String? {
        switch kind {
        case .bulletListItem, .orderedListItem:
            "listItem"
        case .taskListItem:
            "taskItem"
        case .blockquote:
            "blockquote"
        default:
            nil
        }
    }

    private static func isListItemType(_ type: String?) -> Bool {
        type == "listItem" || type == "taskItem"
    }
}
