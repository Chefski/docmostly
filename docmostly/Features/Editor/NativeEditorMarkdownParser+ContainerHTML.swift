import Foundation

extension NativeEditorMarkdownParser {
    static func docmostContainerHTMLBlock(
        in lines: [String],
        startingAt index: Array<String>.Index
    ) -> (block: NativeEditorBlock, endIndex: Array<String>.Index)? {
        if let callout = calloutHTMLBlock(in: lines, startingAt: index) {
            return callout
        }

        if let details = detailsContainerHTMLBlock(in: lines, startingAt: index) {
            return details
        }

        return mathBlockHTMLBlock(in: lines, startingAt: index) ?? blockquoteHTMLBlock(in: lines, startingAt: index)
    }

    static func docmostContainerHTMLMarkdown(from block: NativeEditorBlock) -> String? {
        if let structuredMarkdown = structuredContainerMarkdown(from: block) {
            return structuredMarkdown
        }

        return switch block.kind {
        case .callout(let callout):
            calloutNeedsDocmostHTMLMarkdown(callout) ? calloutHTMLMarkdown(from: callout) : nil
        case .details(let details):
            detailsHTMLMarkdown(from: details)
        default:
            nil
        }
    }

    private static func calloutNeedsDocmostHTMLMarkdown(_ callout: NativeEditorCalloutBlock) -> Bool {
        guard callout.icon == nil else { return true }
        return calloutFenceCannotPreserveStyle(callout.style)
    }

    private static func calloutFenceCannotPreserveStyle(_ style: String) -> Bool {
        let sanitizedStyle = sanitizedContainerCalloutStyle(style)
        let docmostCalloutStyles: Set<String> = ["default", "info", "note", "success", "warning", "danger"]
        let docmostFenceStyles: Set<String> = ["info", "success", "warning", "danger"]
        return docmostCalloutStyles.contains(sanitizedStyle) && docmostFenceStyles.contains(sanitizedStyle) == false
    }

    private static func calloutHTMLBlock(
        in lines: [String],
        startingAt index: Array<String>.Index
    ) -> (block: NativeEditorBlock, endIndex: Array<String>.Index)? {
        guard
            let attributes = htmlTagAttributes(from: lines[index], tagName: "div"),
            attributes["data-type"]?.localizedCaseInsensitiveCompare("callout") == .orderedSame
        else {
            return nil
        }

        let body = htmlContainerBody(in: lines, startingAt: index, tagName: "div")
        guard let body else { return nil }

        let contentNodes = containerContentNodes(from: body.lines)
        let callout = NativeEditorCalloutBlock(
            style: sanitizedContainerCalloutStyle(attributes["data-callout-type"] ?? "info"),
            icon: nonEmptyContainerHTMLAttribute(attributes["data-callout-icon"]),
            previewText: containerPreviewText(from: contentNodes)
        )
        return (
            containerBlock(
                kind: .callout(callout),
                rawNode: calloutHTMLNode(from: callout, content: contentNodes)
            ),
            body.endIndex
        )
    }

    private static func detailsContainerHTMLBlock(
        in lines: [String],
        startingAt index: Array<String>.Index
    ) -> (block: NativeEditorBlock, endIndex: Array<String>.Index)? {
        guard let attributes = htmlTagAttributes(from: lines[index], tagName: "details"),
              let body = htmlContainerBody(in: lines, startingAt: index, tagName: "details") else {
            return nil
        }

        let html = body.lines.joined(separator: "\n")
        let content = htmlElements(named: "div", in: html).first { element in
            element.attrs["data-type"]?.localizedCaseInsensitiveCompare("detailsContent") == .orderedSame
        }
        // Without it the body is Markdown and `detailsHTMLBlock` reads it.
        guard let content else { return nil }

        let contentNodes = containerContentNodes(from: containerBodyLines(from: content.body))
        let summaryNodes = htmlTableDetailsSummaryNodes(from: html)
        let details = NativeEditorDetailsBlock(
            summary: NativeEditorDocument.plainText(in: summaryNodes),
            previewText: containerPreviewText(from: contentNodes),
            isOpen: attributes.keys.contains("open")
        )

        return (
            containerBlock(
                kind: .details(details),
                rawNode: detailsNode(isOpen: details.isOpen, summary: summaryNodes, content: contentNodes)
            ),
            body.endIndex
        )
    }

