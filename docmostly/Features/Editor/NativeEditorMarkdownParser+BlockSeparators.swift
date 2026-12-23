import Foundation

extension NativeEditorMarkdownParser {
    static func markdown(from blocks: [NativeEditorBlock]) -> String {
        var output = ""
        var previousBlock: NativeEditorBlock?

        // A leading `---` with another one further down would import as front matter.
        if blocks.first?.kind == .divider, blocks.dropFirst().contains(where: { $0.kind == .divider }) {
            output = "***"
            previousBlock = blocks.first
        }

        for block in previousBlock == nil ? blocks[...] : blocks.dropFirst() {
            if let previousBlock {
                output += needsBlankLine(between: previousBlock, and: block) ? "\n\n" : "\n"
            }
            output += markdownLine(from: block)
            previousBlock = block
        }

        return output
    }

    /// Whether the two blocks would import as one when they are on consecutive lines.
    private static func needsBlankLine(between block: NativeEditorBlock, and nextBlock: NativeEditorBlock) -> Bool {
        switch (block.kind, nextBlock.kind) {
        case (.paragraph, .paragraph), (.blockquote, .blockquote):
            // An empty paragraph already leaves a blank line.
            block.text.characters.isEmpty == false && nextBlock.text.characters.isEmpty == false
        case (.table, _):
            // A line with a pipe would become another row.
            true
        case (_, .divider):
            // `---` directly under a line of text is a heading underline.
            block.kind.isHeadingUnderlineSafe == false && block.text.characters.isEmpty == false
        case (.paragraph, .bulletListItem), (.paragraph, .orderedListItem), (.paragraph, .taskListItem):
            // An empty item cannot follow text directly.
            nextBlock.text.characters.first.map(\.isNewline) ?? true
        default:
            false
        }
    }
}

private extension NativeEditorBlockKind {
    /// Whether the block's last line cannot be read as the text of an underlined heading.
    var isHeadingUnderlineSafe: Bool {
        switch self {
        case .heading, .bulletListItem, .orderedListItem, .taskListItem, .blockquote, .codeBlock, .divider:
            true
        default:
            false
        }
    }
}
