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
                if markdown[searchIndex] == "`" {
                    resolveSpan()
                } else {
                    searchIndex = markdown.index(after: searchIndex)
                }
            }

            return isInsideMarkdownCodeSpan(index, ranges: ranges)
        }

        /// Reads the span that starts at `searchIndex`. Without a closing run it reaches to the end of the text.
        private mutating func resolveSpan() {
            let spanStart = searchIndex
            let openingLength = consumeBacktickRun()

            while searchIndex < markdown.endIndex {
                guard markdown[searchIndex] == "`" else {
                    searchIndex = markdown.index(after: searchIndex)
                    continue
                }
                if consumeBacktickRun() == openingLength { break }
            }

            ranges.append(spanStart..<searchIndex)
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