    private static func mathBlockHTMLBlock(
        in lines: [String],
        startingAt index: Array<String>.Index
    ) -> (block: NativeEditorBlock, endIndex: Array<String>.Index)? {
        guard
            let attributes = htmlTagAttributes(from: lines[index], tagName: "div"),
            attributes["data-type"]?.localizedCaseInsensitiveCompare("mathBlock") == .orderedSame,
            attributes.keys.contains("data-katex")
        else {
            return nil
        }

        let body = htmlContainerBody(in: lines, startingAt: index, tagName: "div")
        guard let body else { return nil }

        let math = NativeEditorMathBlock(text: containerBodyText(from: body.lines))
        return (
            containerBlock(kind: .mathBlock(math), rawNode: NativeEditorRichBlockNodeFactory.mathBlockNode(from: math)),
            body.endIndex
        )
    }

    static func unsupportedDocmostHTMLBlock(
        in lines: [String],
        startingAt index: Array<String>.Index
    ) -> (block: NativeEditorBlock, endIndex: Array<String>.Index)? {
        guard
            let opening = htmlContainerOpening(in: lines, startingAt: index, tagName: "div"),
            let type = nonEmptyContainerHTMLAttribute(opening.attributes["data-type"]),
            isKnownDocmostHTMLDataType(type) == false,
            let body = htmlContainerBody(
                openingLine: opening.line,
                in: lines,
                bodyStartingAt: opening.endIndex,
                tagName: "div"
            )
        else {
            return nil
        }

        return (
            NativeEditorBlock(
                kind: .unsupported(type: type),
                text: AttributedString(NativeEditorDocument.previewText(for: .unsupported(type: type))),
                alignment: .left,
                rawNode: unsupportedDocmostHTMLNode(
                    type: type,
                    attrs: opening.attributes,
                    body: body.lines.joined(separator: "\n")
                )
            ),
            body.endIndex
        )
    }

    static func unsupportedDocmostHTMLNode(
        type: String,
        attrs: [String: String],
        body: String
    ) -> ProseMirrorNode? {
        guard isKnownDocmostHTMLDataType(type) == false else { return nil }

        let contentNodes = containerContentNodes(from: containerBodyLines(from: body))
        return ProseMirrorNode(
            type: type,
            attrs: unsupportedDocmostHTMLAttrs(from: attrs),
            content: contentNodes.isEmpty ? nil : contentNodes
        )
    }

    private static func calloutHTMLMarkdown(from callout: NativeEditorCalloutBlock) -> String {
        let openingTag = containerHTMLTag("div", attributes: [
            ("data-type", "callout"),
            ("data-callout-type", sanitizedContainerCalloutStyle(callout.style)),
            ("data-callout-icon", callout.icon)
        ])

        return """
        \(openingTag)
        \(escapedInlineHTMLText(callout.previewText.trimmingCharacters(in: .whitespacesAndNewlines)))
        </div>
        """
    }

    private static func detailsHTMLMarkdown(from details: NativeEditorDetailsBlock) -> String {
        let openingTag = containerHTMLTag("details", attributes: [
            ("open", details.isOpen ? "" : nil)
        ])
        let summary = escapedInlineHTMLText(details.summary.trimmingCharacters(in: .whitespacesAndNewlines))
        let body = escapedInlineHTMLText(details.previewText.trimmingCharacters(in: .whitespacesAndNewlines))

        return """
        \(openingTag)
        <summary data-type="detailsSummary">\(summary)</summary>
        <div data-type="detailsContent">
        \(body)
        </div>
        </details>
        """
    }

    static func htmlContainerBody(
        in lines: [String],
        startingAt index: Array<String>.Index,
        tagName: String
    ) -> (lines: [String], endIndex: Array<String>.Index)? {
        htmlContainerBody(
            openingLine: lines[index],
            in: lines,
            bodyStartingAt: lines.index(after: index),
            tagName: tagName
        )
    }

