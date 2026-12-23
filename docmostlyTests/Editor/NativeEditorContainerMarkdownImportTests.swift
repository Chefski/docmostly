import Foundation
import Testing
@testable import docmostly

@MainActor
struct NativeEditorContainerMarkdownImportTests {
    @Test func calloutBodyIsReadAsMarkdown() throws {
        let block = try #require(NativeEditorMarkdownParser.blocks(from: """
        :::warning
        **Bold** text

        - one
        - two
        :::
        """).first)
        let content = try #require(block.rawNode?.content)

        guard case .callout(let callout) = block.kind else {
            Issue.record("Expected a callout.")
            return
        }
        #expect(callout.style == "warning")
        #expect(content.map(\.type) == ["paragraph", "bulletList"])
        #expect(content.first?.content?.first?.text == "Bold")
        #expect(content.first?.content?.first?.marks == [ProseMirrorMark(type: "bold")])
    }

    @Test(arguments: ["<details>\n<summary>Read more</summary>", "<details open><summary>Read more</summary>"])
    func plainDetailsBodyIsReadAsMarkdown(_ opening: String) throws {
        let blocks = NativeEditorMarkdownParser.blocks(from: """
        \(opening)

        Some **bold** text

        ```swift
        let a_b = 1
        ```
        </details>
        After
        """)
        let node = try #require(blocks.first?.rawNode)
        let content = try #require(node.content?.last?.content)

        guard case .details(let details) = blocks.first?.kind else {
            Issue.record("Expected a details block.")
            return
        }
        #expect(blocks.count == 2)
        #expect(details.summary == "Read more")
        #expect(content.map(\.type) == ["paragraph", "codeBlock"])
        #expect(content.first?.content?.map(\.text) == ["Some ", "bold", " text"])
        #expect(content.last?.content?.first?.text == "let a_b = 1")
    }

    @Test func editingACalloutKeepsItsImportedContent() throws {
        let viewModel = NativeRichEditorViewModel(pageID: "page-1", initialTitle: "Page")
        viewModel.document = NativeEditorDocument(blocks: NativeEditorMarkdownParser.blocks(from: """
        :::info
        **Bold** text

        - one
        :::
        """))
        viewModel.resetEditingHistory()
        let block = try #require(viewModel.document.blocks.first)
        let content = try #require(block.rawNode?.content)
        guard case .callout(let callout) = block.kind else {
            Issue.record("Expected a callout.")
            return
        }

        viewModel.updateCallout(blockID: block.id, style: "danger", icon: "alert", text: callout.previewText)
        #expect(viewModel.document.blocks.first?.rawNode?.content == content)

        let edited = Array(content.dropLast())
        viewModel.updateNestedContent(blockID: block.id, target: .callout, content: edited)
        let saved = viewModel.document.proseMirrorDocument.content.first
        #expect(saved?.attrs?["type"] == .string("danger"))
        #expect(saved?.content == edited)
    }

    @Test func nestedHTMLListsInsideACellKeepTheirDepth() throws {
        let block = try #require(NativeEditorMarkdownParser.blocks(from: """
        <table><tr><td><ul><li>a<ul><li>b</li></ul></li><li>c</li></ul></td></tr></table>
        """).first)
        guard case .table(let table) = block.kind else {
            Issue.record("Expected a table.")
            return
        }

        let content = try #require(table.rows.first?.cells.first?.preservedContent)
        let items = try #require(content.first?.content)
        #expect(content.map(\.type) == ["bulletList"])
        #expect(items.count == 2)
        #expect(items[0].content?.map(\.type) == ["paragraph", "bulletList"])
        #expect(items[0].content?.last?.content?.first?.content?.first?.content?.first?.text == "b")
        #expect(items[1].content?.first?.content?.first?.text == "c")
    }

    @Test func highlightColorNameSurvivesInsideATable() throws {
        let mark = ProseMirrorMark(
            type: "highlight",
            attrs: ["color": .string("#FEF3C7"), "colorName": .string("yellow")]
        )
        let paragraph = ProseMirrorNode(
            type: "paragraph",
            attrs: ["id": .string("p")],
            content: [ProseMirrorNode(type: "text", marks: [mark], text: "Risk")]
        )
        let table = ProseMirrorNode(type: "table", content: [
            ProseMirrorNode(type: "tableRow", content: [ProseMirrorNode(type: "tableCell", content: [paragraph])])
        ])
        let document = NativeEditorDocument(proseMirrorDocument: ProseMirrorDocument(content: [table]))

        let markdown = NativeEditorMarkdownParser.markdown(from: document.blocks)
        let imported = try #require(NativeEditorMarkdownParser.blocks(from: markdown).first?.rawNode)
        let text = imported.content?.first?.content?.first?.content?.first?.content?.first

        #expect(text?.text == "Risk")
        #expect(text?.marks == [mark])
    }

    @Test(arguments: [
        ("<details>", "</details>"),
        (#"<div data-type="callout">"#, "</div>"),
        ("<blockquote>", "</blockquote>")
    ])
    func veryDeepNestingKeepsItsText(_ opening: String, _ closing: String) {
        let depth = 400
        let openings = Array(repeating: opening, count: depth)
        let closings = Array(repeating: closing, count: depth)
        let lines = openings + ["innermost text"] + closings
        let blocks = NativeEditorMarkdownParser.blocks(from: lines.joined(separator: "\n"))
        let nodes = NativeEditorDocument.nodes(from: blocks)

        #expect(blocks.count == 1)
        #expect(NativeEditorDocument.plainText(in: nodes).contains("innermost text"))
    }

    @Test func textOnTheOpeningLineOfAContainerIsKept() throws {
        let block = try #require(NativeEditorMarkdownParser.blocks(from: """
        <div data-type="callout" data-callout-type="info"><p>First</p>
        <p>Second</p></div>
        """).first)

        #expect(block.rawNode?.content?.compactMap { $0.content?.first?.text } == ["First", "Second"])
    }
}
