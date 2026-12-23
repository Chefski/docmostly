import Foundation
import SwiftUI

extension NativeEditorMarkdownParser {
    static func inlineMarkdownInputRuleText(from text: String) -> AttributedString? {
        if let inlineMathText = inlineMathInputRuleText(from: text) {
            return inlineMathText
        }

        let attributedText = attributedInlineMarkdown(
            from: text,
            autolinksBareWebURLs: text.last?.isWhitespace == true
        )
        guard inlineMarkdownInputRuleChanged(attributedText, from: text) else { return nil }
        return attributedText
    }

    static func attributedInlineMarkdown(
        from markdown: String,
        autolinksBareWebURLs: Bool = true
    ) -> AttributedString {
        var output = AttributedString("")
        var remaining = markdown[...]
        var scanner = InlineMarkdownScanner(autolinksBareWebURLs: autolinksBareWebURLs)

        while let match = scanner.nextMatch(in: remaining) {
            output += AttributedString(unescapedMarkdownPlainText(String(remaining[..<match.range.lowerBound])))
            output += match.makeText()
            remaining = remaining[match.range.upperBound...]
        }

        output += AttributedString(unescapedMarkdownPlainText(String(remaining)))
        return output
    }

    static func inlineRunMarkdown(from run: AttributedString.Runs.Run, text: String) -> String {
        var output = escapedMarkdownPlainText(text)
        let intent = run.inlinePresentationIntent ?? []

        if intent.contains(.code) {
            output = codeMarkdown(from: text)
        } else {
            if intent.contains(.stronglyEmphasized) {
                output = "**\(output)**"
            }

            if intent.contains(.emphasized) {
                output = "*\(output)*"
            }

            if intent.contains(.strikethrough) {
                output = "~~\(output)~~"
            }
        }

        if let href = run[NativeEditorLinkAttribute.self]?.href ?? run.link?.absoluteString {
            output = "[\(output)](\(href))"
        }

        return output
    }

    static func scriptUnderlineMarkdown(
        from run: AttributedString.Runs.Run,
        body: String
    ) -> String {
        var output = body

        if let baselineOffset = run.baselineOffset, baselineOffset != 0 {
            let tagName = baselineOffset > 0 ? "sup" : "sub"
            output = "<\(tagName)>\(output)</\(tagName)>"
        }

        if run.underlineStyle != nil {
            output = "<u>\(output)</u>"
        }

        return output
    }

    private static func codeMarkdown(from text: String) -> String {
        let delimiter = String(repeating: "`", count: longestBacktickRunLength(in: text) + 1)
        return "\(delimiter)\(text)\(delimiter)"
    }

    private static func longestBacktickRunLength(in text: String) -> Int {
        var longestRunLength = 0
        var currentRunLength = 0

        for character in text {
            if character == "`" {
                currentRunLength += 1
                longestRunLength = max(longestRunLength, currentRunLength)
            } else {
                currentRunLength = 0
            }
        }

        return longestRunLength
    }

    private static func inlineMarkdownInputRuleChanged(
        _ attributedText: AttributedString,
        from text: String
    ) -> Bool {
        if String(attributedText.characters) != text {
            return true
        }

        return attributedText.runs.contains { run in
            run[NativeEditorLinkAttribute.self] != nil || run.link != nil
        }
    }

    static func closingMarkdownLinkDestinationIndex(
        in markdown: Substring,
        startingAt destinationStartIndex: String.Index
    ) -> String.Index? {
        var scanner = MarkdownLinkDestinationScanner(
            markdown: markdown,
            destinationStartIndex: destinationStartIndex
        )
        return scanner.closingIndex()
    }
}

private struct MarkdownLinkDestinationScanner {
    var markdown: Substring
    var index: String.Index
    var nestedParenthesisCount = 0
    var quoteDelimiter: Character?
    var isInsideAngleDestination = false
    var hasReadNonWhitespaceDestinationCharacter = false

    init(markdown: Substring, destinationStartIndex: String.Index) {
        self.markdown = markdown
        index = destinationStartIndex
    }

    mutating func closingIndex() -> String.Index? {
        while index < markdown.endIndex {
            let character = markdown[index]
            defer { index = markdown.index(after: index) }

            if consumesEscapedCharacter(character) || consumesQuotedCharacter(character) ||
                consumesAngleDestinationCharacter(character) || consumesOpeningAngleDestination(character) ||
                consumesTitleQuote(character) {
                continue
            }

            if let closingIndex = consumeParenthesis(character) {
                return closingIndex
            }

            markDestinationCharacter(character)
        }

        return nil
    }

    mutating private func consumesEscapedCharacter(_ character: Character) -> Bool {
        guard isEscapedCharacter(at: index) else { return false }
        markDestinationCharacter(character)
        return true
    }

    mutating private func consumesQuotedCharacter(_ character: Character) -> Bool {
        guard let delimiter = quoteDelimiter else { return false }
        if character == delimiter {
            quoteDelimiter = nil
        }
        return true
    }

    mutating private func consumesAngleDestinationCharacter(_ character: Character) -> Bool {
        guard isInsideAngleDestination else { return false }
        if character == ">" {
            isInsideAngleDestination = false
        }
        return true
    }

    mutating private func consumesOpeningAngleDestination(_ character: Character) -> Bool {
        guard character == "<", hasReadNonWhitespaceDestinationCharacter == false else { return false }
        isInsideAngleDestination = true
        hasReadNonWhitespaceDestinationCharacter = true
        return true
    }

    mutating private func consumesTitleQuote(_ character: Character) -> Bool {
        guard isMarkdownLinkTitleQuote(character) else { return false }
        quoteDelimiter = character
        return true
    }

    mutating private func consumeParenthesis(_ character: Character) -> String.Index? {
        switch character {
        case "(":
            nestedParenthesisCount += 1
            return nil
        case ")":
            guard nestedParenthesisCount > 0 else { return index }
            nestedParenthesisCount -= 1
            return nil
        default:
            return nil
        }
    }

    mutating private func markDestinationCharacter(_ character: Character) {
        if character.isWhitespace == false {
            hasReadNonWhitespaceDestinationCharacter = true
        }
    }

    private func isMarkdownLinkTitleQuote(_ character: Character) -> Bool {
        guard character == "\"" || character == "'",
              index > markdown.startIndex else {
            return false
        }

        return markdown[markdown.index(before: index)].isWhitespace
    }

    private func isEscapedCharacter(at index: String.Index) -> Bool {
        var backslashCount = 0
        var currentIndex = index

        while currentIndex > markdown.startIndex {
            let previousIndex = markdown.index(before: currentIndex)
            guard markdown[previousIndex] == "\\" else { break }

            backslashCount += 1
            currentIndex = previousIndex
        }

        return backslashCount.isMultiple(of: 2) == false
    }
}
