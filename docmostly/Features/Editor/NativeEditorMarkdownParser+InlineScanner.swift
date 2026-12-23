import Foundation
import SwiftUI

extension NativeEditorMarkdownParser {
    struct InlineMarkdownMatch {
        var range: Range<String.Index>
        var priority: Int
        /// Styles the matched text. Only the match that wins pays for this.
        var makeText: () -> AttributedString

        func precedes(_ other: InlineMarkdownMatch) -> Bool {
            if range.lowerBound == other.range.lowerBound {
                return priority < other.priority
            }

            return range.lowerBound < other.range.lowerBound
        }
    }

    /// Finds the inline Markdown spans of one text from left to right.
    ///
    /// Every matcher decides its result from the first opener it finds, so that result stays valid until the opener has
    /// been consumed. Keeping it avoids searching the rest of the text again for each span.
    struct InlineMarkdownScanner {
        private let autolinksBareWebURLs: Bool
        private var results = [InlineMarkdownSearchResult?](repeating: nil, count: inlineMarkdownSearches.count)

        init(autolinksBareWebURLs: Bool) {
            self.autolinksBareWebURLs = autolinksBareWebURLs
        }

        mutating func nextMatch(in remaining: Substring) -> InlineMarkdownMatch? {
            var firstMatch: InlineMarkdownMatch?

            for index in results.indices {
                guard let match = result(at: index, in: remaining).match else { continue }
                if firstMatch.map(match.precedes) ?? true {
                    firstMatch = match
                }
            }

            guard autolinksBareWebURLs else { return firstMatch }
            let bareWebURLMatch = bareWebURLInlineMarkdownMatch(
                in: remaining,
                before: firstMatch?.range.lowerBound ?? remaining.endIndex
            )
            return bareWebURLMatch ?? firstMatch
        }

        private mutating func result(at index: Int, in remaining: Substring) -> InlineMarkdownSearchResult {
            if let result = results[index], result.openerStart >= remaining.startIndex {
                return result
            }

            let result = inlineMarkdownSearches[index](remaining)
            results[index] = result
            return result
        }
    }

    private struct InlineMarkdownSearchResult {
        /// The first opener considered, or the end of the text when there is none left.
        var openerStart: String.Index
        var match: InlineMarkdownMatch?
    }

    private static let inlineMarkdownSearches: [@MainActor (Substring) -> InlineMarkdownSearchResult] = [
        codeInlineMarkdownSearch,
        linkedInlineMarkdownSearch,
        { delimitedInlineMarkdownSearch(in: $0, delimiter: "**", intent: .stronglyEmphasized, priority: 2) },
        { delimitedInlineMarkdownSearch(in: $0, delimiter: "__", intent: .stronglyEmphasized, priority: 2) },
        { delimitedInlineMarkdownSearch(in: $0, delimiter: "~~", intent: .strikethrough, priority: 3) },
        { delimitedInlineMarkdownSearch(in: $0, delimiter: "*", intent: .emphasized, priority: 4) },
        { delimitedInlineMarkdownSearch(in: $0, delimiter: "_", intent: .emphasized, priority: 4) }
    ]

    private static func codeInlineMarkdownSearch(in markdown: Substring) -> InlineMarkdownSearchResult {
        guard let openingRun = nextBacktickRun(in: markdown, startingAt: markdown.startIndex) else {
            return InlineMarkdownSearchResult(openerStart: markdown.endIndex)
        }

        var result = InlineMarkdownSearchResult(openerStart: openingRun.lowerBound)
        guard let closingRun = nextMatchingBacktickRun(in: markdown, after: openingRun) else { return result }

        result.match = InlineMarkdownMatch(range: openingRun.lowerBound..<closingRun.upperBound, priority: 0) {
            var text = AttributedString(String(markdown[openingRun.upperBound..<closingRun.lowerBound]))
            text.inlinePresentationIntent = .code
            return text
        }
        return result
    }

    private static func nextMatchingBacktickRun(
        in markdown: Substring,
        after openingRun: Range<String.Index>
    ) -> Range<String.Index>? {
        let openingLength = markdown.distance(from: openingRun.lowerBound, to: openingRun.upperBound)
        var searchStart = openingRun.upperBound

        while let run = nextBacktickRun(in: markdown, startingAt: searchStart) {
            if markdown.distance(from: run.lowerBound, to: run.upperBound) == openingLength {
                return run
            }

            searchStart = run.upperBound
        }

        return nil
    }

    private static func nextBacktickRun(
        in markdown: Substring,
        startingAt searchStart: String.Index
    ) -> Range<String.Index>? {
        guard searchStart < markdown.endIndex else { return nil }
        var runStart = searchStart
        while runStart < markdown.endIndex {
            if markdown[runStart] == "`", isEscapedMarkdownCharacter(at: runStart, in: markdown) == false {
                break
            }
            runStart = markdown.index(after: runStart)
        }
        guard runStart < markdown.endIndex else { return nil }

        var runEnd = runStart
        while runEnd < markdown.endIndex, markdown[runEnd] == "`" {
            runEnd = markdown.index(after: runEnd)
        }

        return runStart..<runEnd
    }

