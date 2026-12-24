import Foundation
import SwiftUI

extension NativeEditorMarkdownParser {
    static func htmlTableBlock(
        in lines: [String],
        startingAt index: Array<String>.Index
    ) -> (block: NativeEditorBlock, endIndex: Array<String>.Index)? {
        guard isHTMLTableStartLine(lines[index]),
              let htmlTable = htmlTableHTML(in: lines, startingAt: index) else {
            return nil
        }

        let rows = htmlTableRows(from: htmlTable.html)
        guard rows.isEmpty == false else { return nil }

        let table = NativeEditorTable(rows: rows)
        return (
            NativeEditorBlock(
                kind: .table(table),
                text: AttributedString(NativeEditorDocument.previewText(for: .table(table))),
                alignment: .left,
                rawNode: NativeEditorTableNodeFactory.node(from: table)
            ),
            htmlTable.endIndex
        )
    }

    private static func isHTMLTableStartLine(_ line: String) -> Bool {
        if htmlTagAttributes(from: line, tagName: "table") != nil {
            return true
        }

        guard let attrs = htmlTagAttributes(from: line, tagName: "div"),
              let className = attrs["class"] else {
            return false
        }

        return className.split(whereSeparator: \.isWhitespace).contains("tableWrapper")
    }

    private static func htmlTableHTML(
        in lines: [String],
        startingAt index: Array<String>.Index
    ) -> (html: String, endIndex: Array<String>.Index)? {
        let startsWithWrapper = htmlTagAttributes(from: lines[index], tagName: "div")?["class"]?
            .split(whereSeparator: \.isWhitespace)
            .contains("tableWrapper") ?? false
        var tableLines: [String] = []
        var sawTable = false
        var currentIndex = index

        while currentIndex < lines.endIndex {
            let line = lines[currentIndex]
            tableLines.append(line)

            if firstHTMLTagAttributes(in: line, tagName: "table") != nil {
                sawTable = true
            }

            if sawTable, containsHTMLClosingTag(in: line, tagName: "table") {
                var endIndex = lines.index(after: currentIndex)
                if startsWithWrapper,
                   endIndex < lines.endIndex,
                   containsHTMLClosingTag(in: lines[endIndex], tagName: "div") {
                    tableLines.append(lines[endIndex])
                    endIndex = lines.index(after: endIndex)
                }
                return (tableLines.joined(separator: "\n"), endIndex)
            }

            currentIndex = lines.index(after: currentIndex)
        }

        return nil
    }

    private static func htmlTableRows(from html: String) -> [NativeEditorTableRow] {
        htmlTableRowBodies(from: html).compactMap { rowHTML in
            let cells = htmlTableCells(from: rowHTML)
            return cells.isEmpty ? nil : NativeEditorTableRow(cells: cells)
        }
    }

    private static func htmlTableRowBodies(from html: String) -> [String] {
        htmlRegexMatches(pattern: #"<tr\b[^>]*>(.*?)</tr>"#, in: html).compactMap {
            htmlRegexString(match: $0, captureIndex: 1, in: html)
        }
    }

