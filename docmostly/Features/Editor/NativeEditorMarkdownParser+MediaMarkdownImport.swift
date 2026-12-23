import Foundation
import SwiftUI

extension NativeEditorMarkdownParser {
    static func imageMarkdownBlocksWithTrailingText(
        in lines: [String],
        startingAt index: Array<String>.Index
    ) -> (blocks: [NativeEditorBlock], endIndex: Array<String>.Index)? {
        let line = lines[index].trimmingCharacters(in: .whitespaces)
        return imageMarkdownBlocksWithTrailingText(from: line).map { ($0, lines.index(after: index)) }
    }

    private static func imageMarkdownBlocksWithTrailingText(from line: String) -> [NativeEditorBlock]? {
        guard
            line.hasPrefix("!["),
            let link = markdownLinkParts(in: line, labelStart: line.index(after: line.startIndex))
        else {
            return nil
        }

        let trailingStartIndex = line.index(after: link.closeIndex)
        let trailingText = String(line[trailingStartIndex...]).trimmingCharacters(in: .whitespaces)
        guard trailingText.isEmpty == false else { return nil }

        let imageMarkdown = String(line[...link.closeIndex])
        guard let imageBlock = imageMarkdownBlock(from: imageMarkdown) else { return nil }

        return [
            imageBlock,
            NativeEditorBlock(kind: .paragraph, text: inlineText(from: trailingText), alignment: .left)
        ]
    }
}
