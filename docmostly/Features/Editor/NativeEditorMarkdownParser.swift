import Foundation

struct NativeEditorMarkdownInputRule: Equatable {
    var kind: NativeEditorBlockKind
    var text: String
}

enum NativeEditorMarkdownParser {
    private struct CodeFence {
        var marker: Character
        var length: Int
        var language: String
    }

    static func blocks(from markdown: String) -> [NativeEditorBlock] {
        let markdown = resolvingReferenceStyleLinks(
            in: removingLeadingYAMLFrontMatter(from: normalizingLineEndings(in: markdown))
        )
        let lines = markdown.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        let blocks = blocks(fromLines: lines)
        return blocks.isEmpty ? [NativeEditorDocument.emptyBlock()] : blocks
    }

    static func blocks(fromLines lines: [String]) -> [NativeEditorBlock] {
        var blocks: [NativeEditorBlock] = []
        var index = lines.startIndex

        while index < lines.endIndex {
            if let fencedCode = fencedCodeBlock(in: lines, startingAt: index) {
                blocks.append(fencedCode.block)
                index = fencedCode.endIndex
                continue
            }

            if let commonMarkBlock = commonMarkBlock(in: lines, startingAt: index) {
                blocks.append(commonMarkBlock.block)
                index = commonMarkBlock.endIndex
                continue
            }

            if appendImageMarkdownBlocksWithTrailingText(in: lines, startingAt: &index, to: &blocks) { continue }

            if let richBlock = richBlock(in: lines, startingAt: index) {
                blocks.append(richBlock.block)
                index = richBlock.endIndex
                continue
            }

            if let tables = tableBlocks(in: lines, startingAt: index) {
                blocks.append(contentsOf: tables.blocks)
                index = tables.endIndex
                continue
            }

            if let blockquote = blockquoteBlock(in: lines, startingAt: index) {
                blocks.append(blockquote.block)
                index = blockquote.endIndex
                continue
            }

            if let listItem = listItemBlocks(in: lines, startingAt: index) {
                blocks.append(contentsOf: listItem.blocks)
                index = listItem.endIndex
                continue
            }

            if let paragraph = paragraphBlock(in: lines, startingAt: index) {
                blocks.append(paragraph.block)
                index = paragraph.endIndex
                continue
            }

            if let block = block(from: lines[index]) {
                blocks.append(block)
            }
            index = lines.index(after: index)
        }

        return blocks
    }

    private static func paragraphBlock(
        in lines: [String],
        startingAt index: Array<String>.Index
    ) -> (block: NativeEditorBlock, endIndex: Array<String>.Index)? {
        var paragraphLines: [String] = []
        var currentIndex = index

        while currentIndex < lines.endIndex,
              let text = paragraphLineText(in: lines, startingAt: currentIndex) {
            paragraphLines.append(text)
            currentIndex = lines.index(after: currentIndex)
        }

        guard paragraphLines.count > 1 else { return nil }

        return (
            NativeEditorBlock(
                kind: .paragraph,
                text: multilineParagraphText(from: paragraphLines),
                alignment: .left
            ),
            currentIndex
        )
    }

    static func multilineParagraphText(from lines: [String]) -> AttributedString {
        lines.enumerated().reduce(into: AttributedString("")) { result, item in
            if item.offset > 0 {
                result += AttributedString("\n")
            }

            result += inlineText(from: item.element)
        }
    }

    private static func paragraphLineText(
        in lines: [String],
        startingAt index: Array<String>.Index
    ) -> String? {
        guard
            fencedCodeBlock(in: lines, startingAt: index) == nil,
            richBlock(in: lines, startingAt: index) == nil,
            tableBlocks(in: lines, startingAt: index) == nil,
            editableHTMLBlock(from: lines[index]) == nil,
            let block = block(from: lines[index]),
            block.kind == .paragraph
        else {
            return nil
        }

        return lines[index].trimmingCharacters(in: .whitespaces)
    }

