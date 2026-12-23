import Foundation
import SwiftUI

extension NativeEditorMarkdownParser {
    /// Rows past the limit of one table continue in further tables, so a long table keeps all its rows.
    static func tableBlocks(
        in lines: [String],
        startingAt index: Array<String>.Index
    ) -> (blocks: [NativeEditorBlock], endIndex: Array<String>.Index)? {
        if let htmlTable = htmlTableBlock(in: lines, startingAt: index) {
            return ([htmlTable.block], htmlTable.endIndex)
        }

        let separatorIndex = lines.index(after: index)
        guard
            separatorIndex < lines.endIndex,
            let headerCells = markdownTableCells(from: lines[index]),
            let separatorAlignments = markdownTableSeparatorColumnAlignments(
                from: lines[separatorIndex],
                columnCount: headerCells.count
            )
        else {
            return nil
        }

        let columnCount = min(headerCells.count, NativeEditorTable.maximumColumnCount)
        let columnAlignments = normalizedTableColumnAlignments(separatorAlignments, columnCount: columnCount)
        var rows = [
            tableRow(
                from: headerCells,
                isHeader: true,
                columnCount: columnCount,
                columnAlignments: columnAlignments
            )
        ]
        var currentIndex = lines.index(after: separatorIndex)

        while currentIndex < lines.endIndex, let cells = markdownTableCells(from: lines[currentIndex]) {
            rows.append(
                tableRow(
                    from: cells,
                    isHeader: false,
                    columnCount: columnCount,
                    columnAlignments: columnAlignments
                )
            )
            currentIndex = lines.index(after: currentIndex)
        }

        let blocks = stride(from: 0, to: rows.count, by: NativeEditorTable.maximumRowCount).map { start in
            tableBlock(from: Array(rows[start...].prefix(NativeEditorTable.maximumRowCount)))
        }
        return (blocks, currentIndex)
    }

    private static func tableBlock(from rows: [NativeEditorTableRow]) -> NativeEditorBlock {
        let table = NativeEditorTable(rows: rows)
        return NativeEditorBlock(
            kind: .table(table),
            text: AttributedString(NativeEditorDocument.previewText(for: .table(table))),
            alignment: .left,
            rawNode: NativeEditorTableNodeFactory.node(from: table)
        )
    }

    static func tableMarkdown(from table: NativeEditorTable) -> String {
        if let htmlTableMarkdown = htmlTableMarkdown(from: table) {
            return htmlTableMarkdown
        }

        guard let headerRow = table.rows.first else { return "" }

        let columnCount = max(table.columnCount, 1)
        let rows = [
            markdownTableRow(from: headerRow, columnCount: columnCount),
            markdownTableSeparatorRow(columnAlignments: tableColumnAlignments(from: table, columnCount: columnCount))
        ] + table.rows.dropFirst().map {
            markdownTableRow(from: $0, columnCount: columnCount)
        }

        return rows.joined(separator: "\n")
    }

    private static func tableRow(
        from cells: [String],
        isHeader: Bool,
        columnCount: Int,
        columnAlignments: [NativeEditorTextAlignment?] = []
    ) -> NativeEditorTableRow {
        let normalizedCells = normalizedTableCells(cells, columnCount: columnCount)
        return NativeEditorTableRow(
            cells: normalizedCells.enumerated().map { offset, cell in
                let textAlignment = columnAlignments.indices.contains(offset) ? columnAlignments[offset] : nil
                return tableCell(from: cell, isHeader: isHeader, textAlignment: textAlignment)
            }
        )
    }

    private static func tableCell(
        from markdown: String,
        isHeader: Bool,
        textAlignment: NativeEditorTextAlignment?
    ) -> NativeEditorTableCell {
        let attributedText = inlineText(from: markdown)
        let inlineContent = NativeEditorDocument
            .inlineContent(from: NativeEditorDocument.inlineNodes(from: attributedText))
            .preservedForTableCell

        return NativeEditorTableCell(
            plainText: String(attributedText.characters),
            inlineContent: inlineContent,
            isHeader: isHeader,
            textAlignment: textAlignment,
            backgroundColorName: nil
        )
    }

