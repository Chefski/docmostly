import Foundation
import Testing
@testable import docmostly

@MainActor
struct NativeEditorMarkdownParagraphTests {
    @Test(arguments: [
        ("Text\n# Title", ["Text", "Title"]),
        ("Text\nmore\n- item\nafter", ["Text\nmore", "item", "after"]),
        ("Text\n> quote", ["Text", "quote"]),
        ("Text\n```\ncode\n```\nafter", ["Text", "code", "after"]),
        ("Text\n    not code", ["Text\nnot code"]),
        ("Text\nmore\n---\nafter", ["Text\nmore", "Divider", "after"]),
        ("Text\n![Chart](/files/chart.png) caption", ["Text", "Chart", "caption"]),
        ("Text\n1.\nafter", ["Text\n1.\nafter"]),
        ("One\n\n\nTwo\n", ["One", "Two"])
    ])
    func paragraphEndsWhereAnotherBlockStarts(_ markdown: String, _ expected: [String]) {
        let blocks = NativeEditorMarkdownParser.blocks(from: markdown)

        #expect(blocks.map { String($0.text.characters) } == expected)
    }

    @Test func tableDirectlyAfterAParagraphIsImportedOnce() throws {
        let blocks = NativeEditorMarkdownParser.blocks(from: """
        Intro
        | a |
        | --- |
        | 1 |
        """)

        #expect(blocks.count == 2)
        #expect(blocks.first?.kind == .paragraph)
        guard case .table(let table) = blocks.last?.kind else {
            Issue.record("Expected a table after the paragraph.")
            return
        }
        #expect(table.rows.map { $0.cells.map(\.plainText) } == [["a"], ["1"]])
    }
}