    static func inputRule(from text: String) -> NativeEditorMarkdownInputRule? {
        if isDivider(text.trimmingCharacters(in: .whitespaces)) {
            return NativeEditorMarkdownInputRule(kind: .divider, text: "Divider")
        }

        if let codeRule = codeInputRule(from: text) {
            return codeRule
        }

        if let mathBlockRule = mathBlockInputRule(from: text) {
            return mathBlockRule
        }

        if let detailsRule = detailsInputRule(from: text) {
            return detailsRule
        }

        if let calloutRule = calloutInputRule(from: text) {
            return calloutRule
        }

        return lineInputRule(from: text)
    }

    private static func block(from line: String) -> NativeEditorBlock? {
        let indentLevel = listIndentLevel(from: line)
        let trimmedLine = line.trimmingCharacters(in: .whitespaces)
        guard trimmedLine.isEmpty == false else { return nil }

        if let richBlock = singleLineRichBlock(from: trimmedLine) {
            return richBlock
        }

        if isDivider(trimmedLine) {
            return NativeEditorBlock(kind: .divider, text: AttributedString("Divider"), alignment: .left)
        }

        if let rule = inputRule(from: blockLineKeepingBareMarker(trimmedLine)) {
            return NativeEditorBlock(
                kind: rule.kind,
                text: inlineText(from: rule.text),
                alignment: .left,
                indentLevel: rule.kind.isListItem ? indentLevel : 0
            )
        }

        return NativeEditorBlock(kind: .paragraph, text: inlineText(from: trimmedLine), alignment: .left)
    }

    /// An empty heading or quote is only its marker. Trimming takes the space that makes it one, so put it back.
    private static func blockLineKeepingBareMarker(_ trimmedLine: String) -> String {
        let isHeadingMarker = trimmedLine.count <= 6 && trimmedLine.allSatisfy { $0 == "#" }
        return isHeadingMarker || trimmedLine == ">" ? trimmedLine + " " : trimmedLine
    }

    private static func fencedCodeBlock(
        in lines: [String],
        startingAt index: Array<String>.Index
    ) -> (block: NativeEditorBlock, endIndex: Array<String>.Index)? {
        let line = lines[index].trimmingCharacters(in: .whitespaces)
        guard let openingFence = codeFenceOpening(from: line) else { return nil }

        // A fence that is indented, for example under a list item, has its code indented by the same amount.
        let indentation = lines[index].prefix { $0 == " " }.count
        var content: [String] = []
        var currentIndex = lines.index(after: index)

        while currentIndex < lines.endIndex {
            let currentLine = lines[currentIndex]
            if isCodeFenceClosingLine(currentLine, matching: openingFence) {
                return (
                    codeBlock(language: openingFence.language, text: content.joined(separator: "\n")),
                    lines.index(after: currentIndex)
                )
            }

            let codeIndentation = min(indentation, currentLine.prefix { $0 == " " }.count)
            content.append(String(currentLine.dropFirst(codeIndentation)))
            currentIndex = lines.index(after: currentIndex)
        }

        return (codeBlock(language: openingFence.language, text: content.joined(separator: "\n")), currentIndex)
    }

    private static func codeFenceOpening(from line: String) -> CodeFence? {
        guard let marker = line.first, marker == "`" || marker == "~" else { return nil }

        let length = leadingRunLength(of: marker, in: line)
        guard length >= 3 else { return nil }

        let languageStartIndex = line.index(line.startIndex, offsetBy: length)
        let language = String(line[languageStartIndex...]).trimmingCharacters(in: .whitespacesAndNewlines)
        return CodeFence(marker: marker, length: length, language: language)
    }

    private static func isCodeFenceClosingLine(_ line: String, matching openingFence: CodeFence) -> Bool {
        let line = line.trimmingCharacters(in: .whitespaces)
        guard line.first == openingFence.marker else { return false }

        let closingLength = leadingRunLength(of: openingFence.marker, in: line)
        guard closingLength >= openingFence.length else { return false }

        let remainingStartIndex = line.index(line.startIndex, offsetBy: closingLength)
        return line[remainingStartIndex...].allSatisfy(\.isWhitespace)
    }

