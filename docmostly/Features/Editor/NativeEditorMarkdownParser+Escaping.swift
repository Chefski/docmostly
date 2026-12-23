import Foundation

extension NativeEditorMarkdownParser {
    /// Two dollar signs could be read as inline math, so they are escaped when `escapesDollarSigns` says so.
    static func escapedMarkdownPlainText(_ text: String, escapesDollarSigns: Bool) -> String {
        var escapableCharacters: Set<Character> = ["\\", "`", "*", "_", "[", "]", "<", "~", "!"]
        if escapesDollarSigns {
            escapableCharacters.insert("$")
        }

        let escapedText = text.reduce(into: "") { result, character in
            if escapableCharacters.contains(character) {
                result.append("\\")
            }
            result.append(character)
        }
        guard escapedText.contains("&") else { return escapedText }
        // `&amp;` written out as text would import as `&`.
        return escapedText.replacing(/&(?=#?\w+;)/, with: "\\&")
    }

    static func unescapedMarkdownPlainText(_ text: String) -> String {
        var result = ""
        var index = text.startIndex
        while index < text.endIndex {
            let character = text[index]
            let nextIndex = text.index(after: index)
            if character == "\\", nextIndex < text.endIndex, markdownEscapableCharacters.contains(text[nextIndex]) {
                result.append(text[nextIndex])
                index = text.index(after: nextIndex)
            } else {
                result.append(character)
                index = nextIndex
            }
        }
        return result
    }

    /// Import trims paragraph lines, and four leading spaces would even make them code, so they are left out here.
    static func escapedBlockLeadingMarkdown(in text: String) -> String {
        text.split(separator: "\n", omittingEmptySubsequences: false)
            .map { escapingMarkdownBlockPrefix($0.drop(while: \.isWhitespace)) }
            .joined(separator: "\n")
    }

    static func escapingMarkdownBlockPrefix(_ line: Substring) -> String {
        let leadingSpace = line.prefix(while: \.isWhitespace)
        return leadingSpace + escapingMarkdownBlockMarker(String(line.dropFirst(leadingSpace.count)))
    }

    static func isEscapedMarkdownCharacter(
        at index: String.Index,
        in markdown: Substring
    ) -> Bool {
        var slashCount = 0
        var currentIndex = index
        while currentIndex > markdown.startIndex {
            let previousIndex = markdown.index(before: currentIndex)
            guard markdown[previousIndex] == "\\" else { break }
            slashCount += 1
            currentIndex = previousIndex
        }
        return slashCount.isMultiple(of: 2) == false
    }

    private static func escapingMarkdownBlockMarker(_ text: String) -> String {
        let fixedPrefixes = ["# ", "## ", "### ", "#### ", "##### ", "###### ", "> ", "- ", "+ "]
        let exactMarkers = ["---", "***", "___"]
        let startsFixedSyntax = fixedPrefixes.contains { (text + " ").hasPrefix($0) }
        let isBareOrderedMarker = text.last == "." && Int(text.dropLast()) != nil
        let startsFence = text.hasPrefix("```") || text.hasPrefix("~~~")
        let setextCandidate = text.trimmingCharacters(in: .whitespaces)
        let isSetextUnderline = setextCandidate.isEmpty == false &&
            (setextCandidate.allSatisfy { $0 == "-" } || setextCandidate.allSatisfy { $0 == "=" })
        let isExactMarker = exactMarkers.contains(text)

        if let orderedListDotIndex = orderedListDotIndex(in: text) {
            var escaped = text
            escaped.insert("\\", at: orderedListDotIndex)
            return escaped
        }

        if isBareOrderedMarker, let lastIndex = text.indices.last {
            var escaped = text
            escaped.insert("\\", at: lastIndex)
            return escaped
        }

        if isSetextUnderline, let markerIndex = text.firstIndex(where: { $0.isWhitespace == false }) {
            var escaped = text
            escaped.insert("\\", at: markerIndex)
            return escaped
        }

        guard startsFixedSyntax || startsFence || isExactMarker else { return text }
        return "\\\(text)"
    }

    private static func orderedListDotIndex(in text: String) -> String.Index? {
        guard let dotIndex = text.firstIndex(of: "."),
              text.distance(from: text.startIndex, to: dotIndex) <= 4,
              Int(text[..<dotIndex]) != nil else {
            return nil
        }
        let spaceIndex = text.index(after: dotIndex)
        return spaceIndex < text.endIndex && text[spaceIndex] == " " ? dotIndex : nil
    }

    private static let markdownEscapableCharacters: Set<Character> = [
        "!", "\"", "#", "$", "%", "&", "'", "(", ")", "*", "+", ",", "-", ".", "/", ":", ";",
        "<", "=", ">", "?", "@", "[", "\\", "]", "^", "_", "`", "{", "|", "}", "~"
    ]
}
