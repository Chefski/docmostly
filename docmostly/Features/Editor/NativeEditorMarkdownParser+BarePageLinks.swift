import Foundation

extension NativeEditorMarkdownParser {
    static func nextBareDocmostPageLink(in markdown: Substring) -> DocmostMarkdownLink? {
        var searchStart = markdown.startIndex
        var codeSpans = MarkdownCodeSpans(in: markdown, startingAt: markdown.startIndex)

        while searchStart < markdown.endIndex,
              let tokenRange = nextMarkdownTokenRange(in: markdown, startingAt: searchStart) {
            let candidateRange = trimmedBareLinkRange(tokenRange, in: markdown)
            if candidateRange.isEmpty == false,
               mayContainDocmostPagePath(markdown[candidateRange]),
               codeSpans.contains(candidateRange.lowerBound) == false {
                let candidate = String(markdown[candidateRange])
                if let pageLink = docmostPageLink(from: candidate) {
                    return DocmostMarkdownLink(
                        range: candidateRange,
                        label: pageLink.label,
                        pageLink: pageLink
                    )
                }
            }

            searchStart = tokenRange.upperBound
        }

        return nil
    }

    /// Cheaply rules out ordinary words. A page route has a `p` path component followed by a slug, and only
    /// percent-encoding can hide it.
    private static func mayContainDocmostPagePath(_ candidate: Substring) -> Bool {
        var previousByte: UInt8?
        for byte in candidate.utf8 {
            if byte == UInt8(ascii: "%") || (byte == UInt8(ascii: "/") && previousByte == UInt8(ascii: "p")) {
                return true
            }
            previousByte = byte
        }
        return false
    }

    private static func nextMarkdownTokenRange(
        in markdown: Substring,
        startingAt searchStart: String.Index
    ) -> Range<String.Index>? {
        var tokenStart = searchStart

        while tokenStart < markdown.endIndex, markdown[tokenStart].isWhitespace {
            tokenStart = markdown.index(after: tokenStart)
        }

        guard tokenStart < markdown.endIndex else { return nil }

        var tokenEnd = tokenStart
        while tokenEnd < markdown.endIndex, markdown[tokenEnd].isWhitespace == false {
            tokenEnd = markdown.index(after: tokenEnd)
        }

        return tokenStart..<tokenEnd
    }

    private static func trimmedBareLinkRange(
        _ range: Range<String.Index>,
        in markdown: Substring
    ) -> Range<String.Index> {
        var lowerBound = range.lowerBound
        var upperBound = range.upperBound

        while lowerBound < upperBound,
              markdown[lowerBound].isBareLinkBoundaryPunctuation {
            lowerBound = markdown.index(after: lowerBound)
        }

        while lowerBound < upperBound {
            let previousIndex = markdown.index(before: upperBound)
            guard markdown[previousIndex].isBareLinkBoundaryPunctuation else { break }
            upperBound = previousIndex
        }

        return lowerBound..<upperBound
    }
}

private extension Character {
    var isBareLinkBoundaryPunctuation: Bool {
        switch self {
        case "(", ")", "[", "]", "<", ">", ",", ".", ";", ":", "\"", "'":
            true
        default:
            false
        }
    }
}
