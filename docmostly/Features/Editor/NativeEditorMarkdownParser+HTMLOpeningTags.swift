import Foundation

extension NativeEditorMarkdownParser {
    struct HTMLContainerOpening {
        var attributes: [String: String]
        /// The lines of the opening tag as one line, with anything that follows the tag.
        var line: String
        var endIndex: Array<String>.Index
    }

    private static let maximumOpeningTagLineCount = 20

    /// Reads an opening tag that may be split over several lines. A tag that is still open at a blank line or after
    /// `maximumOpeningTagLineCount` lines is ordinary text.
    static func htmlContainerOpening(
        in lines: [String],
        startingAt index: Array<String>.Index,
        tagName: String
    ) -> HTMLContainerOpening? {
        guard lineStartsWithOpeningHTMLTag(lines[index], tagName: tagName) else {
            return nil
        }

        var openingLines: [String] = []
        var quote: Character?

        for lineIndex in lines[index...].prefix(maximumOpeningTagLineCount).indices {
            let line = lines[lineIndex].trimmingCharacters(in: .whitespacesAndNewlines)
            guard line.isEmpty == false else { return nil }

            openingLines.append(line)
            guard htmlTagCloses(in: line, quote: &quote) else { continue }

            let openingLine = openingLines.joined(separator: " ")
            guard let attributes = htmlTagAttributes(from: openingLine, tagName: tagName) else { return nil }
            return HTMLContainerOpening(
                attributes: attributes,
                line: openingLine,
                endIndex: lines.index(after: lineIndex)
            )
        }

        return nil
    }

    /// Looks for the `>` that ends an open tag, carrying an attribute's quote over from the lines before it.
    private static func htmlTagCloses(in line: String, quote: inout Character?) -> Bool {
        for character in line {
            if let activeQuote = quote {
                if character == activeQuote {
                    quote = nil
                }
            } else if character == "\"" || character == "'" {
                quote = character
            } else if character == ">" {
                return true
            }
        }

        return false
    }

    private static func lineStartsWithOpeningHTMLTag(_ line: String, tagName: String) -> Bool {
        let trimmedLine = line.trimmingCharacters(in: .whitespacesAndNewlines)
        let lowercasedLine = trimmedLine.lowercased()
        let prefix = "<\(tagName.lowercased())"
        guard lowercasedLine.hasPrefix(prefix) else { return false }

        let boundaryIndex = trimmedLine.index(trimmedLine.startIndex, offsetBy: prefix.count)
        return boundaryIndex == trimmedLine.endIndex ||
            trimmedLine[boundaryIndex].isWhitespace ||
            trimmedLine[boundaryIndex] == ">" ||
            trimmedLine[boundaryIndex] == "/"
    }
}
