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
        autolinksBareWebURLs: Bool = true,
        autolinksBareDomains: Bool = true
    ) -> AttributedString {
        var scanner = InlineMarkdownScanner(
            markdown[...],
            autolinksBareWebURLs: autolinksBareWebURLs,
            autolinksBareDomains: autolinksBareDomains
        )
        return scanner.attributedText()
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
