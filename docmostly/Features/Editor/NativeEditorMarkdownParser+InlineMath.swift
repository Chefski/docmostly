import Foundation
import SwiftUI

extension NativeEditorMarkdownParser {
    static func inlineText(from markdown: String) -> AttributedString {
        var result = AttributedString("")
        var remaining = markdown[...]
        var searchStart = markdown.startIndex
        var codeSpans = MarkdownCodeSpans(in: remaining, startingAt: remaining.startIndex)

        while let delimiter = nextInlineMathDelimiter(in: markdown[searchStart...], codeSpans: &codeSpans) {
            let contentStart = delimiter.range.upperBound
            guard let closeRange = closingInlineMathDelimiter(delimiter.value, in: markdown[contentStart...]),
                  isValidInlineMathDelimiter(
                      delimiter.value,
                      openingRange: delimiter.range,
                      closingRange: closeRange,
                      in: remaining
                  ) else {
                // An ordinary dollar sign. The text around it stays together, so emphasis can span it.
                searchStart = contentStart
                continue
            }

            appendMarkdownText(
                String(remaining[..<delimiter.range.lowerBound]),
                to: &result,
                usesFoundationMarkdownParser: false
            )
            let mathText = String(markdown[contentStart..<closeRange.lowerBound])
            appendInlineMath(mathText.replacing("\\$", with: "$"), to: &result)
            remaining = remaining[closeRange.upperBound...]
            searchStart = remaining.startIndex
        }

        appendMarkdownText(
            String(remaining),
            to: &result,
            usesFoundationMarkdownParser: shouldUseFoundationMarkdownParser(for: markdown, after: result)
        )
        return result
    }

    static func inlineMathInputRuleText(from text: String) -> AttributedString? {
        guard let shortcut = trailingInlineMathShortcut(in: text) else { return nil }

        var result = AttributedString(String(text[..<shortcut.openingRange.lowerBound]))
        appendInlineMath(shortcut.text, to: &result)
        return result
    }

    private static func shouldUseFoundationMarkdownParser(
        for markdown: String,
        after result: AttributedString
    ) -> Bool {
        let trimmedMarkdown = markdown.trimmingCharacters(in: .whitespacesAndNewlines)
        return result.characters.isEmpty &&
            trimmedMarkdown.hasPrefix("<") == false &&
            needsNativeInlineParser(markdown) == false
    }

    static func needsNativeInlineParser(_ markdown: String) -> Bool {
        markdown.contains("\\[") || markdown.contains("`")
    }

    static func appendInlineMath(_ text: String, to result: inout AttributedString) {
        let math = NativeEditorMathInline(text: text)
        var segment = AttributedString(text)
        segment[NativeEditorMathInlineAttribute.self] = math
        segment.inlinePresentationIntent = .code
        result += segment
    }

    private static func trailingInlineMathShortcut(
        in text: String
    ) -> (openingRange: Range<String.Index>, text: String)? {
        guard text.hasSuffix("$$") else { return nil }

        let closingStart = text.index(text.endIndex, offsetBy: -2)
        guard
            let openingRange = text.range(
                of: "$$",
                options: .backwards,
                range: text.startIndex..<closingStart
            )
        else {
            return nil
        }

        let mathText = String(text[openingRange.upperBound..<closingStart])
        guard mathText.isEmpty == false, mathText.contains("$") == false else { return nil }

        if openingRange.lowerBound > text.startIndex {
            let previousIndex = text.index(before: openingRange.lowerBound)
            guard text[previousIndex].isWhitespace else { return nil }
        }

        return (openingRange, mathText)
    }

    private static func isValidInlineMathDelimiter(
        _ delimiter: String,
        openingRange: Range<String.Index>,
        closingRange: Range<String.Index>,
        in markdown: Substring
    ) -> Bool {
        let content = markdown[openingRange.upperBound..<closingRange.lowerBound]
        guard let firstContentCharacter = content.first,
              firstContentCharacter.isWhitespace == false,
              let lastContentCharacter = content.last,
              lastContentCharacter.isWhitespace == false else {
            return false
        }

        if openingRange.lowerBound > markdown.startIndex {
            let previousIndex = markdown.index(before: openingRange.lowerBound)
            guard markdown[previousIndex] == " " else { return false }
        }

        if delimiter == "$", closingRange.upperBound < markdown.endIndex {
            return markdown[closingRange.upperBound].isNumber == false
        }

        return true
    }

    private static func closingInlineMathDelimiter(_ delimiter: String, in text: Substring) -> Range<String.Index>? {
        var searchStart = text.startIndex
        while let range = text[searchStart...].range(of: delimiter) {
            guard isEscapedMarkdownCharacter(at: range.lowerBound, in: text) else { return range }
            searchStart = text.index(after: range.lowerBound)
        }
        return nil
    }

    private static func nextInlineMathDelimiter(
        in markdown: Substring,
        codeSpans: inout MarkdownCodeSpans
    ) -> (range: Range<String.Index>, value: String)? {
        var searchStart = markdown.startIndex

        while searchStart < markdown.endIndex,
              let dollarIndex = markdown[searchStart...].firstIndex(of: "$") {
            let singleDollarRange = dollarIndex..<markdown.index(after: dollarIndex)
            guard codeSpans.contains(dollarIndex) == false,
                  isEscapedMarkdownCharacter(at: dollarIndex, in: markdown) == false else {
                searchStart = singleDollarRange.upperBound
                continue
            }

            let nextIndex = markdown.index(after: dollarIndex)
            if nextIndex < markdown.endIndex, markdown[nextIndex] == "$" {
                return (dollarIndex..<markdown.index(after: nextIndex), "$$")
            }

            return (singleDollarRange, "$")
        }

        return nil
    }
}