    private static func htmlTableCells(from rowHTML: String) -> [NativeEditorTableCell] {
        htmlRegexMatches(pattern: #"<(th|td)\b([^>]*)>(.*?)</\1>"#, in: rowHTML)
            .prefix(NativeEditorTable.maximumColumnCount)
            .compactMap { match in
                guard let tagName = htmlRegexString(match: match, captureIndex: 1, in: rowHTML),
                      let attributeText = htmlRegexString(match: match, captureIndex: 2, in: rowHTML),
                      let body = htmlRegexString(match: match, captureIndex: 3, in: rowHTML) else {
                    return nil
                }

                return htmlTableCell(tagName: tagName, attributeText: attributeText, body: body)
            }
    }

    private static func htmlTableCell(tagName: String, attributeText: String, body: String) -> NativeEditorTableCell {
        let attrs = docmostInlineHTMLAttributes(from: "<\(tagName)\(attributeText)>")
        let paragraphAttrs = htmlTableParagraphAttributes(in: body)
        let preservedContent = htmlTablePreservedContent(from: body)
        let inlineContent = preservedContent.map(NativeEditorDocument.inlineContent(from:)) ??
            htmlTableInlineContent(from: body)
        let plainText = inlineContent.plainText

        return NativeEditorTableCell(
            plainText: plainText,
            inlineContent: inlineContent.preservedForTableCell,
            preservedContent: preservedContent,
            isHeader: tagName.localizedCaseInsensitiveCompare("th") == .orderedSame,
            textAlignment: htmlTableTextAlignment(from: paragraphAttrs),
            backgroundColor: nonEmptyHTMLTableAttribute(attrs["data-background-color"]) ??
                htmlStyleValue(named: "background-color", in: attrs["style"]),
            backgroundColorName: nonEmptyHTMLTableAttribute(attrs["data-background-color-name"]),
            columnSpan: htmlTableSpan(from: attrs["colspan"]),
            rowSpan: htmlTableSpan(from: attrs["rowspan"]),
            columnWidths: htmlTableColumnWidths(from: attrs)
        )
    }

    private static func htmlTableParagraphAttributes(in html: String) -> [String: String] {
        guard let match = htmlRegexMatches(pattern: #"<p\b([^>]*)>"#, in: html).first,
              let attributeText = htmlRegexString(match: match, captureIndex: 1, in: html) else {
            return [:]
        }

        return docmostInlineHTMLAttributes(from: "<p\(attributeText)>")
    }

    private static func htmlTableTextAlignment(from attrs: [String: String]) -> NativeEditorTextAlignment? {
        let value = nonEmptyHTMLTableAttribute(attrs["align"]) ??
            htmlStyleValue(named: "text-align", in: attrs["style"])
        guard let value else { return nil }
        return NativeEditorTextAlignment(rawValue: value.lowercased())
    }

    static func htmlTablePreservedContent(
        from html: String,
        dropsSinglePlainParagraph: Bool = true
    ) -> [ProseMirrorNode]? {
        guard html.utf8.contains(UInt8(ascii: "<")),
              let containerMatches = parsingContainerContent({ htmlTableContainerContentMatches(from: html) }) else {
            return nil
        }

        let containerRanges = containerMatches.map(\.range)
        let preservedMatches = containerMatches +
            htmlTableTextBlockContentMatches(from: html, excluding: containerRanges) +
            htmlTableCodeBlockContentMatches(from: html, excluding: containerRanges) +
            htmlTableDividerContentMatches(from: html, excluding: containerRanges) +
            htmlTableMediaContentMatches(from: html, excluding: containerRanges)
        let inlineGapMatches = htmlTableInlineGapContentMatches(from: html, between: preservedMatches)
        let nodes = (preservedMatches + inlineGapMatches)
            .sorted { $0.range.location < $1.range.location }
            .map(\.node)

        guard nodes.isEmpty == false else { return nil }
        if dropsSinglePlainParagraph,
           nodes.count == 1,
           nodes.first?.type == "paragraph",
           nodes.first?.attrs?.isEmpty != false {
            return nil
        }
        return nodes
    }

    /// The outermost elements that hold other blocks or stand for one. Plain wrappers are looked through.
    private static func htmlTableContainerContentMatches(from html: String) -> [HTMLTableContentMatch] {
        var end = 0
        return htmlElements(named: "div|details|blockquote|ul|ol|table", in: html).compactMap { element in
            guard element.range.location >= end, let node = htmlTableContainerNode(from: element) else { return nil }
            end = NSMaxRange(element.range)
            return HTMLTableContentMatch(range: element.range, node: node)
        }
    }

    private static func htmlTableContainerNode(from element: HTMLElement) -> ProseMirrorNode? {
        switch element.tagName {
        case "details":
            htmlTableDetailsNode(attrs: element.attrs, body: element.body)
        case "blockquote":
            htmlTableBlockquoteNode(attrs: element.attrs, body: element.body)
        case "ul", "ol":
            htmlTableListNode(tagName: element.tagName, attrs: element.attrs, body: element.body)
        case "table":
            htmlTableNode(from: element.body)
        default:
            htmlTableDivNode(attrs: element.attrs, body: element.body)
        }
    }

    private static func htmlTableDivNode(attrs: [String: String], body: String) -> ProseMirrorNode? {
        guard let dataType = nonEmptyHTMLTableAttribute(attrs["data-type"]) else { return nil }
        if dataType.localizedCaseInsensitiveCompare("callout") == .orderedSame {
            return htmlTableCalloutNode(attrs: attrs, body: body)
        }

        return htmlTableStructuralDivNode(dataType: dataType, attrs: attrs, body: body) ??
            htmlTableMediaDivNode(dataType: dataType, attrs: attrs, body: body) ??
            unsupportedDocmostHTMLNode(type: dataType, attrs: attrs, body: body)
    }

    private static func htmlTableNode(from html: String) -> ProseMirrorNode? {
        let rows = htmlTableRows(from: html)
        return rows.isEmpty ? nil : NativeEditorTableNodeFactory.node(from: NativeEditorTable(rows: rows))
    }

    private static func htmlTableTextBlockContentMatches(
        from html: String,
        excluding containerRanges: [NSRange]
    ) -> [HTMLTableContentMatch] {
        htmlRegexMatches(pattern: #"<(p|h[1-6])\b([^>]*)>(.*?)</\1>"#, in: html).compactMap { match in
            guard htmlTableRange(match.range, isNestedIn: containerRanges) == false,
                  let tagName = htmlRegexString(match: match, captureIndex: 1, in: html),
                  let attributeText = htmlRegexString(match: match, captureIndex: 2, in: html),
                  let body = htmlRegexString(match: match, captureIndex: 3, in: html) else {
                return nil
            }

            return HTMLTableContentMatch(
                range: match.range,
                node: htmlTableContentNode(tagName: tagName, attributeText: attributeText, body: body)
            )
        }
    }

    private static func htmlTableCodeBlockContentMatches(
        from html: String,
        excluding containerRanges: [NSRange]
    ) -> [HTMLTableContentMatch] {
        htmlRegexMatches(
            pattern: #"<pre\b([^>]*)>\s*<code\b([^>]*)>(.*?)</code>\s*</pre>"#,
            in: html
        )
        .compactMap { match in
            guard htmlTableRange(match.range, isNestedIn: containerRanges) == false,
                  let preAttributeText = htmlRegexString(match: match, captureIndex: 1, in: html),
                  let codeAttributeText = htmlRegexString(match: match, captureIndex: 2, in: html),
                  let body = htmlRegexString(match: match, captureIndex: 3, in: html) else {
                return nil
            }

            return HTMLTableContentMatch(
                range: match.range,
                node: htmlTableCodeBlockNode(
                    preAttributeText: preAttributeText,
                    codeAttributeText: codeAttributeText,
                    body: body
                )
            )
        }
    }

    private static func htmlTableDividerContentMatches(
        from html: String,
        excluding containerRanges: [NSRange]
    ) -> [HTMLTableContentMatch] {
        htmlRegexMatches(pattern: #"<hr\b[^>]*>"#, in: html)
            .filter { htmlTableRange($0.range, isNestedIn: containerRanges) == false }
            .map { HTMLTableContentMatch(range: $0.range, node: ProseMirrorNode(type: "horizontalRule")) }
    }

    static func htmlTableRange(_ range: NSRange, isNestedIn ranges: [NSRange]) -> Bool {
        ranges.contains { container in
            range.location > container.location && NSMaxRange(range) <= NSMaxRange(container)
        }
    }

    private static func htmlTableContentNode(
        tagName: String,
        attributeText: String,
        body: String
    ) -> ProseMirrorNode {
        let attrs = docmostInlineHTMLAttributes(from: "<\(tagName)\(attributeText)>")
        let content = NativeEditorDocument.inlineNodes(from: htmlTableInlineAttributedText(from: body))

        if let headingLevel = htmlTableHeadingLevel(from: tagName) {
            return ProseMirrorNode(
                type: "heading",
                attrs: htmlTableContentAttrs(baseAttrs: ["level": .int(headingLevel)], htmlAttrs: attrs),
                content: content
            )
        }

        return ProseMirrorNode(
            type: "paragraph",
            attrs: htmlTableContentAttrs(baseAttrs: [:], htmlAttrs: attrs),
            content: content
        )
    }

    static func htmlTableBlockquoteNode(attrs: [String: String], body: String) -> ProseMirrorNode {
        ProseMirrorNode(
            type: "blockquote",
            attrs: htmlTableBlockquoteAttrs(from: attrs),
            content: htmlTableContainerContent(from: body)
        )
    }

    private static func htmlTableBlockquoteAttrs(from attrs: [String: String]) -> [String: ProseMirrorJSONValue]? {
        let dataAttrs = attrs.compactMap { key, value -> (String, ProseMirrorJSONValue)? in
            guard key.hasPrefix("data-") else { return nil }
            return (String(key.dropFirst("data-".count)), .string(value))
        }
        let nodeAttrs = Dictionary(uniqueKeysWithValues: dataAttrs)
        return nodeAttrs.isEmpty ? nil : nodeAttrs
    }

    private static func htmlTableCalloutNode(
        attrs: [String: String],
        body: String
    ) -> ProseMirrorNode {
        var nodeAttrs: [String: ProseMirrorJSONValue] = [
            "type": .string(htmlTableSanitizedCalloutStyle(attrs["data-callout-type"] ?? "info"))
        ]
        if let icon = nonEmptyHTMLTableAttribute(attrs["data-callout-icon"]) {
            nodeAttrs["icon"] = .string(icon)
        }

        return ProseMirrorNode(
            type: "callout",
            attrs: nodeAttrs,
            content: htmlTableContainerContent(from: body)
        )
    }

    static func htmlTableContainerContent(from html: String) -> [ProseMirrorNode] {
        if let preservedContent = htmlTablePreservedContent(from: html, dropsSinglePlainParagraph: false) {
            return preservedContent
        }

        return [
            ProseMirrorNode(
                type: "paragraph",
                content: NativeEditorDocument.inlineNodes(from: htmlTableInlineAttributedText(from: html))
            )
        ]
    }

    private static func htmlTableSanitizedCalloutStyle(_ value: String) -> String {
        let sanitizedScalars = value.lowercased().unicodeScalars.filter {
            CharacterSet.alphanumerics.contains($0)
        }
        let sanitized = String(String.UnicodeScalarView(sanitizedScalars))
        return sanitized.isEmpty ? "info" : sanitized
    }

    private static func htmlTableListNode(
        tagName: String,
        attrs: [String: String],
        body: String
    ) -> ProseMirrorNode {
        let isOrderedList = htmlTagNameMatches(tagName, "ol")
        let isTaskList = isOrderedList == false &&
            attrs["data-type"]?.compare("taskList", options: .caseInsensitive) == .orderedSame
        let nodeType = isOrderedList ? "orderedList" : (isTaskList ? "taskList" : "bulletList")
        var nodeAttrs = [String: ProseMirrorJSONValue]()

        if isOrderedList, let start = Int(attrs["start"] ?? ""), start != 1 {
            nodeAttrs["start"] = .int(start)
        }

        return ProseMirrorNode(
            type: nodeType,
            attrs: nodeAttrs.isEmpty ? nil : nodeAttrs,
            content: htmlTableListItems(from: body, itemType: isTaskList ? "taskItem" : "listItem")
        )
    }

    private static func htmlTableListItems(from html: String, itemType: String) -> [ProseMirrorNode] {
        outermostHTMLElements(named: "li", in: html).map { item in
            htmlTableListItemNode(itemType: itemType, attrs: item.attrs, body: item.body)
        }
    }

    private static func htmlTableListItemNode(
        itemType: String,
        attrs: [String: String],
        body: String
    ) -> ProseMirrorNode {
        var nodeAttrs: [String: ProseMirrorJSONValue]?
        if itemType == "taskItem" {
            nodeAttrs = ["checked": .bool(htmlTableTaskItemIsChecked(attrs: attrs, body: body))]
        }

        return ProseMirrorNode(type: itemType, attrs: nodeAttrs, content: htmlTableContainerContent(from: body))
    }

    private static func htmlTableTaskItemIsChecked(attrs: [String: String], body: String) -> Bool {
        if let value = attrs["data-checked"] ?? attrs["checked"] ?? attrs["aria-checked"] {
            return htmlTableBooleanAttributeIsTruthy(value)
        }

        return htmlRegexMatches(pattern: #"<input\b[^>]*\bchecked(?:\s*=\s*['"]?(?:checked|true|1)['"]?)?"#, in: body)
            .isEmpty == false
    }

    private static func htmlTableBooleanAttributeIsTruthy(_ value: String) -> Bool {
        let normalizedValue = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return normalizedValue == "" ||
            normalizedValue == "true" ||
            normalizedValue == "checked" ||
            normalizedValue == "1"
    }

    private static func htmlTableCodeBlockNode(
        preAttributeText: String,
        codeAttributeText: String,
        body: String
    ) -> ProseMirrorNode {
        let preAttrs = docmostInlineHTMLAttributes(from: "<pre\(preAttributeText)>")
        let codeAttrs = docmostInlineHTMLAttributes(from: "<code\(codeAttributeText)>")
        var attrs = [String: ProseMirrorJSONValue]()

        if let language = htmlTableCodeBlockLanguage(codeAttrs: codeAttrs, preAttrs: preAttrs) {
            attrs["language"] = .string(language)
        }

        let text = unescapedInlineHTMLText(body)
        return ProseMirrorNode(
            type: "codeBlock",
            attrs: attrs.isEmpty ? nil : attrs,
            content: text.isEmpty ? [] : [ProseMirrorNode(type: "text", text: text)]
        )
    }

    private static func htmlTableCodeBlockLanguage(
        codeAttrs: [String: String],
        preAttrs: [String: String]
    ) -> String? {
        nonEmptyHTMLTableAttribute(codeAttrs["data-language"]) ??
            nonEmptyHTMLTableAttribute(codeAttrs["language"]) ??
            htmlTableCodeBlockLanguage(fromClassName: codeAttrs["class"]) ??
            nonEmptyHTMLTableAttribute(preAttrs["data-language"]) ??
            nonEmptyHTMLTableAttribute(preAttrs["language"]) ??
            htmlTableCodeBlockLanguage(fromClassName: preAttrs["class"])
    }

    private static func htmlTableCodeBlockLanguage(fromClassName className: String?) -> String? {
        guard let className else { return nil }

        for component in className.split(whereSeparator: \.isWhitespace) {
            let lowercasedComponent = component.lowercased()
            if lowercasedComponent.hasPrefix("language-") {
                return nonEmptyHTMLTableAttribute(String(component.dropFirst("language-".count)))
            }
            if lowercasedComponent.hasPrefix("lang-") {
                return nonEmptyHTMLTableAttribute(String(component.dropFirst("lang-".count)))
            }
        }

        return nil
    }

    private static func htmlTableHeadingLevel(from tagName: String) -> Int? {
        guard tagName.count == 2,
              tagName.first?.lowercased() == "h",
              let level = Int(tagName.suffix(1)) else {
            return nil
        }
        return min(max(level, 1), 6)
    }

    private static func htmlTableContentAttrs(
        baseAttrs: [String: ProseMirrorJSONValue],
        htmlAttrs: [String: String]
    ) -> [String: ProseMirrorJSONValue]? {
        var attrs = baseAttrs
        if let textAlignment = htmlTableTextAlignment(from: htmlAttrs) {
            attrs["textAlign"] = .string(textAlignment.rawValue)
        }
        return attrs.isEmpty ? nil : attrs
    }

    private static func htmlTableSpan(from value: String?) -> Int {
        max(Int(value ?? "") ?? 1, 1)
    }

    private static func htmlTableColumnWidths(from attrs: [String: String]) -> [Int] {
        guard let value = nonEmptyHTMLTableAttribute(attrs["colwidth"] ?? attrs["data-colwidth"]) else {
            return []
        }

        return value.split { character in
            character == "," || character.isWhitespace
        }
        .compactMap { Int($0) }
    }

    private static func htmlStyleValue(named name: String, in style: String?) -> String? {
        guard let style else { return nil }
        let normalizedName = name.lowercased()

        for declaration in style.split(separator: ";") {
            let parts = declaration.split(separator: ":", maxSplits: 1).map {
                String($0).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            guard parts.count == 2, parts[0].lowercased() == normalizedName else {
                continue
            }

            return parts[1].isEmpty ? nil : parts[1]
        }

        return nil
    }

    static func nonEmptyHTMLTableAttribute(_ value: String?) -> String? {
        guard let value, value.isEmpty == false else { return nil }
        return value
    }
}

struct HTMLTableContentMatch {
    var range: NSRange
    var node: ProseMirrorNode
}
