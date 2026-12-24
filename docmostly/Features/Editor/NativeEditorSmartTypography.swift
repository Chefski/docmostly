import Foundation

nonisolated enum NativeEditorSmartTypography {
    private struct Rule {
        let pattern: [Character]
        /// The part of the pattern to replace. The rest is only there to match, so its formatting stays as it is.
        let replacedRange: Range<Int>
        let replacement: String
    }

    private static let rules = [
        Rule(pattern: Array("..."), replacedRange: 0..<3, replacement: "…"),
        Rule(pattern: Array(" -> "), replacedRange: 1..<3, replacement: "→"),
        Rule(pattern: Array(" <- "), replacedRange: 1..<3, replacement: "←"),
        Rule(pattern: Array(" -- "), replacedRange: 1..<3, replacement: "–"),
        Rule(pattern: Array("(c)"), replacedRange: 0..<3, replacement: "©"),
        Rule(pattern: Array("(r)"), replacedRange: 0..<3, replacement: "®")
    ]

    /// The replacements for patterns that `change` completed, in ascending order. Matches that were already in the
    /// text are left alone, so editing next to a literal "501(c)" does not rewrite it.
    static func replacements(
        in characters: [Character],
        completedBy change: NativeEditorTextChange
    ) -> [NativeEditorTextReplacement] {
        rules.flatMap { rule in
            replacements(for: rule, in: characters, completedBy: change)
        }
        .sorted { $0.range.lowerBound < $1.range.lowerBound }
    }

    private static func replacements(
        for rule: Rule,
        in characters: [Character],
        completedBy change: NativeEditorTextChange
    ) -> [NativeEditorTextReplacement] {
        let patternCount = rule.pattern.count
        let lastStart = min(change.insertedRange.upperBound, characters.count - patternCount)
        var start = max(change.insertedRange.lowerBound - patternCount + 1, 0)
        var replacements: [NativeEditorTextReplacement] = []

        while start <= lastStart {
            let range = start..<(start + patternCount)
            guard change.completes(range), characters[range].elementsEqual(rule.pattern) else {
                start += 1
                continue
            }

            replacements.append(NativeEditorTextReplacement(
                range: (start + rule.replacedRange.lowerBound)..<(start + rule.replacedRange.upperBound),
                text: rule.replacement
            ))
            start = range.upperBound
        }
        return replacements
    }
}
