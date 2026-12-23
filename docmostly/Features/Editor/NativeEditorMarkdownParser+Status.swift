import Foundation
import SwiftUI

extension NativeEditorMarkdownParser {
    static func statusMarkdown(from status: NativeEditorStatusBadge) -> String {
        let color = escapedInlineHTMLAttribute(status.color)
        let text = escapedInlineHTMLText(status.text)
        return #"<span data-type="status" data-color="\#(color)">\#(text)</span>"#
    }

    static func nextDocmostStatusHTML(
        in markdown: Substring
    ) -> (range: Range<String.Index>, status: NativeEditorStatusBadge)? {
        var searchStart = markdown.startIndex
        var codeSpans = MarkdownCodeSpans(in: markdown, startingAt: markdown.startIndex)

        while searchStart < markdown.endIndex,
              let openRange = markdown[searchStart...].range(of: "<span", options: .caseInsensitive) {
            guard codeSpans.isLiteral(at: openRange.lowerBound) == false else {
                searchStart = openRange.upperBound
                continue
            }

            guard let openTagEnd = markdown[openRange.upperBound...].firstIndex(of: ">") else {
                return nil
            }

            let openingTag = String(markdown[openRange.lowerBound...openTagEnd])
            let attrs = docmostInlineHTMLAttributes(from: openingTag)
            guard attrs["data-type"]?.localizedCaseInsensitiveCompare("status") == .orderedSame else {
                searchStart = markdown.index(after: openRange.lowerBound)
                continue
            }

            let contentStart = markdown.index(after: openTagEnd)
            guard let closeRange = matchingCloseSpanRange(in: markdown, bodyStart: contentStart) else {
                guard markdown[contentStart...].range(of: "</span>", options: .caseInsensitive) != nil else {
                    return nil
                }
                searchStart = contentStart
                continue
            }

            return (
                openRange.lowerBound..<closeRange.upperBound,
                statusBadge(from: attrs, fallbackHTMLText: String(markdown[contentStart..<closeRange.lowerBound]))
            )
        }

        return nil
    }

    static func statusBadge(from attrs: [String: String], fallbackHTMLText: String) -> NativeEditorStatusBadge {
        NativeEditorStatusBadge(
            text: unescapedInlineHTMLText(fallbackHTMLText),
            color: attrs["data-color"]?.trimmedNonEmpty ?? "gray"
        )
    }

    static func appendStatus(_ status: NativeEditorStatusBadge, to result: inout AttributedString) {
        var segment = AttributedString(status.text)
        segment[NativeEditorStatusAttribute.self] = status
        result += segment
    }
}

private extension String {
    var trimmedNonEmpty: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
