import Foundation

extension NativeEditorMarkdownParser {
    struct MarkdownLinkParts {
        var label: String
        var destination: String
        /// Where the closing `)` is.
        var closeIndex: String.Index
    }

    /// Reads the link whose label opens with the `[` at `labelStart`.
    static func markdownLinkParts(in line: String, labelStart: String.Index) -> MarkdownLinkParts? {
        let text = line[...]
        guard
            let labelEnd = line.indices[labelStart...].first(where: {
                line[$0] == "]" && isEscapedMarkdownCharacter(at: $0, in: text) == false
            }),
            case let parenthesisIndex = line.index(after: labelEnd),
            parenthesisIndex < line.endIndex,
            line[parenthesisIndex] == "(",
            case let destinationStart = line.index(after: parenthesisIndex),
            let closeIndex = closingMarkdownLinkDestinationIndex(in: text, startingAt: destinationStart)
        else {
            return nil
        }

        return MarkdownLinkParts(
            label: String(line[line.index(after: labelStart)..<labelEnd]),
            destination: String(line[destinationStart..<closeIndex]),
            closeIndex: closeIndex
        )
    }

    /// The `[label]` parts of a text that a `(destination)` follows. Escaped brackets and brackets inside code spans do
    /// not count, and brackets inside a label have to be balanced.
    struct MarkdownLinkLabels {
        private var ends: [String.Index: String.Index] = [:]

        init(in markdown: Substring) {
            guard let lastParenthesis = markdown.lastIndex(of: ")") else { return }

            var openBrackets: [String.Index] = []
            var index = markdown.startIndex
            while index < lastParenthesis {
                let nextIndex = markdown.index(after: index)
                switch markdown[index] {
                case "\\":
                    index = markdown.index(after: nextIndex)
                    continue
                case "`":
                    let run = backtickRun(in: markdown, startingAt: index)
                    index = markdownCodeSpan(in: markdown, openingRun: run)?.upperBound ?? run.upperBound
                    continue
                case "[":
                    openBrackets.append(index)
                case "]":
                    if let openBracket = openBrackets.popLast(), markdown[nextIndex] == "(" {
                        ends[openBracket] = index
                    }
                default:
                    break
                }
                index = nextIndex
            }
        }

        func end(ofLabelStartingAt openBracket: String.Index) -> String.Index? {
            ends[openBracket]
        }
    }
}
