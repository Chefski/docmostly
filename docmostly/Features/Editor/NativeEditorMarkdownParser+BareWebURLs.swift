import Foundation
import SwiftUI

extension NativeEditorMarkdownParser {
    /// The first bare web URL that starts before `limit`. Without `allowsBareDomains` it needs a scheme or `www.`, so
    /// file names such as `config.yaml` stay text.
    static func bareWebURLInlineMarkdownMatch(
        in markdown: Substring,
        before limit: String.Index,
        allowsBareDomains: Bool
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
            guard let link = NativeEditorDocument.normalizedSafeWebLink(from: visibleHref),
                  allowsBareDomains || link.href == visibleHref || visibleHref.lowercased().hasPrefix("www.") else {
                continue
            }

            return InlineMarkdownMatch(range: searchStart..<urlEnd) {
                var text = AttributedString(visibleHref)
                NativeEditorDocument.applyLinkMark(href: link.href, isInternal: false, to: &text)
                return text
            }
        }

        return nil
    }

    /// Cheaply rules out text that `normalizedSafeWebLink` would reject: only a known scheme, or a host with a dot that
    /// ends the text or is followed by a path, query, fragment or trailing punctuation, can be a link.
    private static func startsLikeBareWebURL(_ start: String.Index, in markdown: Substring) -> Bool {
        guard markdown[start].isLetter || markdown[start].isNumber else { return false }

        var hasDot = false
        var index = start
        while index < markdown.endIndex {
            let character = markdown[index]
            if character == "." {
                hasDot = true
            } else if hasDot == false, character.unicodeScalars.first == ":" {
                return ["http", "https", "mailto"].contains(markdown[start..<index].lowercased())
            } else if "/?#".contains(character) {
                return hasDot
            } else if character.isLetter == false, character.isNumber == false, character != "-" {
                let nextCharacter = markdown[index...].first { isBareWebURLTrailingPunctuation($0) == false }
                return hasDot && nextCharacter.map(isBareWebURLCharacter) != true
            }
            index = markdown.index(after: index)
        }

        return hasDot
    }

    private static func isBareWebURLTrailingPunctuation(_ character: Character) -> Bool {
        ".,;:!?)]}".contains(character)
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
