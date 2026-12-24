import Foundation

extension NativeEditorMarkdownParser {
    static func removingLeadingYAMLFrontMatter(from markdown: String) -> String {
        var start = markdown.startIndex
        while start < markdown.endIndex, markdown[start].isWhitespace {
            start = markdown.index(after: start)
        }

        let lines = markdown[start...].split(separator: "\n", omittingEmptySubsequences: false)
        guard lines.first?.trimmingCharacters(in: .whitespacesAndNewlines) == "---",
              let closingIndex = lines.dropFirst().firstIndex(where: {
                  $0.trimmingCharacters(in: .whitespacesAndNewlines) == "---"
              }),
              isYAMLFrontMatter(lines[1..<closingIndex]) else {
            return markdown
        }

        let content = lines[lines.index(after: closingIndex)...].joined(separator: "\n")
        guard let contentStart = content.firstIndex(where: { $0.isWhitespace == false }) else { return "" }
        return String(content[contentStart...])
    }

    /// Text between two dividers must not be dropped as metadata, so the first line has to be a `key:` and the last
    /// one must not be blank, as it is after a paragraph.
    private static func isYAMLFrontMatter(_ lines: ArraySlice<Substring>) -> Bool {
        guard let firstLine = lines.first, let lastLine = lines.last,
              let colonIndex = firstLine.firstIndex(of: ":"), colonIndex > firstLine.startIndex else {
            return false
        }

        let hasKey = firstLine[..<colonIndex].allSatisfy { $0.isLetter || $0.isNumber || "_-.".contains($0) }
        let afterColon = firstLine[colonIndex...].dropFirst()
        return hasKey && afterColon.first?.isWhitespace != false && lastLine.allSatisfy(\.isWhitespace) == false
    }
}