    private static func normalizedTableCells(_ cells: [String], columnCount: Int) -> [String] {
        var result = Array(cells.prefix(columnCount))

        if result.count < columnCount {
            result.append(contentsOf: Array(repeating: "", count: columnCount - result.count))
        }

        return result
    }

    private static func markdownTableCells(from line: String) -> [String]? {
        let trimmedLine = line.trimmingCharacters(in: .whitespaces)
        guard trimmedLine.contains("|") else { return nil }

        var cells = splitMarkdownTableCells(from: trimmedLine)

        if trimmedLine.first == "|", cells.first?.isEmpty == true {
            cells.removeFirst()
        }

        if trimmedLine.last == "|", cells.last?.isEmpty == true {
            cells.removeLast()
        }

        return cells.isEmpty ? nil : cells.map { $0.trimmingCharacters(in: .whitespaces) }
    }

    /// Splits at pipes, except escaped ones and those inside code spans. `\|` stands for a pipe everywhere, while other
    /// backslashes belong to the text of the cell.
    private static func splitMarkdownTableCells(from line: String) -> [String] {
        var cells = [""]
        var codeSpans = MarkdownCodeSpans(in: line[...], startingAt: line.startIndex)
        var index = line.startIndex

        while index < line.endIndex {
            let character = line[index]
            let nextIndex = line.index(after: index)
            let isInsideCode = codeSpans.contains(index)

            if character == "\\", nextIndex < line.endIndex, isInsideCode == false || line[nextIndex] == "|" {
                let nextCharacter = line[nextIndex]
                cells[cells.count - 1] += nextCharacter == "|" ? "|" : "\\\(nextCharacter)"
                index = line.index(after: nextIndex)
                continue
            }

            if character == "|", isInsideCode == false {
                cells.append("")
            } else {
                cells[cells.count - 1].append(character)
            }
            index = nextIndex
        }

        return cells
    }

    private static func markdownTableSeparatorColumnAlignments(
        from line: String,
        columnCount: Int
    ) -> [NativeEditorTextAlignment?]? {
        guard
            columnCount > 0,
            let cells = markdownTableCells(from: line),
            cells.count == columnCount
        else {
            return nil
        }

        guard cells.allSatisfy(isMarkdownTableSeparatorCell) else { return nil }
        return cells.map(markdownTableSeparatorAlignment)
    }

    private static func isMarkdownTableSeparatorCell(_ text: String) -> Bool {
        let trimmedText = text.trimmingCharacters(in: .whitespaces)
        let separator = trimmedText.trimmingCharacters(in: CharacterSet(charactersIn: ":"))
        return separator.isEmpty == false && separator.allSatisfy { $0 == "-" }
    }

    private static func markdownTableSeparatorAlignment(from text: String) -> NativeEditorTextAlignment? {
        let trimmedText = text.trimmingCharacters(in: .whitespaces)

        switch (trimmedText.first == ":", trimmedText.last == ":") {
        case (true, true):
            return .center
        case (false, true):
            return .right
        case (true, false):
            return .left
        case (false, false):
            return nil
        }
    }

    private static func markdownTableRow(from row: NativeEditorTableRow, columnCount: Int) -> String {
        let cells = normalizedTableCells(row.cells.map(markdownTableCellContent), columnCount: columnCount)
        return "| \(cells.map(escapedMarkdownTableCell).joined(separator: " | ")) |"
    }

    private static func markdownTableCellContent(from cell: NativeEditorTableCell) -> String {
        guard
            let inlineContent = cell.inlineContent,
            tableCellCanExportInlineMarkdown(cell)
        else {
            return inlineMarkdown(from: AttributedString(cell.plainText))
        }

        if tableCellInlineContentContainsUnsafeLink(inlineContent) {
            return markdownTableInlineContent(from: inlineContent)
        }

        return inlineMarkdown(from: NativeEditorDocument.attributedText(from: inlineContent))
    }

    private static func tableCellCanExportInlineMarkdown(_ cell: NativeEditorTableCell) -> Bool {
        guard let preservedContent = cell.preservedContent else { return true }
        let hasUnsupportedInlineContent = cell.inlineContent?.contains(where: isUnsupportedInlineContent) ?? false
        guard preservedContent.count == 1,
              let paragraph = preservedContent.first,
              paragraph.type == "paragraph",
              hasUnsupportedInlineContent == false else {
            return false
        }

        let attrs = paragraph.attrs ?? [:]
        return attrs.keys.allSatisfy { $0 == "textAlign" }
    }

