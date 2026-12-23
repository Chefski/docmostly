import Foundation
import SwiftUI

extension NativeEditorMarkdownParser {
    static func htmlTableStructuralDivNode(
        dataType: String,
        attrs: [String: String],
        body: String
    ) -> ProseMirrorNode? {
        if dataType.localizedCaseInsensitiveCompare("columns") == .orderedSame {
            return htmlTableColumnsNode(attrs: attrs, body: body)
        }

        return htmlTableStructuralDivType(from: dataType).map { type in
            htmlTableStructuralNode(type: type, attrs: attrs, body: body)
        }
    }

    private static func htmlTableStructuralNode(
        type: String,
        attrs: [String: String],
        body: String
    ) -> ProseMirrorNode {
        switch type {
        case "mathBlock":
            return ProseMirrorNode(
                type: "mathBlock",
                attrs: ["text": .string(htmlTableStructuralText(from: body))]
            )
        case "base-embed":
            return ProseMirrorNode(type: "base", attrs: [
                "pageId": nonEmptyHTMLTableAttribute(attrs["data-page-id"]).map(ProseMirrorJSONValue.string) ?? .null
            ])
        case "transclusionReference":
            return htmlTableTransclusionReferenceNode(attrs: attrs)
        case "transclusionSource":
            return htmlTableTransclusionSourceNode(attrs: attrs, body: body)
        case "pageBreak":
            return ProseMirrorNode(type: "pageBreak")
        default:
            return ProseMirrorNode(type: "subpages")
        }
    }

    static func htmlTableDetailsNode(attrs: [String: String], body: String) -> ProseMirrorNode {
        let detailsContent = htmlTableDetailsContentNodes(from: body)

        return ProseMirrorNode(
            type: "details",
            attrs: ["open": .bool(htmlTableDetailsIsOpen(attrs: attrs))],
            content: [
                ProseMirrorNode(
                    type: "detailsSummary",
                    content: htmlTableDetailsSummaryNodes(from: body)
                ),
                ProseMirrorNode(
                    type: "detailsContent",
                    content: detailsContent
                )
            ]
        )
    }

    private static func htmlTableColumnsNode(attrs: [String: String], body: String) -> ProseMirrorNode {
        let columns = htmlElements(named: "div", in: body).filter { element in
            element.attrs["data-type"]?.localizedCaseInsensitiveCompare("column") == .orderedSame
        }
        return ProseMirrorNode(
            type: "columns",
            attrs: [
                "layout": .string(nonEmptyHTMLTableAttribute(attrs["data-layout"]) ?? "two_equal"),
                "widthMode": .string(nonEmptyHTMLTableAttribute(attrs["data-width-mode"]) ?? "normal")
            ],
            content: columns.map(htmlTableColumnNode(from:))
        )
    }

    private static func htmlTableColumnNode(from container: HTMLElement) -> ProseMirrorNode {
        let content = htmlTableColumnContent(from: container.body)
        return ProseMirrorNode(
            type: "column",
            attrs: [
                "width": htmlTableStructuralNumber(
                    from: nonEmptyHTMLTableAttribute(container.attrs["data-width"]) ?? "1"
                )
            ],
            content: content
        )
    }

    private static func htmlTableColumnContent(from body: String) -> [ProseMirrorNode] {
        let content = containerContentNodes(from: containerBodyLines(from: body))
        if content.isEmpty == false {
            return content
        }

        return [
            ProseMirrorNode(
                type: "paragraph",
                content: NativeEditorDocument.inlineNodes(from: inlineText(from: htmlTableStructuralText(from: body)))
            )
        ]
    }

    private static func htmlTableTransclusionReferenceNode(attrs: [String: String]) -> ProseMirrorNode {
        var nodeAttrs = [String: ProseMirrorJSONValue]()

        if let sourcePageID = nonEmptyHTMLTableAttribute(attrs["data-source-page-id"]) {
            nodeAttrs["sourcePageId"] = .string(sourcePageID)
        }
        if let transclusionID = nonEmptyHTMLTableAttribute(attrs["data-transclusion-id"]) {
            nodeAttrs["transclusionId"] = .string(transclusionID)
        }

        return ProseMirrorNode(
            type: "transclusionReference",
            attrs: nodeAttrs.isEmpty ? nil : nodeAttrs
        )
    }

