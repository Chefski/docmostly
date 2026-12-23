import Foundation
import Testing
@testable import docmostly

@MainActor
struct NativeUnsupportedMarkdownTests {
    @Test func markdownExportPreservesUnsupportedRawBlockAsDocmostHTML() {
        let rawNode = ProseMirrorNode(
            type: "bookmark",
            attrs: [
                "title": .string("Spec"),
                "url": .string("https://example.com/spec")
            ],
            content: [
                ProseMirrorNode(
                    type: "paragraph",
                    content: [ProseMirrorNode(type: "text", text: "Spec")]
                )
            ]
        )
        let block = NativeEditorBlock(
            kind: .unsupported(type: "bookmark"),
            text: AttributedString("Unsupported bookmark block"),
            alignment: .left,
            rawNode: rawNode
        )

        #expect(NativeEditorMarkdownParser.markdown(from: [block]) == #"""
        <div data-type="bookmark" data-title="Spec" data-url="https://example.com/spec"><p>Spec</p></div>
        """#)
    }

    @Test func markdownImportPreservesGenericDocmostDataTypeHTMLAsUnsupportedRawBlock() throws {
        let block = try #require(NativeEditorMarkdownParser.blocks(from: #"""
        <div data-type="bookmark" data-title="Spec" data-url="https://example.com/spec"><p>Spec</p></div>
        """#).first)

        guard case .unsupported(let type) = block.kind else {
            Issue.record("Expected unknown Docmost data-type HTML to import as an unsupported raw block.")
            return
        }

        #expect(type == "bookmark")
        #expect(block.rawNode?.type == "bookmark")
        #expect(block.rawNode?.attrs?["title"] == .string("Spec"))
        #expect(block.rawNode?.attrs?["url"] == .string("https://example.com/spec"))
        #expect(block.rawNode?.content?.first?.type == "paragraph")
        #expect(block.rawNode?.content?.first?.content?.first?.text == "Spec")
    }

    @Test func unsupportedDocmostHTMLMapsKebabDataAttributesToProseMirrorKeys() throws {
        let block = try #require(NativeEditorMarkdownParser.blocks(from: #"""
        <div data-type="bookmark" data-attachment-id="attachment-1"
        data-source-page-id="source-page-1"><p>Spec</p></div>
        """#).first)

        guard case .unsupported(let type) = block.kind else {
            Issue.record("Expected unknown Docmost data-type HTML to import as an unsupported raw block.")
            return
        }

        #expect(type == "bookmark")
        #expect(block.rawNode?.attrs?["attachmentId"] == .string("attachment-1"))
        #expect(block.rawNode?.attrs?["sourcePageId"] == .string("source-page-1"))
        #expect(block.rawNode?.attrs?["attachment-id"] == nil)
        #expect(block.rawNode?.attrs?["source-page-id"] == nil)
    }

    @Test func openingTagThatNeverClosesStaysText() {
        let lines = ["<div class=\"note\""] + (1...300).map { "Line \($0) of the note" }
        let blocks = NativeEditorMarkdownParser.blocks(from: lines.joined(separator: "\n"))

        #expect(blocks.map(\.kind) == [.paragraph])
        #expect(blocks.first.map { String($0.text.characters) } == lines.joined(separator: "\n"))
    }

    @Test func openingTagDoesNotContinuePastBlankLine() {
        let blocks = NativeEditorMarkdownParser.blocks(from: """
        <div data-type="bookmark"

        Keep 2 > 1 as text
        </div>
        """)

        #expect(blocks.first?.kind == .paragraph)
        #expect(blocks.contains { String($0.text.characters).contains("Keep 2 > 1 as text") })
    }

    @Test func unsupportedRawBlockExportsProseMirrorKeysAsDocmostDataAttributes() {
        let rawNode = ProseMirrorNode(
            type: "bookmark",
            attrs: [
                "attachmentId": .string("attachment-1"),
                "sourcePageId": .string("source-page-1")
            ],
            content: [
                ProseMirrorNode(
                    type: "paragraph",
                    content: [ProseMirrorNode(type: "text", text: "Spec")]
                )
            ]
        )
        let block = NativeEditorBlock(
            kind: .unsupported(type: "bookmark"),
            text: AttributedString("Unsupported bookmark block"),
            alignment: .left,
            rawNode: rawNode
        )

        let expectedMarkdown = #"<div data-type="bookmark" data-attachment-id="attachment-1" "# +
            #"data-source-page-id="source-page-1"><p>Spec</p></div>"#

        #expect(NativeEditorMarkdownParser.markdown(from: [block]) == expectedMarkdown)
    }
}
