import Foundation
import SwiftUI

extension NativeEditorMarkdownParser {
    struct DocmostScriptUnderlineHTML {
        var range: Range<String.Index>
        var mark: NativeEditorTextMark
        var bodyRange: Range<String.Index>
    }

    /// Finds the formatting tags from left to right, keeping the ones that are still ahead.
    struct DocmostScriptUnderlineScanner {
        private static let tagNames = ["u", "sup", "sub", "strong", "b", "em", "i", "s", "strike", "del"]
        private var results = [ScriptUnderlineSearchResult?](repeating: nil, count: tagNames.count)

        mutating func nextMatch(in remaining: Substring) -> DocmostScriptUnderlineHTML? {
            for (index, tagName) in Self.tagNames.enumerated() {
                if let result = results[index], result.openingStart >= remaining.startIndex { continue }
                results[index] = scriptUnderlineSearch(in: remaining, tagName: tagName)
            }

            return results
                .compactMap { $0?.match }
                .min { lhs, rhs in lhs.range.lowerBound < rhs.range.lowerBound }
        }
    }

    private struct ScriptUnderlineSearchResult {
        /// Where the tag that decided the result starts, or the end of the text when there is none left.
        var openingStart: String.Index
        var match: DocmostScriptUnderlineHTML?
    }

    static func appendScriptUnderline(
        _ htmlMark: DocmostScriptUnderlineHTML,
        in markdown: Substring,
        to result: inout AttributedString
    ) {
        var body = AttributedString("")
        appendMarkdownText(
            String(markdown[htmlMark.bodyRange]),
            to: &body,
            usesFoundationMarkdownParser: false
        )
        applyInlineMark(htmlMark.mark, to: &body)
        result += body
    }

    private static func scriptUnderlineSearch(
        in markdown: Substring,
        tagName: String
    ) -> ScriptUnderlineSearchResult {
        var searchStart = markdown.startIndex
        var codeSpans = MarkdownCodeSpans(in: markdown, startingAt: markdown.startIndex)

        while searchStart < markdown.endIndex,
              let openingRange = nextOpeningScriptUnderlineTag(
                in: markdown,
                tagName: tagName,
                startingAt: searchStart
              ) {
            guard codeSpans.isLiteral(at: openingRange.lowerBound) == false else {
                searchStart = openingRange.upperBound
                continue
            }

            var result = ScriptUnderlineSearchResult(openingStart: openingRange.lowerBound)
            if let closeRange = matchingClosingScriptUnderlineTag(
                in: markdown,
                tagName: tagName,
                startingAt: openingRange.upperBound,
                codeSpans: &codeSpans
            ) {
                result.match = DocmostScriptUnderlineHTML(
                    range: openingRange.lowerBound..<closeRange.upperBound,
                    mark: scriptUnderlineMark(for: tagName),
                    bodyRange: openingRange.upperBound..<closeRange.lowerBound
                )
            }
            return result
        }

        return ScriptUnderlineSearchResult(openingStart: markdown.endIndex)
    }

    private static func nextOpeningScriptUnderlineTag(
        in markdown: Substring,
        tagName: String,
        startingAt searchStart: String.Index
    ) -> Range<String.Index>? {
        var currentSearchStart = searchStart

        while currentSearchStart < markdown.endIndex,
              let openIndex = markdown[currentSearchStart...].firstIndex(of: "<") {
            let nameStart = markdown.index(after: openIndex)
            guard nameStart < markdown.endIndex, markdown[nameStart] != "/" else {
                currentSearchStart = nameStart
                continue
            }

            let nameEnd = scriptUnderlineTagNameEnd(in: markdown, startingAt: nameStart)
            let name = String(markdown[nameStart..<nameEnd])
            guard name.compare(tagName, options: .caseInsensitive) == .orderedSame,
                  isScriptUnderlineTagBoundary(at: nameEnd, in: markdown),
                  let tagEnd = scriptUnderlineOpeningTagEnd(in: markdown, startingAt: nameEnd) else {
                currentSearchStart = nameEnd
                continue
            }

            return openIndex..<markdown.index(after: tagEnd)
        }

        return nil
    }

    private static func matchingClosingScriptUnderlineTag(
        in markdown: Substring,
        tagName: String,
        startingAt bodyStart: String.Index,
        codeSpans: inout MarkdownCodeSpans
    ) -> Range<String.Index>? {
        let closingTag = "</\(tagName)>"
        var searchStart = bodyStart

        while searchStart < markdown.endIndex,
              let closeRange = markdown[searchStart...].range(of: closingTag, options: .caseInsensitive) {
            guard codeSpans.isLiteral(at: closeRange.lowerBound) == false else {
                searchStart = closeRange.upperBound
                continue
            }

            return closeRange
        }

        return nil
    }

    private static func scriptUnderlineMark(for tagName: String) -> NativeEditorTextMark {
        switch tagName {
        case "sup":
            .superscript
        case "sub":
            .subscript
        case "strong", "b":
            .bold
        case "em", "i":
            .italic
        case "s", "strike", "del":
            .strikethrough
        default:
            .underline
        }
    }

    private static func scriptUnderlineTagNameEnd(
        in markdown: Substring,
        startingAt index: String.Index
    ) -> String.Index {
        var currentIndex = index
        while currentIndex < markdown.endIndex, markdown[currentIndex].isLetter {
            currentIndex = markdown.index(after: currentIndex)
        }
        return currentIndex
    }

    private static func isScriptUnderlineTagBoundary(at index: String.Index, in markdown: Substring) -> Bool {
        index == markdown.endIndex || markdown[index].isWhitespace || markdown[index] == ">" || markdown[index] == "/"
    }

    private static func scriptUnderlineOpeningTagEnd(
        in markdown: Substring,
        startingAt index: String.Index
    ) -> String.Index? {
        var currentIndex = index
        var quote: Character?

        while currentIndex < markdown.endIndex {
            let character = markdown[currentIndex]
            if let activeQuote = quote {
                if character == activeQuote {
                    quote = nil
                }
            } else if character == "\"" || character == "'" {
                quote = character
            } else if character == ">" {
                return currentIndex
            }

            currentIndex = markdown.index(after: currentIndex)
        }

        return nil
    }
}