    private static func linkedInlineMarkdownSearch(in markdown: Substring) -> InlineMarkdownSearchResult {
        var searchStart = markdown.startIndex
        var firstOpenerStart: String.Index?

        while searchStart < markdown.endIndex,
              let openLabelRange = firstUnescapedRange(of: "[", in: markdown, startingAt: searchStart) {
            let openLabelIndex = openLabelRange.lowerBound
            if isImageMarker(before: openLabelIndex, in: markdown) {
                searchStart = markdown.index(after: openLabelIndex)
                continue
            }

            let openerStart = firstOpenerStart ?? openLabelIndex
            firstOpenerStart = openerStart
            guard
                let closeLabelIndex = closingInlineMarkdownLabelIndex(in: markdown, after: openLabelIndex),
                markdown.index(after: closeLabelIndex) < markdown.endIndex,
                markdown[markdown.index(after: closeLabelIndex)] == "(",
                let closeDestinationIndex = closingMarkdownLinkDestinationIndex(
                    in: markdown,
                    startingAt: markdown.index(after: markdown.index(after: closeLabelIndex))
                )
            else {
                return InlineMarkdownSearchResult(openerStart: openerStart)
            }

            let labelRange = markdown.index(after: openLabelIndex)..<closeLabelIndex
            let destinationStartIndex = markdown.index(after: markdown.index(after: closeLabelIndex))
            let destination = markdownLinkSource(
                from: String(markdown[destinationStartIndex..<closeDestinationIndex])
            )

            guard labelRange.isEmpty == false, let url = URL(string: destination) else {
                searchStart = markdown.index(after: closeDestinationIndex)
                continue
            }

            let range = openLabelIndex..<markdown.index(after: closeDestinationIndex)
            return InlineMarkdownSearchResult(
                openerStart: openerStart,
                match: InlineMarkdownMatch(range: range, priority: 1) {
                    linkedInlineMarkdownText(label: String(markdown[labelRange]), destination: destination, url: url)
                }
            )
        }

        return InlineMarkdownSearchResult(openerStart: firstOpenerStart ?? markdown.endIndex)
    }

    private static func linkedInlineMarkdownText(label: String, destination: String, url: URL) -> AttributedString {
        var text = attributedInlineMarkdown(from: label)
        text.link = url
        if let link = NativeEditorDocument.preservedLink(href: destination) {
            text[NativeEditorLinkAttribute.self] = link
        }
        return text
    }

    private static func closingInlineMarkdownLabelIndex(
        in markdown: Substring,
        after openLabelIndex: String.Index
    ) -> String.Index? {
        var index = markdown.index(after: openLabelIndex)
        while index < markdown.endIndex {
            if markdown[index] == "`", let codeRange = inlineCodeSpanRange(in: markdown, startingAt: index) {
                index = codeRange.upperBound
                continue
            }
            if markdown[index] == "]", isEscapedMarkdownCharacter(at: index, in: markdown) == false {
                return index
            }
            index = markdown.index(after: index)
        }
        return nil
    }

    private static func inlineCodeSpanRange(
        in markdown: Substring,
        startingAt openingStart: String.Index
    ) -> Range<String.Index>? {
        var openingEnd = openingStart
        while openingEnd < markdown.endIndex, markdown[openingEnd] == "`" {
            openingEnd = markdown.index(after: openingEnd)
        }
        let delimiter = String(markdown[openingStart..<openingEnd])
        guard let closeRange = markdown[openingEnd...].range(of: delimiter) else { return nil }
        return openingStart..<closeRange.upperBound
    }

    private static func delimitedInlineMarkdownSearch(
        in markdown: Substring,
        delimiter: String,
        intent: InlinePresentationIntent,
        priority: Int
    ) -> InlineMarkdownSearchResult {
        guard let openRange = firstUnescapedRange(of: delimiter, in: markdown) else {
            return InlineMarkdownSearchResult(openerStart: markdown.endIndex)
        }

        var result = InlineMarkdownSearchResult(openerStart: openRange.lowerBound)
        if delimiter.count == 1, isPartOfRepeatedDelimiter(openRange, delimiter: delimiter, in: markdown) {
            return result
        }

        guard
            let closeRange = firstUnescapedRange(of: delimiter, in: markdown, startingAt: openRange.upperBound),
            openRange.upperBound < closeRange.lowerBound
        else {
            return result
        }

        result.match = InlineMarkdownMatch(
            range: openRange.lowerBound..<closeRange.upperBound,
            priority: priority
        ) {
            var text = attributedInlineMarkdown(from: String(markdown[openRange.upperBound..<closeRange.lowerBound]))
            text.inlinePresentationIntent = (text.inlinePresentationIntent ?? []).union(intent)
            return text
        }
        return result
    }

    private static func isPartOfRepeatedDelimiter(
        _ range: Range<String.Index>,
        delimiter: String,
        in markdown: Substring
    ) -> Bool {
        guard let delimiterCharacter = delimiter.first else { return false }

        if range.lowerBound > markdown.startIndex,
           markdown[markdown.index(before: range.lowerBound)] == delimiterCharacter {
            return true
        }

        return range.upperBound < markdown.endIndex && markdown[range.upperBound] == delimiterCharacter
    }

    private static func isImageMarker(before index: String.Index, in markdown: Substring) -> Bool {
        guard index > markdown.startIndex else { return false }
        return markdown[markdown.index(before: index)] == "!"
    }
}
