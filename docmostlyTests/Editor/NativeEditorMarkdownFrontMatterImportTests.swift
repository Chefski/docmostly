import Foundation
import Testing
@testable import docmostly

@MainActor
struct NativeEditorFrontMatterImportTests {
    @Test func markdownImportDropsLeadingYAMLFrontMatter() throws {
        let blocks = NativeEditorMarkdownParser.blocks(from: """
        ---
        title: Launch plan
        tags:
          - rollout
        ---

        # Overview
        Ready to ship
        """)

        #expect(blocks.count == 2)
        let heading = try #require(blocks.first)
        let paragraph = try #require(blocks.last)
        #expect(heading.kind == .heading(level: 1))
        #expect(String(heading.text.characters) == "Overview")
        #expect(paragraph.kind == .paragraph)
        #expect(String(paragraph.text.characters) == "Ready to ship")
    }

    @Test func frontMatterDelimiterMustBeOnItsOwnLine() throws {
        let block = try #require(NativeEditorMarkdownParser.blocks(from: """
        ---
        title: Launch --- plan
        summary: Keep parsing metadata
        ---

        Ready to ship
        """).first)

        #expect(block.kind == .paragraph)
        #expect(String(block.text.characters) == "Ready to ship")
    }

    @Test(arguments: [
        ("---\nHello there\n\n---\nMore", ["Divider", "Hello there", "Divider", "More"]),
        ("---\nNote: keep this\n\n---\nMore", ["Divider", "Note: keep this", "Divider", "More"]),
        ("---\nSee https://example.com\n---\nMore", ["Divider", "See https://example.com", "More"]),
        ("---\n---\nMore", ["Divider", "Divider", "More"])
    ])
    func textBetweenDividersIsNotFrontMatter(_ markdown: String, _ expected: [String]) {
        let blocks = NativeEditorMarkdownParser.blocks(from: markdown)

        #expect(blocks.map { String($0.text.characters) } == expected)
    }

    @Test func pageThatStartsWithADividerSurvivesCopyAndPaste() {
        let blocks = [
            NativeEditorBlock(kind: .divider, text: AttributedString("Divider"), alignment: .left),
            NativeEditorBlock(kind: .bulletListItem, text: AttributedString("owner: Ada"), alignment: .left),
            NativeEditorBlock(kind: .divider, text: AttributedString("Divider"), alignment: .left),
            NativeEditorBlock(kind: .paragraph, text: AttributedString("After"), alignment: .left)
        ]

        let imported = NativeEditorMarkdownParser.blocks(from: NativeEditorMarkdownParser.markdown(from: blocks))

        #expect(imported.map(\.kind) == blocks.map(\.kind))
        #expect(imported.map { String($0.text.characters) } == blocks.map { String($0.text.characters) })
    }
}
