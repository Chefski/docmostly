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
            let spanStart = searchIndex
            let openingLength = consumeBacktickRun()
            let contentStart = searchIndex

            while searchIndex < markdown.endIndex {
                guard markdown[searchIndex] == "`" else {
                    searchIndex = markdown.index(after: searchIndex)
                    continue
                }
                if consumeBacktickRun() == openingLength {
                    ranges.append(spanStart..<searchIndex)
                    return
                }
            }

            searchIndex = contentStart
        }

        private mutating func consumeBacktickRun() -> Int {
            var length = 0
            while searchIndex < markdown.endIndex, markdown[searchIndex] == "`" {
                length += 1
                searchIndex = markdown.index(after: searchIndex)
            }
            return length
        }
    }
}