    private static func htmlTableTransclusionSourceNode(
        attrs: [String: String],
        body: String
    ) -> ProseMirrorNode {
        var nodeAttrs = [String: ProseMirrorJSONValue]()
        let content = containerContentNodes(from: containerBodyLines(from: body))

        if let identifier = nonEmptyHTMLTableAttribute(attrs["data-id"]) {
            nodeAttrs["id"] = .string(identifier)
        }

        return ProseMirrorNode(
            type: "transclusionSource",
            attrs: nodeAttrs.isEmpty ? nil : nodeAttrs,
            content: content.isEmpty ? [
                ProseMirrorNode(
                    type: "paragraph",
                    content: NativeEditorDocument.inlineNodes(
                        from: inlineText(from: htmlTableStructuralText(from: body))
                    )
                )
            ] : content
        )
    }

    private static func htmlTableStructuralDivType(from dataType: String?) -> String? {
        guard let dataType else { return nil }
        for supportedType in [
            "mathBlock",
            "base-embed",
            "transclusionReference",
            "transclusionSource",
            "subpages",
            "pageBreak"
        ]
            where dataType.localizedCaseInsensitiveCompare(supportedType) == .orderedSame {
            return supportedType
        }
        return nil
    }

    static func htmlTableDetailsSummaryNodes(from html: String) -> [ProseMirrorNode] {
        let summary = outermostHTMLElements(named: "summary", in: html).first?.body
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let nodes = NativeEditorDocument.inlineNodes(from: htmlTableInlineAttributedText(from: summary))
        return nodes.isEmpty ? [ProseMirrorNode(type: "text", text: "Details")] : nodes
    }

    private static func htmlTableDetailsContentNodes(from html: String) -> [ProseMirrorNode] {
        let elements = outermostHTMLElements(named: "div|summary", in: html)
        let content = elements.first { element in
            element.attrs["data-type"]?.localizedCaseInsensitiveCompare("detailsContent") == .orderedSame
        }
        if let content {
            return containerContentNodes(from: containerBodyLines(from: content.body))
        }

        // Details that Docmost did not write have their content right after the summary.
        let summaryEnd = elements.first { $0.tagName == "summary" }.map { NSMaxRange($0.range) } ?? 0
        let contentRange = NSRange(location: summaryEnd, length: html.utf16.count - summaryEnd)
        return Range(contentRange, in: html).map { htmlTableContainerContent(from: String(html[$0])) } ?? []
    }

    private static func htmlTableDetailsIsOpen(attrs: [String: String]) -> Bool {
        guard let value = attrs["open"] else { return false }
        let normalizedValue = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return normalizedValue == "" || normalizedValue == "open" || normalizedValue == "true" || normalizedValue == "1"
    }

    private static func htmlTableStructuralNumber(from value: String) -> ProseMirrorJSONValue {
        let trimmedValue = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if let intValue = Int(trimmedValue) {
            return .int(intValue)
        }
        if let doubleValue = Double(trimmedValue) {
            return .double(doubleValue)
        }
        return .int(1)
    }

    private static func htmlTableStructuralText(from html: String) -> String {
        let lineBreaks = htmlRegexReplacing(pattern: #"<br\s*/?>"#, in: html, with: "\n")
        let withoutOpeningParagraphs = htmlRegexReplacing(
            pattern: #"<p\b[^>]*>"#,
            in: lineBreaks,
            with: ""
        )
        let withoutClosingParagraphs = htmlRegexReplacing(
            pattern: #"</p>"#,
            in: withoutOpeningParagraphs,
            with: "\n"
        )
        let withoutTags = htmlRegexReplacing(
            pattern: #"<[^>]+>"#,
            in: withoutClosingParagraphs,
            with: ""
        )

        return unescapedInlineHTMLText(withoutTags).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
