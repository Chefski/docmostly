import Foundation

nonisolated extension NativeEditorDocument {
    static func blockquoteNode(from block: NativeEditorBlock) -> ProseMirrorNode {
        let textNode = blockquoteTextContainerNode(from: block)
        guard let rawNode = block.rawNode, rawNode.type == "blockquote" else {
            return ProseMirrorNode(type: "blockquote", content: [textNode])
        }

        var content = rawNode.content ?? []
        if let textIndex = content.firstIndex(where: isBlockquoteTextContainer) {
            content[textIndex] = textNode
        } else if block.text.characters.elementsEqual(textInside(rawNode).characters) {
            return rawNode
        } else {
            content = [textNode] + contentBesidesText(of: rawNode)
        }

        let attrs = rawNode.attrs ?? [:]
        return ProseMirrorNode(
            type: "blockquote",
            attrs: attrs.isEmpty ? nil : attrs,
            content: content
        )
    }

    /// The children of a quote or list item that the block's text does not show.
    ///
    /// The block shows the first paragraph, heading, or code. A quote may have none, for example when it holds only a
    /// list, and then the block shows the text of everything inside.
    static func contentBesidesText(of node: ProseMirrorNode) -> [ProseMirrorNode] {
        var children = node.content ?? []
        guard let textIndex = children.firstIndex(where: isBlockquoteTextContainer) else {
            return children.filter { plainText(in: [$0]).isEmpty }
        }
        children.remove(at: textIndex)
        return children
    }

    /// The text of every paragraph, heading, and code block in a node, one per line.
    static func textInside(_ node: ProseMirrorNode) -> AttributedString {
        if isBlockquoteTextContainer(node) {
            return attributedText(from: inlineContent(from: node.content ?? []))
        }
        return (node.content ?? []).reduce(into: AttributedString()) { result, child in
            let text = textInside(child)
            guard text.characters.isEmpty == false else { return }
            if result.characters.isEmpty == false {
                result += AttributedString("\n")
            }
            result += text
        }
    }

    private static func blockquoteTextContainerNode(from block: NativeEditorBlock) -> ProseMirrorNode {
        guard block.rawNode?.type == "blockquote" else {
            return textContainerNode(type: "paragraph", block: block)
        }

        let originalNode = block.rawNode?.content?.first(where: isBlockquoteTextContainer)
        let nodeType = originalNode?.type ?? "paragraph"
        var attrs = originalNode?.attrs ?? [:]

        if let alignment = block.alignment.proseMirrorValue {
            attrs["textAlign"] = alignment
        } else {
            attrs.removeValue(forKey: "textAlign")
        }

        return ProseMirrorNode(
            type: nodeType,
            attrs: attrs.isEmpty ? nil : attrs,
            content: blockquoteTextContainerContent(type: nodeType, block: block)
        )
    }

    private static func blockquoteTextContainerContent(
        type: String,
        block: NativeEditorBlock
    ) -> [ProseMirrorNode] {
        if type == "codeBlock" {
            let text = String(block.text.characters)
            return text.isEmpty ? [] : [ProseMirrorNode(type: "text", text: text)]
        }

        return block.inlineContent.map(inlineNodes(from:)) ?? inlineNodes(from: block.text)
    }

    private static func isBlockquoteTextContainer(_ node: ProseMirrorNode) -> Bool {
        node.type == "paragraph" || node.type == "heading" || node.type == "codeBlock"
    }
}
