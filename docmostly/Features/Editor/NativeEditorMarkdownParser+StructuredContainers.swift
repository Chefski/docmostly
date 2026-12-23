import Foundation

extension NativeEditorMarkdownParser {
    /// The full content of a callout, details block or quote, when the short form would lose some of it.
    static func structuredContainerMarkdown(from block: NativeEditorBlock) -> String? {
        switch block.kind {
        case .callout(let callout):
            let node = block.rawNode.flatMap { $0.type == "callout" ? $0 : nil } ??
                NativeEditorRichBlockNodeFactory.calloutNode(from: callout)
            return needsStructuredMarkdown(node.content) ? htmlTableCellContentMarkdown(from: node) : nil
        case .details(let details):
            let node = block.rawNode.flatMap { $0.type == "details" ? $0 : nil } ??
                NativeEditorRichBlockNodeFactory.detailsNode(from: details)
            let summary = node.content?.first { $0.type == "detailsSummary" }?.content ?? []
            let content = node.content?.first { $0.type == "detailsContent" }?.content
            let hasPlainSummary = NativeEditorSimpleContentSafety.plainInlineText(in: summary)?.contains("\n") == false
            return hasPlainSummary == false || needsStructuredMarkdown(content)
                ? htmlTableCellContentMarkdown(from: node)
                : nil
        default:
            return nil
        }
    }

    /// Whether the content is more than one plain paragraph, or its text would not import as the same plain text.
    static func needsStructuredMarkdown(_ content: [ProseMirrorNode]?) -> Bool {
        guard let content, content.isEmpty == false else { return false }
        guard let text = NativeEditorSimpleContentSafety.plainBlockText(in: content),
              content.first?.attrs?.keys.allSatisfy({ $0 == "id" }) != false else {
            return true
        }

        let trimmedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedText.isEmpty == false else { return false }
        // `:::` would end the callout early.
        guard trimmedText.contains(":::") == false else { return true }
        let importedBlocks = blocks(from: trimmedText)
        return importedBlocks.count != 1 || importedBlocks.first?.kind != .paragraph ||
            NativeEditorSimpleContentSafety.plainBlockText(
                in: NativeEditorDocument.nodes(from: importedBlocks)
            ) != trimmedText
    }

    // MARK: - Quotes

    static func blockquoteMarkdown(from block: NativeEditorBlock, text: String) -> String {
        guard let quote = block.rawNode, quote.type == "blockquote" else { return blockquoteMarkdown(from: text) }

        // The block keeps the text that is edited, and its node everything else in the quote. Without a node for the
        // text, the block only shows what the other nodes hold.
        let hasEditableText = quote.content?.contains(where: isTextContainer) == true
        let node = hasEditableText ? NativeEditorDocument.blockquoteNode(from: block) : quote
        guard let content = node.content, content.isEmpty == false else { return blockquoteMarkdown(from: text) }
        guard content.allSatisfy({ $0.type == "paragraph" }) else { return htmlTableCellContentMarkdown(from: node) }

        return blockquoteMarkdown(from: content.map(paragraphMarkdown(from:)).joined(separator: "\n\n"))
    }

    /// The text of a paragraph inside a quote or list item, where the HTML for alignment would not import.
    private static func paragraphMarkdown(from node: ProseMirrorNode) -> String {
        inlineMarkdown(from: NativeEditorDocument.attributedText(
            from: NativeEditorDocument.inlineContent(from: node.content ?? [])
        ))
    }

    static func blockquoteHTMLBlock(
        in lines: [String],
        startingAt index: Array<String>.Index
    ) -> (block: NativeEditorBlock, endIndex: Array<String>.Index)? {
        guard let attributes = htmlTagAttributes(from: lines[index], tagName: "blockquote"),
              let body = htmlContainerBody(in: lines, startingAt: index, tagName: "blockquote") else {
            return nil
        }

        let node = htmlTableBlockquoteNode(attrs: attributes, body: body.lines.joined(separator: "\n"))
        return NativeEditorDocument.blocks(from: node).first.map { ($0, body.endIndex) }
    }

    private static func isTextContainer(_ node: ProseMirrorNode) -> Bool {
        node.type == "paragraph" || node.type == "heading" || node.type == "codeBlock"
    }

    // MARK: - List items

    /// What a list item holds besides its text and nested lists. Nested lists are blocks of their own.
    static func additionalListItemMarkdown(from block: NativeEditorBlock) -> [String] {
        guard let item = block.rawNode, item.type == "listItem" || item.type == "taskItem" else { return [] }

        var content = (item.content ?? []).filter { $0.isListContainer == false }
        if let textIndex = content.firstIndex(where: isTextContainer) {
            content.remove(at: textIndex)
        }
        return content.map { child in
            child.type == "paragraph"
                ? escapedBlockLeadingMarkdown(in: paragraphMarkdown(from: child))
                : markdown(from: NativeEditorDocument.blocks(from: child))
        }
    }
}