    private static func htmlContainerBody(
        openingLine: String,
        in lines: [String],
        bodyStartingAt bodyStartIndex: Array<String>.Index,
        tagName: String
    ) -> (lines: [String], endIndex: Array<String>.Index)? {
        let openingDepth = htmlTagDepthDelta(in: openingLine, tagName: tagName)
        if openingDepth <= 0, let inlineBody = inlineHTMLBody(in: openingLine, tagName: tagName) {
            return ([inlineBody], bodyStartIndex)
        }

        let textAfterOpening = openingLine.split(separator: ">", maxSplits: 1).dropFirst().first ?? ""
        var bodyLines = textAfterOpening.allSatisfy(\.isWhitespace) ? [] : [String(textAfterOpening)]
        var depth = max(openingDepth, 1)
        var currentIndex = bodyStartIndex
        while currentIndex < lines.endIndex {
            let currentLine = lines[currentIndex]
            let nextDepth = depth + htmlTagDepthDelta(in: currentLine, tagName: tagName)
            if nextDepth <= 0 {
                if let bodyPrefix = htmlLinePrefixBeforeClosingTag(in: currentLine, tagName: tagName) {
                    bodyLines.append(bodyPrefix)
                }
                return (bodyLines, lines.index(after: currentIndex))
            }

            bodyLines.append(currentLine)
            depth = nextDepth
            currentIndex = lines.index(after: currentIndex)
        }

        return nil
    }

    private static func inlineHTMLBody(in line: String, tagName: String) -> String? {
        guard
            containsHTMLClosingTag(in: line, tagName: tagName),
            let openingEnd = line.firstIndex(of: ">"),
            let closingRange = line.range(of: "</\(tagName)>", options: [.caseInsensitive, .backwards])
        else {
            return nil
        }

        let bodyStart = line.index(after: openingEnd)
        guard bodyStart <= closingRange.lowerBound else { return "" }
        return String(line[bodyStart..<closingRange.lowerBound])
    }

    private static func htmlLinePrefixBeforeClosingTag(in line: String, tagName: String) -> String? {
        guard let closingRange = line.range(of: "</\(tagName)>", options: [.caseInsensitive, .backwards]) else {
            return nil
        }

        let prefix = String(line[..<closingRange.lowerBound])
        return prefix.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : prefix
    }

