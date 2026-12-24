import Foundation

nonisolated extension NativeEditorDocument {
    /// The IDs of all blocks that hold text directly, in document order, with nil for those that have none.
    static func textBlockIDs(in nodes: [ProseMirrorNode]) -> [String?] {
        nodes.flatMap { node in
            textBlockTypes.contains(node.type)
                ? [node.attrs?["id"]?.stringValue]
                : textBlockIDs(in: node.content ?? [])
        }
    }

    /// The ID the visible text of a block is saved with, or nil if it has none or is only a preview.
    static func textBlockID(of block: NativeEditorBlock) -> String? {
        guard block.kind.isEditable else { return nil }
        return textBlockIDs(in: nodes(from: [block])).first ?? nil
    }

    /// The IDs a block's preserved content is saved with but does not have itself. They come from the position of each
    /// paragraph, so adding a table row passes them on to other paragraphs.
    static func generatedTextBlockIDs(in block: NativeEditorBlock) -> [String] {
        guard block.kind.isEditable == false, let rawNode = block.rawNode else { return [] }
        let savedIDs = textBlockIDs(in: [node(from: block)])
        return zip(textBlockIDs(in: [rawNode]), savedIDs).compactMap { storedID, savedID in
            storedID == nil ? savedID : nil
        }
    }

    private static let textBlockTypes: Set<String> = ["paragraph", "heading", "codeBlock", "detailsSummary"]
}
