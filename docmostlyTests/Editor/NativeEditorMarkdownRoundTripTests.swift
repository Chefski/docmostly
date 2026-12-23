import Foundation
import Testing
@testable import docmostly

/// Copy Markdown followed by paste, on documents shaped like the ones Docmost stores.
@MainActor
struct NativeEditorMarkdownRoundTripTests {
    @Test func blocksWithOnlyAnIDExportAsPlainMarkdown() {
        let document = NativeEditorDocument(proseMirrorDocument: ProseMirrorDocument(content: [
            node("heading", attrs: ["id": .string("h1"), "level": .int(2)], [text("Plan")]),
            node("paragraph", attrs: ["id": .string("p1")], [
                text("Ship "), text("fast", "bold"), text(", "), text("safe", "italic"), text(", "),
                text("old", "strike"), text(" and "), text("x_y", "code"), text(" at 2 * 3 * 4 <b>")
            ])
        ]))

        let markdown = NativeEditorMarkdownParser.markdown(from: document.blocks)

        #expect(markdown == """
        ## Plan
        Ship **fast**, *safe*, ~~old~~ and `x_y` at 2 \\* 3 \\* 4 \\<b>
        """)
        expectSameContent(document, afterPasting: markdown)
    }

    @Test func alignedParagraphKeepsMarksLineBreaksAndLiteralText() {
        let document = NativeEditorDocument(proseMirrorDocument: ProseMirrorDocument(content: [
            node("paragraph", attrs: ["id": .string("p1"), "textAlign": .string("center")], [
                text("a_b_c 2 * 3 * 4 "),
                text("both", "bold", "underline"),
                node("hardBreak"),
                text("next line, "),
                ProseMirrorNode(
                    type: "text",
                    marks: [
                        ProseMirrorMark(type: "bold"),
                        ProseMirrorMark(type: "link", attrs: ["href": .string("https://example.com")])
                    ],
                    text: "linked"
                ),
                text(" "),
                node("mathInline", attrs: ["text": .string("a < b")]),
                text(" "),
                node("status", attrs: ["text": .string("In `review`"), "color": .string("green")])
            ])
        ]))

        let markdown = NativeEditorMarkdownParser.markdown(from: document.blocks)

        #expect(markdown.contains("\n") == false)
        expectSameContent(document, afterPasting: markdown)
    }

    @Test func adjacentParagraphsAndQuotesStaySeparate() {
        let blocks = [
            NativeEditorBlock(kind: .paragraph, text: AttributedString("First para"), alignment: .left),
            NativeEditorBlock(kind: .paragraph, text: AttributedString("Second para"), alignment: .left),
            NativeEditorBlock(kind: .blockquote, text: AttributedString("One quote"), alignment: .left),
            NativeEditorBlock(kind: .blockquote, text: AttributedString("Another quote"), alignment: .left),
            NativeEditorBlock(kind: .paragraph, text: AttributedString("Aligned"), alignment: .right),
            NativeEditorBlock(kind: .paragraph, text: AttributedString("Also aligned"), alignment: .right)
        ]

        let markdown = NativeEditorMarkdownParser.markdown(from: blocks)
        let imported = NativeEditorMarkdownParser.blocks(from: markdown)

        #expect(markdown == """
        First para

        Second para
        > One quote

        > Another quote
        <p style="text-align: right">Aligned</p>

        <p style="text-align: right">Also aligned</p>
        """)
        #expect(imported.map(\.kind) == blocks.map(\.kind))
        #expect(imported.map { String($0.text.characters) } == blocks.map { String($0.text.characters) })
        #expect(imported.map(\.alignment) == blocks.map(\.alignment))
    }

    @Test func dividerAfterTextIsNotAHeadingUnderline() {
        let blocks = [
            NativeEditorBlock(kind: .paragraph, text: AttributedString("Above"), alignment: .left),
            NativeEditorBlock(kind: .divider, text: AttributedString("Divider"), alignment: .left),
            NativeEditorBlock(kind: .paragraph, text: AttributedString("Below"), alignment: .left)
        ]

        let markdown = NativeEditorMarkdownParser.markdown(from: blocks)

        #expect(markdown == "Above\n\n---\nBelow")
        #expect(NativeEditorMarkdownParser.blocks(from: markdown).map(\.kind) == [.paragraph, .divider, .paragraph])
    }

    @Test func textAfterATableDoesNotBecomeARow() {
        let table = NativeEditorTable(rows: [
            NativeEditorTableRow(cells: [
                NativeEditorTableCell(plainText: "Name", isHeader: true, backgroundColorName: nil)
            ]),
            NativeEditorTableRow(cells: [
                NativeEditorTableCell(plainText: "Ada", isHeader: false, backgroundColorName: nil)
            ])
        ])
        let blocks = [
            NativeEditorBlock(kind: .table(table), text: AttributedString("Table"), alignment: .left),
            NativeEditorBlock(kind: .paragraph, text: AttributedString("this | that"), alignment: .left)
        ]

        let imported = NativeEditorMarkdownParser.blocks(from: NativeEditorMarkdownParser.markdown(from: blocks))

        #expect(imported.count == 2)
        #expect(imported.last?.kind == .paragraph)
        #expect(imported.last.map { String($0.text.characters) } == "this | that")
    }

    @Test func consecutiveHTMLParagraphsImportAsSeparateBlocks() {
        let blocks = NativeEditorMarkdownParser.blocks(from: """
        <p id="one">Hello <strong>there</strong></p>
        <p id="two">Again</p>
        ---
        """)

        #expect(blocks.map(\.kind) == [.paragraph, .paragraph, .divider])
        #expect(blocks.prefix(2).map { String($0.text.characters) } == ["Hello there", "Again"])
        #expect(blocks[0].text.runs.contains { $0.inlinePresentationIntent == .stronglyEmphasized })
    }

    private func expectSameContent(
        _ document: NativeEditorDocument,
        afterPasting markdown: String,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        let pasted = NativeEditorDocument(blocks: NativeEditorMarkdownParser.blocks(from: markdown))
        #expect(
            pasted.proseMirrorDocument.content.map(\.withoutNodeIDs) ==
                document.proseMirrorDocument.content.map(\.withoutNodeIDs),
            sourceLocation: sourceLocation
        )
    }

    private func node(
        _ type: String,
        attrs: [String: ProseMirrorJSONValue]? = nil,
        _ content: [ProseMirrorNode]? = nil
    ) -> ProseMirrorNode {
        ProseMirrorNode(type: type, attrs: attrs, content: content)
    }

    private func text(_ value: String, _ marks: String...) -> ProseMirrorNode {
        ProseMirrorNode(
            type: "text",
            marks: marks.isEmpty ? nil : marks.map { ProseMirrorMark(type: $0) },
            text: value
        )
    }
}

private extension ProseMirrorNode {
    /// Pasting assigns new node ids, so they are not part of the comparison.
    var withoutNodeIDs: ProseMirrorNode {
        var node = self
        node.attrs?.removeValue(forKey: "id")
        if node.attrs?.isEmpty == true {
            node.attrs = nil
        }
        node.content = node.content?.map(\.withoutNodeIDs)
        return node
    }
}