    private static func containerBodyText(from lines: [String]) -> String {
        lines.compactMap(containerBodyLineText(from:))
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func containerBodyLineText(from line: String) -> String? {
        let trimmedLine = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedLine.isEmpty == false else { return nil }

        if trimmedLine.localizedCaseInsensitiveCompare("<p>") == .orderedSame ||
            trimmedLine.localizedCaseInsensitiveCompare("</p>") == .orderedSame {
            return nil
        }

        if let paragraphText = paragraphHTMLText(from: trimmedLine) {
            return paragraphText
        }

        return unescapedInlineHTMLText(trimmedLine)
    }

    private static func paragraphHTMLText(from line: String) -> String? {
        guard
            line.localizedCaseInsensitiveContains("<p"),
            line.localizedCaseInsensitiveContains("</p>"),
            let openingEnd = line.firstIndex(of: ">"),
            let closingRange = line.range(of: "</p>", options: [.caseInsensitive, .backwards])
        else {
            return nil
        }

        let contentStart = line.index(after: openingEnd)
        guard contentStart <= closingRange.lowerBound else { return "" }
        return unescapedInlineHTMLText(String(line[contentStart..<closingRange.lowerBound]))
    }

    static func containerContentNodes(from lines: [String]) -> [ProseMirrorNode] {
        let html = lines.joined(separator: "\n")
        if let nodes = htmlTablePreservedContent(from: html, dropsSinglePlainParagraph: false) {
            return nodes
        }

        let text = containerBodyText(from: lines)
        guard text.isEmpty == false else { return [] }
        return [containerParagraphNode(text)]
    }

    static func containerPreviewText(from nodes: [ProseMirrorNode]) -> String {
        nodes.map { NativeEditorDocument.plainText(in: [$0]) }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { $0.isEmpty == false }
            .joined(separator: "\n")
    }

    private static func calloutHTMLNode(
        from callout: NativeEditorCalloutBlock,
        content: [ProseMirrorNode]
    ) -> ProseMirrorNode {
        var attrs: [String: ProseMirrorJSONValue] = ["type": .string(callout.style)]
        if let icon = callout.icon {
            attrs["icon"] = .string(icon)
        }

        return ProseMirrorNode(
            type: "callout",
            attrs: attrs,
            content: content.isEmpty ? [containerParagraphNode(callout.previewText)] : content
        )
    }

    static func detailsNode(
        isOpen: Bool,
        summary: [ProseMirrorNode],
        content: [ProseMirrorNode]
    ) -> ProseMirrorNode {
        ProseMirrorNode(
            type: "details",
            attrs: ["open": .bool(isOpen)],
            content: [
                ProseMirrorNode(type: "detailsSummary", content: summary),
                ProseMirrorNode(
                    type: "detailsContent",
                    content: content.isEmpty ? [ProseMirrorNode(type: "paragraph", content: [])] : content
                )
            ]
        )
    }

    private static func containerParagraphNode(_ text: String) -> ProseMirrorNode {
        ProseMirrorNode(
            type: "paragraph",
            content: NativeEditorDocument.inlineNodes(from: inlineText(from: text))
        )
    }

    static func containerBodyLines(from html: String) -> [String] {
        html.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    }

    static func containerBlock(kind: NativeEditorBlockKind, rawNode: ProseMirrorNode) -> NativeEditorBlock {
        NativeEditorBlock(
            kind: kind,
            text: AttributedString(NativeEditorDocument.previewText(for: kind)),
            alignment: .left,
            rawNode: rawNode
        )
    }

    private static func containerHTMLTag(_ name: String, attributes: [(String, String?)]) -> String {
        let attributeText = attributes.compactMap { key, value -> String? in
            guard let value else { return nil }
            return #"\#(key)="\#(escapedInlineHTMLAttribute(value))""#
        }.joined(separator: " ")

        return attributeText.isEmpty ? "<\(name)>" : "<\(name) \(attributeText)>"
    }

    private static func nonEmptyContainerHTMLAttribute(_ value: String?) -> String? {
        guard let value, value.isEmpty == false else {
            return nil
        }
        return value
    }

    private static func unsupportedDocmostHTMLAttrs(
        from attributes: [String: String]
    ) -> [String: ProseMirrorJSONValue]? {
        let rawAttrs = attributes.reduce(into: [String: ProseMirrorJSONValue]()) { result, attribute in
            guard attribute.key.hasPrefix("data-"),
                  attribute.key != "data-type" else {
                return
            }

            let dataAttributeName = String(attribute.key.dropFirst("data-".count))
            let key = proseMirrorAttrName(fromDocmostDataAttributeName: dataAttributeName)
            guard key.isEmpty == false else { return }
            result[key] = .string(attribute.value)
        }

        return rawAttrs.isEmpty ? nil : rawAttrs
    }

    private static func isKnownDocmostHTMLDataType(_ type: String) -> Bool {
        knownDocmostHTMLDataTypes.contains {
            $0.localizedCaseInsensitiveCompare(type) == .orderedSame
        }
    }

    private static var knownDocmostHTMLDataTypes: [String] {
        [
            "attachment",
            "base-embed",
            "callout",
            "column",
            "columns",
            "detailsContent",
            "detailsSummary",
            "drawio",
            "embed",
            "excalidraw",
            "mathBlock",
            "pageBreak",
            "pdf",
            "subpages",
            "taskItem",
            "taskList",
            "transclusionReference",
            "transclusionSource"
        ]
    }

    private static func sanitizedContainerCalloutStyle(_ value: String) -> String {
        let sanitizedScalars = value.lowercased().unicodeScalars.filter {
            CharacterSet.alphanumerics.contains($0)
        }
        let sanitized = String(String.UnicodeScalarView(sanitizedScalars))
        return sanitized.isEmpty ? "info" : sanitized
    }
}
