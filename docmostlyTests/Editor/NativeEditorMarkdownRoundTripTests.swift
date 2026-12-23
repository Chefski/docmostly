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

    @Test(arguments: ["info", "note"])
    func calloutKeepsMarksAndStructure(style: String) {
        expectRoundTrip(node("callout", attrs: ["type": .string(style)], [
            paragraph([text("See "), link("docs", to: "https://example.com"), text(" and *literal* stars")]),
            node("bulletList", [
                node("listItem", [paragraph([text("one")]), node("bulletList", [
                    node("listItem", [paragraph([text("nested", "bold")])])
                ])]),
                node("listItem", [paragraph([text("two")])])
            ]),
            node("horizontalRule"),
            node("callout", attrs: ["type": .string("warning")], [paragraph([text("inner")])])
        ]))
    }

    @Test func plainCalloutKeepsTheShortForm() {
        let callout = node("callout", attrs: ["type": .string("info")], [paragraph([text("Check the plan")])])
        let document = NativeEditorDocument(proseMirrorDocument: ProseMirrorDocument(content: [callout]))

        #expect(NativeEditorMarkdownParser.markdown(from: document.blocks) == ":::info\nCheck the plan\n:::")
        expectRoundTrip(callout)
    }

    @Test func calloutTextWithMarkdownCharactersStaysLiteral() {
        expectRoundTrip(node("callout", attrs: ["type": .string("info")], [
            paragraph([text("2 * 3 * 4 and **not bold** or `code`")])
        ]))
    }

    @Test(arguments: [true, false])
    func detailsKeepSummaryBodyAndState(isOpen: Bool) {
        expectRoundTrip(node("details", attrs: ["open": .bool(isOpen)], [
            node("detailsSummary", [text("Release "), text("notes", "italic")]),
            node("detailsContent", [
                paragraph([text("First")]),
                node("codeBlock", attrs: ["language": .string("swift")], [text("let a_b = 1 < 2")]),
                node("details", attrs: ["open": .bool(false)], [
                    node("detailsSummary", [text("Inner")]),
                    node("detailsContent", [paragraph([text("Deep")])])
                ])
            ])
        ]))
        expectRoundTrip(node("details", attrs: ["open": .bool(isOpen)], [
            node("detailsSummary", [text("Plain")]),
            node("detailsContent", [paragraph([text("Body")])])
        ]))
    }

    @Test func columnsAndSyncedBlocksKeepTheirContent() {
        expectRoundTrip(node("columns", attrs: ["layout": .string("two_equal"), "widthMode": .string("normal")], [
            node("column", attrs: ["width": .int(1)], [paragraph([text("Bold", "bold"), text(" plan")])]),
            node("column", attrs: ["width": .int(1)], [
                node("taskList", [node("taskItem", attrs: ["checked": .bool(true)], [paragraph([text("Done")])])])
            ])
        ]))
        expectRoundTrip(node("transclusionSource", attrs: ["id": .string("synced")], [
            paragraph([text("See "), link("docs", to: "https://example.com")])
        ]))
    }

    @Test func tableInsideACalloutStaysATable() {
        expectRoundTrip(node("callout", attrs: ["type": .string("info")], [
            node("table", [
                node("tableRow", [node("tableHeader", [node("paragraph", [text("Name")])])]),
                node("tableRow", [node("tableCell", [node("paragraph", [text("Ada", "bold")])])])
            ])
        ]))
    }

    @Test func everyParagraphOfAQuoteIsCopied() throws {
        let quote = node("blockquote", [
            paragraph([text("First")]), paragraph([text("Second "), text("bold", "bold")])
        ])
        var document = NativeEditorDocument(proseMirrorDocument: ProseMirrorDocument(content: [quote]))
        document.blocks[0].text = AttributedString("Edited first")

        let markdown = NativeEditorMarkdownParser.markdown(from: document.blocks)
        #expect(markdown == "> Edited first\n> \n> Second **bold**")

        let imported = NativeEditorMarkdownParser.blocks(from: markdown)
        #expect(imported.map(\.kind) == [.blockquote])
        #expect(imported.first.map { String($0.text.characters) } == "Edited first\n\nSecond bold")
    }

    @Test func quoteWithOtherBlocksKeepsThem() {
        expectRoundTrip(node("blockquote", [
            paragraph([text("Steps")]),
            node("orderedList", [node("listItem", [paragraph([text("one")])])])
        ]))
    }

    @Test func quoteWithoutAParagraphKeepsItsContent() {
        let quote = node("blockquote", [
            node("bulletList", [node("listItem", [paragraph([text("one")])])]),
            node("orderedList", [node("listItem", [paragraph([text("two")])])])
        ])
        let blocks = NativeEditorDocument(proseMirrorDocument: ProseMirrorDocument(content: [quote])).blocks
        let pasted = NativeEditorMarkdownParser.blocks(from: NativeEditorMarkdownParser.markdown(from: blocks))

        #expect(pasted.map { $0.rawNode?.withoutNodeIDs } == [quote.withoutNodeIDs])
    }

    @Test func calloutTextThatLooksLikeItsEndStaysInside() {
        expectRoundTrip(node("callout", attrs: ["type": .string("info")], [
            paragraph([text("Before"), node("hardBreak"), text(":::"), node("hardBreak"), text("after")])
        ]))
    }

    @Test func everythingInAListItemIsCopiedAndStaysVisible() {
        let list = node("bulletList", [
            node("listItem", [
                paragraph([text("Install")]),
                paragraph([text("Read this first")]),
                node("codeBlock", attrs: ["language": .string("sh")], [text("npm i a_b\n\n- not a list")]),
                node("bulletList", [node("listItem", [paragraph([text("nested")])])])
            ]),
            node("listItem", [paragraph([text("Run")])])
        ])
        let document = NativeEditorDocument(proseMirrorDocument: ProseMirrorDocument(content: [list]))

        let markdown = NativeEditorMarkdownParser.markdown(from: document.blocks)
        let imported = NativeEditorMarkdownParser.blocks(from: markdown)

        #expect(imported.map(\.kind) == [
            .bulletListItem, .codeBlock(language: "sh"), .bulletListItem, .bulletListItem
        ])
        #expect(imported.map { String($0.text.characters) } == [
            "Install\n\nRead this first", "npm i a_b\n\n- not a list", "nested", "Run"
        ])
        #expect(imported.map(\.indentLevel) == [0, 0, 1, 0])
    }

    private func expectRoundTrip(_ node: ProseMirrorNode, sourceLocation: SourceLocation = #_sourceLocation) {
        let document = NativeEditorDocument(proseMirrorDocument: ProseMirrorDocument(content: [node]))
        expectSameContent(
            document,
            afterPasting: NativeEditorMarkdownParser.markdown(from: document.blocks),
            sourceLocation: sourceLocation
        )
    }

    private func paragraph(_ content: [ProseMirrorNode]) -> ProseMirrorNode {
        node("paragraph", attrs: ["id": .string("p")], content)
    }

    private func link(_ value: String, to href: String) -> ProseMirrorNode {
        ProseMirrorNode(
            type: "text",
            marks: [ProseMirrorMark(type: "link", attrs: ["href": .string(href)])],
            text: value
        )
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
        if node.type != "transclusionSource" {
            node.attrs?.removeValue(forKey: "id")
        }
        if node.attrs?.isEmpty == true {
            node.attrs = nil
        }
        node.content = node.content?.map(\.withoutNodeIDs)
        return node
    }
}
