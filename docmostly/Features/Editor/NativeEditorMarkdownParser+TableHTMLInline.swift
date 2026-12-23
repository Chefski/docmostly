import Foundation

extension NativeEditorMarkdownParser {
    static func htmlTableInlineContent(from html: String) -> [NativeEditorInlineContent] {
        let attributedText = htmlTableInlineAttributedText(from: html)
        return NativeEditorDocument.inlineContent(from: NativeEditorDocument.inlineNodes(from: attributedText))
    }

    /// Reads inline HTML as Docmost writes it. Text between tags is literal, never Markdown.
    static func htmlTableInlineAttributedText(from html: String) -> AttributedString {
        htmlTableInlineText(from: htmlTableInlineHTML(from: html)[...])
    }

    private static func htmlTableInlineText(from html: Substring) -> AttributedString {
        var output = AttributedString("")
        var remaining = html
        var scanner = HTMLTableInlineScanner()

        while let element = scanner.nextElement(in: remaining) {
            appendHTMLTablePlainText(String(remaining[..<element.range.lowerBound]), to: &output)
            output += htmlTableInlineText(from: element, in: remaining)
            remaining = remaining[element.range.upperBound...]
        }

        appendHTMLTablePlainText(String(remaining), to: &output)
        return output
    }

    private static func htmlTableInlineHTML(from html: String) -> String {
        guard html.utf8.contains(UInt8(ascii: "<")) else { return html }

        let paragraphSeparated = htmlTableInlineRegexReplacing(
            pattern: #"</p>\s*<p\b[^>]*>"#,
            in: html,
            with: "\n"
        )
        let hardBreakSeparated = htmlTableInlineRegexReplacing(
            pattern: #"<br\s*/?>"#,
            in: paragraphSeparated,
            with: "\n"
        )
        let withoutOpeningParagraphs = htmlTableInlineRegexReplacing(
            pattern: #"<p\b[^>]*>"#,
            in: hardBreakSeparated,
            with: ""
        )
        return htmlTableInlineRegexReplacing(pattern: #"</p>"#, in: withoutOpeningParagraphs, with: "")
    }

    private struct HTMLTableInlineElement {
        var tagName: String
        var range: Range<String.Index>
        var openingTagRange: Range<String.Index>
        var bodyRange: Range<String.Index>
    }

    /// Finds the inline elements to keep from left to right. The next element of each tag stays valid until it has been
    /// passed, so a long paragraph is not searched again for every mark in it.
    private struct HTMLTableInlineScanner {
        private static let tagNames = [
            "span", "a", "mark", "u", "sup", "sub", "strong", "b", "em", "i", "code", "s", "strike", "del"
        ]
        private var elements = [HTMLTableInlineElement?](repeating: nil, count: tagNames.count)
        private var exhausted = [Bool](repeating: false, count: tagNames.count)

        mutating func nextElement(in remaining: Substring) -> HTMLTableInlineElement? {
            for (index, tagName) in Self.tagNames.enumerated() where exhausted[index] == false {
                if let element = elements[index], element.range.lowerBound >= remaining.startIndex { continue }
                elements[index] = nextHTMLTableInlineElement(in: remaining, tagName: tagName)
                exhausted[index] = elements[index] == nil
            }

            return elements
                .compactMap { $0 }
                .min { $0.range.lowerBound < $1.range.lowerBound }
        }
    }

    private static func nextHTMLTableInlineElement(
        in html: Substring,
        tagName: String
    ) -> HTMLTableInlineElement? {
        var searchStart = html.startIndex
        let openingPrefix = "<\(tagName)"

        while searchStart < html.endIndex,
              let openRange = html[searchStart...].range(of: openingPrefix, options: .caseInsensitive) {
            let nameEnd = html.index(openRange.lowerBound, offsetBy: openingPrefix.count)
            guard htmlTableIsTagBoundary(at: nameEnd, in: html),
                  let openTagEnd = htmlTableOpeningTagCloseIndex(in: html, startingAt: nameEnd) else {
                searchStart = openRange.upperBound
                continue
            }

            let contentStart = html.index(after: openTagEnd)
            guard let closeRange = matchingCloseHTMLTableTagRange(
                in: html,
                bodyStart: contentStart,
                tagName: tagName
            ) else {
                guard html[contentStart...].range(of: "</\(tagName)", options: .caseInsensitive) != nil else {
                    return nil
                }
                searchStart = openRange.upperBound
                continue
            }

            return HTMLTableInlineElement(
                tagName: tagName,
                range: openRange.lowerBound..<closeRange.upperBound,
                openingTagRange: openRange.lowerBound..<contentStart,
                bodyRange: contentStart..<closeRange.lowerBound
            )
        }

        return nil
    }

    private static func htmlTableInlineText(
        from element: HTMLTableInlineElement,
        in html: Substring
    ) -> AttributedString {
        let attrs = docmostInlineHTMLAttributes(from: String(html[element.openingTagRange]))
        let body = html[element.bodyRange]
        if element.tagName == "span", let atom = htmlTableInlineAtom(attrs: attrs, body: String(body)) {
            return atom
        }

        var text = htmlTableInlineText(from: body)
        applyHTMLTableInlineMarks(tagName: element.tagName, attrs: attrs, to: &text)
        return text
    }

    private static func htmlTableInlineAtom(attrs: [String: String], body: String) -> AttributedString? {
        var atom = AttributedString("")
        switch attrs["data-type"]?.lowercased() {
        case "mention":
            appendMention(mention(from: attrs, fallbackHTMLText: body), to: &atom)
        case "status":
            appendStatus(statusBadge(from: attrs, fallbackHTMLText: body), to: &atom)
        case "mathinline":
            appendInlineMath(unescapedInlineHTMLText(body), to: &atom)
        default:
            return nil
        }
        return atom
    }

    private static func applyHTMLTableInlineMarks(
        tagName: String,
        attrs: [String: String],
        to text: inout AttributedString
    ) {
        switch tagName {
        case "strong", "b":
            NativeEditorDocument.apply([.bold], to: &text)
        case "em", "i":
            NativeEditorDocument.apply([.italic], to: &text)
        case "code":
            NativeEditorDocument.apply([.code], to: &text)
        case "s", "strike", "del":
            NativeEditorDocument.apply([.strikethrough], to: &text)
        case "u":
            NativeEditorDocument.apply([.underline], to: &text)
        case "sup":
            NativeEditorDocument.apply([.superscript], to: &text)
        case "sub":
            NativeEditorDocument.apply([.subscript], to: &text)
        case "mark":
            applyHighlight(
                color: highlightColor(from: attrs),
                colorName: highlightColorName(from: attrs),
                to: &text
            )
        case "a":
            docmostAnchorLink(from: attrs).map { applyLink($0, to: &text) }
        default:
            textColor(from: attrs).map { applyTextColor($0, to: &text) }
            docmostCommentMark(from: attrs).map { applyComment($0, to: &text) }
        }
    }

    private static func htmlTableIsTagBoundary(at index: String.Index, in html: Substring) -> Bool {
        index == html.endIndex || html[index].isWhitespace || html[index] == ">" || html[index] == "/"
    }

    private static func matchingCloseHTMLTableTagRange(
        in html: Substring,
        bodyStart: String.Index,
        tagName: String
    ) -> Range<String.Index>? {
        var depth = 1
        var searchStart = bodyStart

        while searchStart < html.endIndex,
              let tagStart = html[searchStart...].firstIndex(of: "<") {
            var nameStart = html.index(after: tagStart)
            guard nameStart < html.endIndex else { return nil }

            let isClosingTag = html[nameStart] == "/"
            if isClosingTag {
                nameStart = html.index(after: nameStart)
            }
            guard nameStart < html.endIndex else { return nil }

            let nameEnd = htmlTableTagNameEnd(in: html, startingAt: nameStart)
            let name = String(html[nameStart..<nameEnd])
            guard htmlTableTagNameMatches(name, tagName),
                  htmlTableIsTagBoundary(at: nameEnd, in: html),
                  let closeIndex = htmlTableOpeningTagCloseIndex(in: html, startingAt: nameEnd) else {
                searchStart = html.index(after: tagStart)
                continue
            }

            searchStart = html.index(after: closeIndex)
            if isClosingTag {
                depth -= 1
                if depth == 0 {
                    return tagStart..<searchStart
                }
            } else if htmlTableIsSelfClosingTag(in: html, closeIndex: closeIndex) == false {
                depth += 1
            }
        }

        return nil
    }

    private static func htmlTableTagNameEnd(in html: Substring, startingAt index: String.Index) -> String.Index {
        var currentIndex = index
        while currentIndex < html.endIndex,
              html[currentIndex].isHTMLTableInlineTagNameCharacter {
            currentIndex = html.index(after: currentIndex)
        }

        return currentIndex
    }

    private static func htmlTableTagNameMatches(_ name: String, _ tagName: String) -> Bool {
        name.compare(tagName, options: .caseInsensitive) == .orderedSame
    }

    private static func htmlTableOpeningTagCloseIndex(
        in html: Substring,
        startingAt index: String.Index
    ) -> String.Index? {
        var currentIndex = index
        var quote: Character?

        while currentIndex < html.endIndex {
            let character = html[currentIndex]
            if let activeQuote = quote {
                if character == activeQuote {
                    quote = nil
                }
            } else if character == "\"" || character == "'" {
                quote = character
            } else if character == ">" {
                return currentIndex
            }

            currentIndex = html.index(after: currentIndex)
        }

        return nil
    }

    private static func htmlTableIsSelfClosingTag(in html: Substring, closeIndex: String.Index) -> Bool {
        guard closeIndex > html.startIndex else { return false }

        var currentIndex = html.index(before: closeIndex)
        while currentIndex > html.startIndex, html[currentIndex].isWhitespace {
            currentIndex = html.index(before: currentIndex)
        }

        return html[currentIndex] == "/"
    }

    private static func appendHTMLTablePlainText(_ html: String, to output: inout AttributedString) {
        guard html.isEmpty == false else { return }
        guard html.utf8.contains(UInt8(ascii: "<")) else {
            output += AttributedString(unescapedInlineHTMLText(html))
            return
        }

        let withoutTags = htmlTableInlineRegexReplacing(pattern: #"<[^>]+>"#, in: html, with: "")
        output += AttributedString(unescapedInlineHTMLText(withoutTags))
    }

    private static func htmlTableInlineRegexReplacing(
        pattern: String,
        in text: String,
        with replacement: String
    ) -> String {
        guard let expression = try? NSRegularExpression(
            pattern: pattern,
            options: [.caseInsensitive, .dotMatchesLineSeparators]
        ) else {
            return text
        }

        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return expression.stringByReplacingMatches(in: text, range: range, withTemplate: replacement)
    }
}

private extension Character {
    var isHTMLTableInlineTagNameCharacter: Bool {
        isLetter || isNumber || self == "-"
    }
}
