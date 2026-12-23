import Foundation

extension NativeEditorMarkdownParser {
    /// Text of one line with the same formatting throughout.
    struct InlineExportSegment {
        let run: AttributedString.Runs.Run
        var text: String
        var intent: InlinePresentationIntent
        var escapesDollarSigns: Bool

        init(run: AttributedString.Runs.Run, text: String, escapesDollarSigns: Bool) {
            self.run = run
            self.text = text
            self.escapesDollarSigns = escapesDollarSigns
            intent = (run.inlinePresentationIntent ?? []).intersection(
                [.stronglyEmphasized, .emphasized, .strikethrough, .code]
            )
        }

        var isWhitespace: Bool {
            intent.contains(.code) == false && text.allSatisfy(\.isWhitespace)
        }

        /// Code cannot be formatted further.
        var emphasis: InlinePresentationIntent {
            intent.contains(.code) ? [] : intent
        }
    }

    private struct EmphasisSyntax {
        var intent: InlinePresentationIntent
        var delimiter: String
        var tagName: String

        /// From the outermost to the innermost when they cover the same text.
        static let all = [
            EmphasisSyntax(intent: .strikethrough, delimiter: "~~", tagName: "s"),
            EmphasisSyntax(intent: .emphasized, delimiter: "*", tagName: "em"),
            EmphasisSyntax(intent: .stronglyEmphasized, delimiter: "**", tagName: "strong")
        ]
    }

    static func emphasisMarkdown(from segments: [InlineExportSegment]) -> String {
        let segments = movingWhitespaceOutsideEmphasis(in: segments)
        let markdown = emphasisMarkdown(from: segments, usesTags: false)
        guard segments.contains(where: { $0.emphasis.isEmpty == false }),
              importsWithSameEmphasis(markdown, as: segments) == false else {
            return markdown
        }

        // Delimiters do not work everywhere, for example around `(b)` in `a(b)c`.
        return emphasisMarkdown(from: segments, usesTags: true)
    }

    private static func emphasisMarkdown(from segments: [InlineExportSegment], usesTags: Bool) -> String {
        var output = ""
        var openSyntaxes: [EmphasisSyntax] = []

        for (index, segment) in segments.enumerated() {
            while let innermost = openSyntaxes.last,
                  openSyntaxes.allSatisfy({ segment.emphasis.contains($0.intent) }) == false {
                output += usesTags ? "</\(innermost.tagName)>" : innermost.delimiter
                openSyntaxes.removeLast()
            }

            let missingSyntaxes = EmphasisSyntax.all
                .filter { syntax in
                    segment.emphasis.contains(syntax.intent) &&
                        openSyntaxes.contains { $0.intent == syntax.intent } == false
                }
                .map { syntax in
                    (syntax, segments[index...].prefix { $0.emphasis.contains(syntax.intent) }.count)
                }
                .enumerated()
                .sorted { ($1.element.1, $0.offset) < ($0.element.1, $1.offset) }
                .map(\.element.0)
            for syntax in missingSyntaxes {
                output += usesTags ? "<\(syntax.tagName)>" : syntax.delimiter
                openSyntaxes.append(syntax)
            }

            output += linkedMarkdown(from: segment)
        }

        for syntax in openSyntaxes.reversed() {
            output += usesTags ? "</\(syntax.tagName)>" : syntax.delimiter
        }
        return output
    }

    private static func linkedMarkdown(from segment: InlineExportSegment) -> String {
        let body = segment.intent.contains(.code)
            ? codeMarkdown(from: segment.text)
            : escapedMarkdownPlainText(segment.text, escapesDollarSigns: segment.escapesDollarSigns)
        guard let href = segment.run[NativeEditorLinkAttribute.self]?.href ?? segment.run.link?.absoluteString else {
            return body
        }

        return "[\(body)](\(markdownLinkDestination(for: href)))"
    }