    private static func leadingRunLength(of marker: Character, in text: String) -> Int {
        var length = 0
        for character in text {
            guard character == marker else { break }
            length += 1
        }
        return length
    }

    private static func codeBlock(language: String, text: String) -> NativeEditorBlock {
        NativeEditorBlock(
            kind: .codeBlock(language: language.isEmpty ? nil : language),
            text: AttributedString(text),
            alignment: .left
        )
    }

    private static func codeInputRule(from text: String) -> NativeEditorMarkdownInputRule? {
        guard let openingFence = codeFenceOpening(from: text) else { return nil }

        return NativeEditorMarkdownInputRule(
            kind: .codeBlock(language: openingFence.language.isEmpty ? nil : openingFence.language),
            text: ""
        )
    }

    private static func mathBlockInputRule(from text: String) -> NativeEditorMarkdownInputRule? {
        guard text.hasPrefix("$$$"), text.hasSuffix("$$$") else { return nil }

        let mathText = text
            .dropFirst(3)
            .dropLast(3)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard mathText.isEmpty == false else { return nil }

        let math = NativeEditorMathBlock(text: mathText)
        return NativeEditorMarkdownInputRule(kind: .mathBlock(math), text: math.text)
    }

    private static func detailsInputRule(from text: String) -> NativeEditorMarkdownInputRule? {
        let trimmedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedText == ":::details" else { return nil }

        let details = NativeEditorDetailsBlock(summary: "Details", previewText: "Details", isOpen: true)
        return NativeEditorMarkdownInputRule(kind: .details(details), text: details.summary)
    }

    private static func calloutInputRule(from text: String) -> NativeEditorMarkdownInputRule? {
        guard text.hasPrefix(":::"), text.last?.isWhitespace == true else { return nil }

        let typeText = text
            .dropFirst(3)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard typeText.allSatisfy(\.isLetter) else { return nil }

        let style = normalizedCalloutStyle(from: typeText)
        let callout = NativeEditorCalloutBlock(style: style, icon: nil, previewText: "Callout")
        return NativeEditorMarkdownInputRule(kind: .callout(callout), text: callout.previewText)
    }

    private static func normalizedCalloutStyle(from typeText: String) -> String {
        let validStyles: Set<String> = ["default", "info", "note", "success", "warning", "danger"]
        guard typeText.isEmpty == false else { return "info" }
        let lowercasedType = typeText.lowercased()
        return validStyles.contains(lowercasedType) ? lowercasedType : "info"
    }

    private static func lineInputRule(from text: String) -> NativeEditorMarkdownInputRule? {
        if let taskRule = taskInputRule(from: text) {
            return taskRule
        }

        if let orderedRule = orderedInputRule(from: text) {
            return orderedRule
        }

        return simpleInputRule(from: text)
    }

    private static func simpleInputRule(from text: String) -> NativeEditorMarkdownInputRule? {
        let rules: [(String, NativeEditorBlockKind)] = [
            ("###### ", .heading(level: 6)),
            ("##### ", .heading(level: 5)),
            ("#### ", .heading(level: 4)),
            ("### ", .heading(level: 3)),
            ("## ", .heading(level: 2)),
            ("# ", .heading(level: 1)),
            ("- ", .bulletListItem),
            ("* ", .bulletListItem),
            ("+ ", .bulletListItem),
            ("> ", .blockquote)
        ]

        guard let rule = rules.first(where: { text.hasPrefix($0.0) }) else { return nil }
        return NativeEditorMarkdownInputRule(kind: rule.1, text: String(text.dropFirst(rule.0.count)))
    }

