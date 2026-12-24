import Foundation
import SwiftUI

extension NativeEditorMarkdownParser {
    static func inlineMarkdown(from text: AttributedString) -> String {
        // Two dollar signs anywhere in the text could be read as inline math.
        let escapesDollarSigns = text.characters.count { $0 == "$" } > 1
        var output = ""
        var group: [InlineExportSegment] = []

        func flushGroup() {
            guard let run = group.first?.run else { return }
            output += taggedInlineMarkdown(from: run, body: emphasisMarkdown(from: group))
            group = []
        }

        for run in text.runs {
            let runText = String(text[run.range].characters)
            if let atom = inlineAtomMarkdown(from: run, text: runText) {
                flushGroup()
                output += commentMarkdown(from: run.nativeEditorInlineComments, body: atom)
                continue
            }

            // Every line is parsed on its own, so tags and delimiters have to end with the line.
            for (offset, line) in runText.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
                if offset > 0 {
                    flushGroup()
                    output += "\n"
                }
                guard line.isEmpty == false else { continue }

                if let groupRun = group.first?.run, hasSameInlineTags(groupRun, run) == false {
                    flushGroup()
                }
                group.append(InlineExportSegment(run: run, text: String(line), escapesDollarSigns: escapesDollarSigns))
            }
        }

        flushGroup()
        return output
    }

    private static func inlineAtomMarkdown(from run: AttributedString.Runs.Run, text: String) -> String? {
        if let status = run[NativeEditorStatusAttribute.self] {
            return statusMarkdown(from: status)
        }
        if let math = run[NativeEditorMathInlineAttribute.self] {
            return "$\(math.text.replacing("$", with: "\\$"))$"
        }
        if let mention = run[NativeEditorMentionAttribute.self] {
            return mentionMarkdown(from: mention, fallbackText: text)
        }
        return nil
    }

    private static func hasSameInlineTags(
        _ run: AttributedString.Runs.Run,
        _ other: AttributedString.Runs.Run
    ) -> Bool {
        run.baselineOffset == other.baselineOffset &&
            run.underlineStyle == other.underlineStyle &&
            run[NativeEditorTextColorAttribute.self] == other[NativeEditorTextColorAttribute.self] &&
            run[NativeEditorHighlightColorAttribute.self] == other[NativeEditorHighlightColorAttribute.self] &&
            run[NativeEditorHighlightColorNameAttribute.self] == other[NativeEditorHighlightColorNameAttribute.self] &&
            run.nativeEditorInlineComments == other.nativeEditorInlineComments
    }

    private static func taggedInlineMarkdown(from run: AttributedString.Runs.Run, body: String) -> String {
        let scriptMarkdown = scriptUnderlineMarkdown(from: run, body: body)
        let coloredMarkdown = textColorMarkdown(from: run, body: scriptMarkdown)
        let highlightedMarkdown = highlightMarkdown(from: run, body: coloredMarkdown)
        return commentMarkdown(from: run.nativeEditorInlineComments, body: highlightedMarkdown)
    }

    static func scriptUnderlineMarkdown(
        from run: AttributedString.Runs.Run,
        body: String
    ) -> String {
        var output = body

        if let baselineOffset = run.baselineOffset, baselineOffset != 0 {
            let tagName = baselineOffset > 0 ? "sup" : "sub"
            output = "<\(tagName)>\(output)</\(tagName)>"
        }

        if run.underlineStyle != nil {
            output = "<u>\(output)</u>"
        }

        return output
    }
}
