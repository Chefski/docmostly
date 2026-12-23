import Foundation

extension NativeEditorMarkdownParser {
    /// The code spans of a text, counted from one position and resolved only as far as they are asked for.
    ///
    /// Reading the spans of the whole text again for every inline tag makes a paragraph with many tags quadratic.
    struct MarkdownCodeSpans {
        private let markdown: Substring
        private var searchIndex: String.Index
        private var ranges: [Range<String.Index>] = []

        init(in markdown: Substring, startingAt start: String.Index) {
            self.markdown = markdown
            searchIndex = start
        }

        mutating func contains(_ index: String.Index) -> Bool {
            while searchIndex <= index, searchIndex < markdown.endIndex {
                switch markdown[searchIndex] {
                case "`":
                    resolveSpan()
                case "\\":
                    // An escaped backtick does not open a span.
                    searchIndex = markdown.index(searchIndex, offsetBy: 2, limitedBy: markdown.endIndex)
                        ?? markdown.endIndex
                default:
                    searchIndex = markdown.index(after: searchIndex)
                }
            }

            return isInsideResolvedSpan(index)
        }

        /// Whether the character is plain text, because it is escaped or inside a code span.
        mutating func isLiteral(at index: String.Index) -> Bool {
            contains(index) || isEscapedMarkdownCharacter(at: index, in: markdown)
        }

        private func isInsideResolvedSpan(_ index: String.Index) -> Bool {
            var low = ranges.startIndex
            var high = ranges.endIndex

            while low < high {
                let mid = low + (high - low) / 2
                let range = ranges[mid]

                if index < range.lowerBound {
                    high = mid
                } else if index >= range.upperBound {
                    low = mid + 1
                } else {
                    return true
                }
            }

            return false
        }

        /// Reads the span that starts at `searchIndex`. A run that is never closed is literal text.
        private mutating func resolveSpan() {
            let openingRun = backtickRun(in: markdown, startingAt: searchIndex)
            if let span = markdownCodeSpan(in: markdown, openingRun: openingRun) {
                ranges.append(span)
                searchIndex = span.upperBound
            } else {
                searchIndex = openingRun.upperBound
            }
        }
    }

    static func backtickRun(in markdown: Substring, startingAt start: String.Index) -> Range<String.Index> {
        start..<(markdown[start...].firstIndex { $0 != "`" } ?? markdown.endIndex)
    }

    /// The span that `openingRun` opens. It ends at the next run of the same length, and backslashes inside it are
    /// ordinary characters.
    static func markdownCodeSpan(in markdown: Substring, openingRun: Range<String.Index>) -> Range<String.Index>? {
        let openingLength = markdown[openingRun].count
        var searchStart = openingRun.upperBound

        while let runStart = markdown[searchStart...].firstIndex(of: "`") {
            let run = backtickRun(in: markdown, startingAt: runStart)
            if markdown[run].count == openingLength {
                return openingRun.lowerBound..<run.upperBound
            }
            searchStart = run.upperBound
        }

        return nil
    }
}