    private static func taskInputRule(from text: String) -> NativeEditorMarkdownInputRule? {
        let uncheckedPrefixes = ["- [ ] ", "* [ ] ", "+ [ ] ", "[] ", "[ ] "]
        let checkedPrefixes = ["- [x] ", "- [X] ", "* [x] ", "* [X] ", "+ [x] ", "+ [X] ", "[x] ", "[X] "]

        if let prefix = uncheckedPrefixes.first(where: { text.hasPrefix($0) }) {
            return NativeEditorMarkdownInputRule(
                kind: .taskListItem(isChecked: false),
                text: String(text.dropFirst(prefix.count))
            )
        }

        guard let prefix = checkedPrefixes.first(where: { text.hasPrefix($0) }) else { return nil }
        return NativeEditorMarkdownInputRule(
            kind: .taskListItem(isChecked: true),
            text: String(text.dropFirst(prefix.count))
        )
    }

    private static func orderedInputRule(from text: String) -> NativeEditorMarkdownInputRule? {
        guard
            let dotIndex = text.firstIndex(of: "."),
            text.distance(from: text.startIndex, to: dotIndex) <= 4
        else {
            return nil
        }

        let numberText = String(text[..<dotIndex])
        let bodyStart = text.index(after: dotIndex)
        guard
            let ordinal = Int(numberText),
            bodyStart < text.endIndex,
            text[bodyStart] == " "
        else {
            return nil
        }

        let contentStart = text.index(after: bodyStart)
        return NativeEditorMarkdownInputRule(
            kind: .orderedListItem(ordinal: ordinal),
            text: String(text[contentStart...])
        )
    }

    static func markdownLine(from block: NativeEditorBlock) -> String {
        let indent = String(repeating: "  ", count: block.indentLevel)
        let plainText = String(block.text.characters)
        let text = inlineMarkdown(from: block.text)

        if let editableHTML = editableHTMLMarkdown(from: block) {
            return editableHTML
        }

        switch block.kind {
        case .heading(let level):
            return "\(String(repeating: "#", count: max(level, 1))) \(text)"
        case .bulletListItem:
            return listItemMarkdown(from: block, prefix: "\(indent)- ", continuationPrefix: "\(indent)  ", text: text)
        case .orderedListItem(let ordinal):
            let prefix = "\(indent)\(ordinal). "
            let continuationPrefix = indent + String(repeating: " ", count: "\(ordinal). ".count)
            return listItemMarkdown(from: block, prefix: prefix, continuationPrefix: continuationPrefix, text: text)
        case .taskListItem(let isChecked):
            let prefix = "\(indent)- [\(isChecked ? "x" : " ")] "
            let continuationPrefix = indent + String(repeating: " ", count: "- [ ] ".count)
            return listItemMarkdown(from: block, prefix: prefix, continuationPrefix: continuationPrefix, text: text)
        case .blockquote:
            return blockquoteMarkdown(from: block, text: text)
        case .codeBlock(let language):
            return codeMarkdown(language: language, text: plainText)
        case .divider:
            return "---"
        case .table(let table):
            return tableMarkdown(from: table)
        default:
            return richMarkdownLine(from: block) ?? escapedBlockLeadingMarkdown(in: text)
        }
    }

    private static func codeMarkdown(language: String?, text: String) -> String {
        let fenceLength = max(3, longestBacktickRunLength(in: text) + 1)
        let fence = String(repeating: "`", count: fenceLength)

        return """
        \(fence)\(language ?? "")
        \(text)
        \(fence)
        """
    }

    private static func longestBacktickRunLength(in text: String) -> Int {
        var longestRun = 0
        var currentRun = 0

        for character in text {
            if character == "`" {
                currentRun += 1
                longestRun = max(longestRun, currentRun)
            } else {
                currentRun = 0
            }
        }

        return longestRun
    }

    private static func isDivider(_ text: String) -> Bool {
        text == "---" || text == "***" || text == "___"
    }

    private static func listIndentLevel(from line: String) -> Int {
        var columns = 0

        for character in line {
            switch character {
            case " ":
                columns += 1
            case "\t":
                columns += 2
            default:
                return min(columns / 2, 8)
            }
        }

        return min(columns / 2, 8)
    }
}

private extension NativeEditorBlockKind {
    var isListItem: Bool {
        switch self {
        case .bulletListItem, .orderedListItem, .taskListItem:
            true
        default:
            false
        }
    }
}
