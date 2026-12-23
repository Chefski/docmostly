import Foundation
import Testing
@testable import docmostly

/// Lines with a backtick or a Docmost tag use the app's own inline parser instead of Foundation's.
@MainActor
struct NativeEditorInlineMarkdownImportTests {
    @Test(arguments: [
        ("Use `foo` with snake_case_name", ["Use ", "`foo", " with snake_case_name"]),
        ("`x` is 2 * 3 * 4", ["`x", " is 2 * 3 * 4"]),
        ("***both*** and `code`", ["*_both", " and ", "`code"]),
        ("`c` *a **b** c*", ["`c", " ", "_a ", "*_b", "_ c"]),
        ("`c` **a *b***", ["`c", " ", "*a ", "*_b"]),
        ("**a `c` b**", ["*a ", "*`c", "* b"]),
        ("~~a **b**~~ `c`", ["~a ", "*~b", " ", "`c"]),
        ("_a_ __b__ `c`", ["_a", " ", "*b", " ", "`c"]),
        (#"`C:\` then *a*"#, [#"`C:\"#, " then ", "_a"]),
        ("`` `x` `` is code", ["``x`", " is code"]),
        (#"\*a\* `c`"#, ["*a* ", "`c"])
    ])
    func emphasisNextToInlineCode(_ markdown: String, _ expected: [String]) throws {
        let block = try #require(NativeEditorMarkdownParser.blocks(from: markdown).first)

        #expect(block.text.runs.map { marked($0, in: block.text) } == expected)
    }

    @Test func bracketsBeforeALinkDoNotHideIt() throws {
        let block = try #require(NativeEditorMarkdownParser.blocks(
            from: "[note] see [docs](https://example.com) and `code`"
        ).first)
        let link = try #require(block.text.runs.first { $0.link != nil })

        #expect(String(block.text.characters) == "[note] see docs and code")
        #expect(String(block.text[link.range].characters) == "docs")
        #expect(link[NativeEditorLinkAttribute.self]?.href == "https://example.com")
    }

    @Test func bracketsBeforeAPageLinkDoNotHideIt() throws {
        let block = try #require(NativeEditorMarkdownParser.blocks(
            from: #"[note] see [Road\]map](/p/roadmap-abc123)"#
        ).first)
        let mention = try #require(block.text.runs.compactMap { $0[NativeEditorMentionAttribute.self] }.first)

        #expect(mention.slugID == "abc123")
        #expect(mention.label == "Road]map")
    }

    @Test func linkLabelKeepsItsFormattingInsideEmphasis() throws {
        let block = try #require(NativeEditorMarkdownParser.blocks(
            from: "**see [the `code` docs](https://example.com)**"
        ).first)
        let code = try #require(block.text.runs.first { $0.inlinePresentationIntent?.contains(.code) == true })

        #expect(String(block.text.characters) == "see the code docs")
        #expect(block.text.runs.allSatisfy { $0.inlinePresentationIntent?.contains(.stronglyEmphasized) == true })
        #expect(String(block.text[code.range].characters) == "code")
        #expect(code.link?.absoluteString == "https://example.com")
    }

    @Test func fileNamesNextToCodeDoNotBecomeLinks() throws {
        let block = try #require(NativeEditorMarkdownParser.blocks(
            from: "Set `x` in config.yaml, then open www.example.com"
        ).first)

        #expect(block.text.runs.compactMap(\.link).map(\.absoluteString) == ["http://www.example.com"])
    }

    @Test func formattingTagsImportAsFormatting() throws {
        let block = try #require(NativeEditorMarkdownParser.blocks(
            from: #"<strong>bold *both*</strong> <em>italic</em> <s>old</s> \<b>text\</b>"#
        ).first)

        #expect(block.text.runs.map { marked($0, in: block.text) } == [
            "*bold ", "*_both", " ", "_italic", " ", "~old", " <b>text</b>"
        ])
    }

    @Test func bareURLStopsAtTheEmphasisAroundIt() throws {
        let block = try #require(NativeEditorMarkdownParser.blocks(
            from: "`c` **see https://example.com/a_b_c** now"
        ).first)
        let link = try #require(block.text.runs.first { $0.link != nil })

        #expect(String(block.text.characters) == "c see https://example.com/a_b_c now")
        #expect(link.link?.absoluteString == "https://example.com/a_b_c")
        #expect(link.inlinePresentationIntent == .stronglyEmphasized)
    }

    @Test(arguments: [
        ("## 1. Introduction", "1. Introduction"),
        ("### - dash", "- dash"),
        ("- 2024. A good year", "2024. A good year"),
        ("- 1) first", "1) first"),
        ("> 3. third", "3. third"),
        ("2) not a list here", "2) not a list here")
    ])
    func textKeepsAPrefixThatLooksLikeAnotherBlock(_ markdown: String, _ expected: String) throws {
        let block = try #require(NativeEditorMarkdownParser.blocks(from: markdown).first)

        #expect(String(block.text.characters) == expected)
    }

    /// Prefixes the run with `*` for bold, `_` for italic, `~` for strikethrough and a backtick for code.
    private func marked(_ run: AttributedString.Runs.Run, in text: AttributedString) -> String {
        let intent = run.inlinePresentationIntent ?? []
        let prefix = [
            (InlinePresentationIntent.stronglyEmphasized, "*"),
            (.emphasized, "_"),
            (.strikethrough, "~"),
            (.code, "`")
        ].filter { intent.contains($0.0) }.map(\.1).joined()
        return prefix + String(text[run.range].characters)
    }
}
