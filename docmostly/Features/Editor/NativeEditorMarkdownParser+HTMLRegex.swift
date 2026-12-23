import Foundation

extension NativeEditorMarkdownParser {
    /// A long table runs the same few patterns for every cell, and compiling them took half of its import.
    private static var htmlRegexes: [String: NSRegularExpression] = [:]

    private static func htmlRegex(_ pattern: String) -> NSRegularExpression? {
        if let expression = htmlRegexes[pattern] {
            return expression
        }

        let expression = try? NSRegularExpression(
            pattern: pattern,
            options: [.caseInsensitive, .dotMatchesLineSeparators]
        )
        htmlRegexes[pattern] = expression
        return expression
    }

    static func htmlRegexMatches(pattern: String, in text: String) -> [NSTextCheckingResult] {
        // Every pattern starts with a tag.
        guard text.utf8.contains(UInt8(ascii: "<")), let expression = htmlRegex(pattern) else { return [] }
        return expression.matches(in: text, range: NSRange(text.startIndex..<text.endIndex, in: text))
    }

    static func htmlRegexString(
        match: NSTextCheckingResult,
        captureIndex: Int,
        in text: String
    ) -> String? {
        let range = match.range(at: captureIndex)
        guard range.location != NSNotFound,
              let textRange = Range(range, in: text) else {
            return nil
        }

        return String(text[textRange])
    }

    static func htmlRegexReplacing(pattern: String, in text: String, with replacement: String) -> String {
        guard text.utf8.contains(UInt8(ascii: "<")), let expression = htmlRegex(pattern) else { return text }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return expression.stringByReplacingMatches(in: text, range: range, withTemplate: replacement)
    }
}
