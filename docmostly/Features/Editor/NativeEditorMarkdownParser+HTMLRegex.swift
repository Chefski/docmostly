import Foundation

extension NativeEditorMarkdownParser {
    private static func htmlRegex(_ pattern: String) -> NSRegularExpression? {
        try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators])
    }

    static func htmlRegexMatches(pattern: String, in text: String) -> [NSTextCheckingResult] {
        guard let expression = htmlRegex(pattern) else { return [] }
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
        guard let expression = htmlRegex(pattern) else { return text }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return expression.stringByReplacingMatches(in: text, range: range, withTemplate: replacement)
    }
}
