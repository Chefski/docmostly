import Foundation
import SwiftUI

extension NativeEditorMarkdownParser {
    /// The first bare web URL that starts before `limit`.
    static func bareWebURLInlineMarkdownMatch(
        in markdown: Substring,
        before limit: String.Index
    ) -> InlineMarkdownMatch? {
        var searchStart = markdown.startIndex
        var isAfterBoundary = true

        while searchStart < limit {
            let character = markdown[searchStart]
            defer {
                isAfterBoundary = isBareWebURLBoundary(character)
                searchStart = markdown.index(after: searchStart)
            }

            guard isAfterBoundary, startsLikeBareWebURL(searchStart, in: markdown) else {
                continue
            }

            let rawEnd = bareWebURLCandidateEnd(in: markdown, startingAt: searchStart)
            let urlEnd = trimmingBareWebURLTrailingPunctuation(
                in: markdown,
                range: searchStart..<rawEnd
            )
            guard urlEnd > searchStart else {
                continue
            }

            let visibleHref = String(markdown[searchStart..<urlEnd])
            guard let link = NativeEditorDocument.normalizedSafeWebLink(from: visibleHref) else {
                continue
            }

            return InlineMarkdownMatch(range: searchStart..<urlEnd, priority: 5) {
                var text = AttributedString(visibleHref)
                NativeEditorDocument.applyLinkMark(href: link.href, isInternal: false, to: &text)
                return text
            }
        }

        return nil
    }

    /// Cheaply rules out ordinary words. Every accepted link starts with a scheme or a domain label, and both are
    /// letters, numbers and hyphens followed by `:` or `.`.
    private static func startsLikeBareWebURL(_ start: String.Index, in markdown: Substring) -> Bool {
        guard markdown[start].isLetter || markdown[start].isNumber else { return false }

        var index = start
        while index < markdown.endIndex {
            let character = markdown[index]
            guard character.isLetter || character.isNumber || character == "-" else {
                let scalar = character.unicodeScalars.first
                return scalar == "." || scalar == ":"
            }
            index = markdown.index(after: index)
        }

        return false
    }

    private static func isBareWebURLBoundary(_ character: Character) -> Bool {
        character.isWhitespace || "([{\"'<".contains(character)
    }

    private static func bareWebURLCandidateEnd(
        in markdown: Substring,
        startingAt urlStart: String.Index
    ) -> String.Index {
        var urlEnd = urlStart
        while urlEnd < markdown.endIndex, isBareWebURLCharacter(markdown[urlEnd]) {
            urlEnd = markdown.index(after: urlEnd)
        }

        return urlEnd
    }

    private static func isBareWebURLCharacter(_ character: Character) -> Bool {
        if character.isWhitespace {
            return false
        }

        return "<>\"".contains(character) == false
    }

    private static func trimmingBareWebURLTrailingPunctuation(
        in markdown: Substring,
        range: Range<String.Index>
    ) -> String.Index {
        var endIndex = range.upperBound

        while endIndex > range.lowerBound {
            let lastIndex = markdown.index(before: endIndex)
            let lastCharacter = markdown[lastIndex]

            if ".,;:!?".contains(lastCharacter) ||
                hasUnbalancedTrailingDelimiter(lastCharacter, in: markdown, range: range.lowerBound..<endIndex) {
                endIndex = lastIndex
            } else {
                break
            }
        }

        return endIndex
    }

    private static func hasUnbalancedTrailingDelimiter(
        _ character: Character,
        in markdown: Substring,
        range: Range<String.Index>
    ) -> Bool {
        let delimiterPair: (opening: Character, closing: Character)? = switch character {
        case ")":
            ("(", ")")
        case "]":
            ("[", "]")
        case "}":
            ("{", "}")
        default:
            nil
        }

        guard let delimiterPair else { return false }

        let slice = markdown[range]
        let openingCount = slice.filter { $0 == delimiterPair.opening }.count
        let closingCount = slice.filter { $0 == delimiterPair.closing }.count
        return closingCount > openingCount
    }
}
