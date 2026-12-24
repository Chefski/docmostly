import Foundation
import SwiftUI
import Testing
@testable import docmostly

@MainActor
struct NativeEditorInlineMarkdownExportTests {
    @Test func documentMarkdownConversionPreservesCommonInlineMarks() {
        var text = AttributedString("Use ")
        var bold = AttributedString("bold")
        bold.inlinePresentationIntent = .stronglyEmphasized
        var italic = AttributedString("italic")
        italic.inlinePresentationIntent = .emphasized
        var code = AttributedString("code")
        code.inlinePresentationIntent = .code
        var link = AttributedString("link")
        link.link = URL(string: "https://example.com/spec")

        text += bold
        text += AttributedString(", ")
        text += italic
        text += AttributedString(", ")
        text += code
        text += AttributedString(", and ")
        text += link

        let block = NativeEditorBlock(kind: .paragraph, text: text, alignment: .left)
        let viewModel = configuredViewModel(blocks: [block])

        #expect(
            viewModel.markdownForDocument() ==
                "Use **bold**, *italic*, `code`, and [link](https://example.com/spec)"
        )
    }

    @Test func documentMarkdownConversionPreservesStrikethroughInlineMark() {
        var text = AttributedString("Archive ")
        var removed = AttributedString("old plan")
        removed.inlinePresentationIntent = .strikethrough
        text += removed

        let block = NativeEditorBlock(kind: .paragraph, text: text, alignment: .left)
        let viewModel = configuredViewModel(blocks: [block])

        #expect(viewModel.markdownForDocument() == "Archive ~~old plan~~")
    }

    @Test func spaceNextToAFormattedWordStaysOutsideTheDelimiters() {
        let text = formatted(("Note: ", .stronglyEmphasized), ("read ", []), (" this ", .emphasized), ("now", []))

        #expect(NativeEditorMarkdownParser.inlineMarkdown(from: text) == "**Note:** read  *this* now")
    }

    @Test func overlappingFormattingIsNested() {
        let text = formatted(
            ("all bold, ", .stronglyEmphasized),
            ("both", [.stronglyEmphasized, .emphasized]),
            (" and bold", .stronglyEmphasized),
            (" then ", []),
            ("old ", .strikethrough),
            ("bold", [.strikethrough, .stronglyEmphasized])
        )

        #expect(
            NativeEditorMarkdownParser.inlineMarkdown(from: text) ==
                "**all bold, *both* and bold** then ~~old **bold**~~"
        )
    }

    @Test func formattingInsideAWordFallsBackToTags() {
        let text = formatted(("f", []), ("(x)", .stronglyEmphasized), ("y", []))

        #expect(NativeEditorMarkdownParser.inlineMarkdown(from: text) == "f<strong>(x)</strong>y")
    }

    @Test(arguments: [
        [("bold ", 2), ("next", 0)],
        [("a", 2), ("b", 3), ("c", 1)],
        [("(", 0), ("x", 2), (")y", 0), ("!", 1), ("z", 0)],
        [("one\ntwo ", 2), ("three", 34)],
        [("`tick` ", 4), ("x", 1), (" ``", 4)],
        [(" padded code ", 4), (" end", 0)],
        [("1 < 2 &amp; <b>x</b> ", 2), ("[y](z)", 1)]
    ] as [[(String, UInt)]])
    func formattingSurvivesCopyAndPaste(_ parts: [(String, UInt)]) throws {
        let text = formatted(parts.map { ($0.0, InlinePresentationIntent(rawValue: $0.1)) })
        let block = NativeEditorBlock(kind: .paragraph, text: text, alignment: .left)

        let markdown = NativeEditorMarkdownParser.markdown(from: [block])
        let imported = try #require(NativeEditorMarkdownParser.blocks(from: markdown).first)

        #expect(visibleFormatting(of: imported.text) == visibleFormatting(of: text), "\(markdown)")
    }

    @Test func linkKeepsFormattingAndUnusualDestinations() throws {
        var text = formatted(("See ", []), ("docs", .stronglyEmphasized), (" now", []))
        let range = try #require(text.range(of: "docs"))
        text[range][NativeEditorLinkAttribute.self] = NativeEditorLink(href: "/files/a b)c.pdf", isInternal: false)
        let block = NativeEditorBlock(kind: .paragraph, text: text, alignment: .left)

        let markdown = NativeEditorMarkdownParser.markdown(from: [block])
        #expect(markdown == "See **[docs](</files/a b)c.pdf>)** now")

        let imported = try #require(NativeEditorMarkdownParser.blocks(from: markdown).first)
        let link = try #require(imported.text.runs.first { $0.link != nil })
        #expect(String(imported.text[link.range].characters) == "docs")
        #expect(link.inlinePresentationIntent == .stronglyEmphasized)
        #expect(link.link?.absoluteString.removingPercentEncoding == "/files/a b)c.pdf")
    }

    private func formatted(_ parts: (String, InlinePresentationIntent)...) -> AttributedString {
        formatted(parts)
    }

    private func formatted(_ parts: [(String, InlinePresentationIntent)]) -> AttributedString {
        parts.reduce(into: AttributedString("")) { result, part in
            var segment = AttributedString(part.0)
            if part.1.isEmpty == false {
                segment.inlinePresentationIntent = part.1
            }
            result += segment
        }
    }

    /// Every visible character with its formatting. Formatting on a space cannot be seen, except in code.
    private func visibleFormatting(of text: AttributedString) -> [String] {
        text.runs.flatMap { run in
            let intent = run.inlinePresentationIntent ?? []
            return text[run.range].characters.map { character in
                let isPlainSpace = character.isWhitespace && intent.contains(.code) == false
                return "\(character)\(isPlainSpace ? 0 : intent.rawValue)"
            }
        }
    }

    private func configuredViewModel(blocks: [NativeEditorBlock]) -> NativeRichEditorViewModel {
        let viewModel = NativeRichEditorViewModel(pageID: "page-1", initialTitle: "Page")
        viewModel.document = NativeEditorDocument(blocks: blocks)
        viewModel.resetEditingHistory()
        return viewModel
    }
}