    /// Wraps a destination that would end too early or hold spaces. A link that takes up the whole line, as files do,
    /// imports with spaces as well.
    static func markdownLinkDestination(for href: String, isWholeLine: Bool = false) -> String {
        let destination = "\(href))"
        let closingIndex = closingMarkdownLinkDestinationIndex(
            in: destination[...],
            startingAt: destination.startIndex
        )
        let isSafe = closingIndex == destination.index(before: destination.endIndex) &&
            (isWholeLine || href.contains { $0.isWhitespace || $0 == "<" || $0 == ">" } == false)
        guard isSafe == false else { return href }

        let escapedHref = href
            .replacing("<", with: "%3C")
            .replacing(">", with: "%3E")
            .replacing("\n", with: "%0A")
        return "<\(escapedHref)>"
    }

    /// Delimiters have to touch the text they format, but people often format the space next to a word as well.
    private static func movingWhitespaceOutsideEmphasis(in segments: [InlineExportSegment]) -> [InlineExportSegment] {
        var result: [InlineExportSegment] = []
        for segment in segments {
            guard segment.emphasis.isEmpty == false, segment.isWhitespace == false else {
                result.append(segment)
                continue
            }

            let leading = segment.text.prefix(while: \.isWhitespace)
            let trailing = segment.text.reversed().prefix(while: \.isWhitespace).count
            let parts = [
                String(leading),
                String(segment.text.dropFirst(leading.count).dropLast(trailing)),
                String(segment.text.suffix(trailing))
            ]
            for part in parts where part.isEmpty == false {
                var partSegment = segment
                partSegment.text = part
                result.append(partSegment)
            }
        }

        // Space between two words keeps the formatting that both of them have.
        for index in result.indices where result[index].isWhitespace {
            let previous = result[..<index].last { $0.isWhitespace == false }?.emphasis ?? []
            let next = result[index...].first { $0.isWhitespace == false }?.emphasis ?? []
            result[index].intent.formIntersection(previous.intersection(next))
        }
        return result
    }

    /// Reads the Markdown back with the parsers that import may use for the line.
    private static func importsWithSameEmphasis(_ markdown: String, as segments: [InlineExportSegment]) -> Bool {
        let expected = emphasisRuns(segments.map { ($0.text, $0.intent) })
        let imported = attributedInlineMarkdown(from: markdown)
        guard emphasisRuns(of: imported) == expected else { return false }

        return needsNativeInlineParser(markdown) || emphasisRuns(of: foundationInlineText(from: markdown)) == expected
    }

    private struct EmphasisExportRun: Equatable {
        var text: String
        var intent: InlinePresentationIntent
    }

    private static func emphasisRuns(of text: AttributedString) -> [EmphasisExportRun] {
        emphasisRuns(text.runs.map { (String(text[$0.range].characters), $0.inlinePresentationIntent ?? []) })
    }

    private static func emphasisRuns(_ parts: [(String, InlinePresentationIntent)]) -> [EmphasisExportRun] {
        parts.reduce(into: []) { runs, part in
            if runs.last?.intent == part.1 {
                runs[runs.count - 1].text += part.0
            } else {
                runs.append(EmphasisExportRun(text: part.0, intent: part.1))
            }
        }
    }

    // MARK: - Code

    private static func codeMarkdown(from text: String) -> String {
        let delimiter = String(repeating: "`", count: longestBacktickRunLength(in: text) + 1)
        // Import removes one space on each side, which is also what keeps a backtick apart from the delimiter.
        let needsPadding = text.first == "`" || text.last == "`" ||
            (text.first == " " && text.last == " " && text.contains { $0 != " " })
        let padding = needsPadding ? " " : ""
        return "\(delimiter)\(padding)\(text)\(padding)\(delimiter)"
    }

    private static func longestBacktickRunLength(in text: String) -> Int {
        var longestRunLength = 0
        var currentRunLength = 0

        for character in text {
            if character == "`" {
                currentRunLength += 1
                longestRunLength = max(longestRunLength, currentRunLength)
            } else {
                currentRunLength = 0
            }
        }

        return longestRunLength
    }
}