    private static func isUnsupportedInlineContent(_ item: NativeEditorInlineContent) -> Bool {
        if case .unsupported = item {
            return true
        }

        return false
    }

    private static func tableCellInlineContentContainsUnsafeLink(
        _ inlineContent: [NativeEditorInlineContent]
    ) -> Bool {
        inlineContent.contains { item in
            guard case .text(_, let marks) = item else { return false }
            return marks.contains { mark in
                guard case .link(let href, _) = mark else { return false }
                return href.isEmpty == false && NativeEditorDocument.preservedLink(href: href) == nil
            }
        }
    }

    private static func markdownTableInlineContent(from inlineContent: [NativeEditorInlineContent]) -> String {
        inlineContent.map(markdownTableInlineContent).joined()
    }

    private static func markdownTableInlineContent(from item: NativeEditorInlineContent) -> String {
        guard case .text(let text, let marks) = item,
              let href = unsafeTableCellLinkHref(from: marks) else {
            return inlineMarkdown(from: NativeEditorDocument.attributedText(from: item))
        }

        let nonLinkMarks = marks.filter { mark in
            guard case .link = mark else { return true }
            return false
        }
        var segment = AttributedString(text)
        NativeEditorDocument.apply(nonLinkMarks, to: &segment)
        return "[\(inlineMarkdown(from: segment))](\(markdownTableLinkDestination(from: href)))"
    }

    private static func unsafeTableCellLinkHref(from marks: [NativeEditorTextMark]) -> String? {
        marks.compactMap { mark -> String? in
            guard case .link(let href, _) = mark,
                  href.isEmpty == false,
                  NativeEditorDocument.preservedLink(href: href) == nil else {
                return nil
            }

            return href
        }
        .first
    }

    private static func tableColumnAlignments(
        from table: NativeEditorTable,
        columnCount: Int
    ) -> [NativeEditorTextAlignment?] {
        (0..<columnCount).map { columnIndex in
            table.rows.lazy.compactMap { row -> NativeEditorTextAlignment? in
                guard row.cells.indices.contains(columnIndex) else { return nil }
                return row.cells[columnIndex].textAlignment
            }
            .first
        }
    }

    private static func normalizedTableColumnAlignments(
        _ alignments: [NativeEditorTextAlignment?],
        columnCount: Int
    ) -> [NativeEditorTextAlignment?] {
        var result = Array(alignments.prefix(columnCount))

        if result.count < columnCount {
            result.append(contentsOf: Array(repeating: nil, count: columnCount - result.count))
        }

        return result
    }

    private static func markdownTableSeparatorRow(columnAlignments: [NativeEditorTextAlignment?]) -> String {
        let cells = columnAlignments.map(markdownTableSeparatorCell)
        return "| \(cells.joined(separator: " | ")) |"
    }

    private static func markdownTableSeparatorCell(for alignment: NativeEditorTextAlignment?) -> String {
        switch alignment {
        case .left:
            ":---"
        case .center:
            ":---:"
        case .right:
            "---:"
        case .justify, nil:
            "---"
        }
    }

    /// The cell is Markdown already, so only what would end the cell or the row needs care.
    private static func escapedMarkdownTableCell(_ markdown: String) -> String {
        markdown
            .replacing("|", with: "\\|")
            .replacing("\n", with: " ")
            .replacing("\r", with: " ")
    }

    private static func markdownTableLinkDestination(from href: String) -> String {
        guard href.contains(where: requiresAngleWrappedMarkdownLinkDestination) else {
            return href
        }

        return "<\(escapedAngleWrappedMarkdownLinkDestination(href))>"
    }

    private static func requiresAngleWrappedMarkdownLinkDestination(_ character: Character) -> Bool {
        character.isWhitespace || character == "(" || character == ")" || character == "<" || character == ">"
    }

    private static func escapedAngleWrappedMarkdownLinkDestination(_ href: String) -> String {
        href
            .replacing("\n", with: " ")
            .replacing("\r", with: " ")
    }
}
