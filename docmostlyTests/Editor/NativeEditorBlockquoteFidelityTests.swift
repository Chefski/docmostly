import Foundation
import SwiftUI
import Testing
@testable import docmostly

@MainActor
struct NativeEditorBlockquoteFidelityTests {
    @Test func preservesAdditionalBlockquoteContentWhenReencodingNativeEdits() throws {
        let trailingParagraph = ProseMirrorNode(
            type: "paragraph",
            attrs: ["id": .string("quote-paragraph-2")],
            content: [ProseMirrorNode(type: "text", text: "Follow-up quote")]
        )
        let original = ProseMirrorDocument(content: [
            ProseMirrorNode(
                type: "blockquote",
                attrs: ["dataKind": .string("annotation")],
                content: [
                    ProseMirrorNode(
                        type: "paragraph",
                        attrs: ["id": .string("quote-paragraph-1")],
                        content: [ProseMirrorNode(type: "text", text: "Original quote")]
                    ),
                    trailingParagraph
                ]
            )
        ])
        var document = NativeEditorDocument(proseMirrorDocument: original)

        document.blocks[0].text = AttributedString("Edited quote")

        let encodedBlockquote = try #require(document.proseMirrorDocument.content.first)
        let encodedContent = try #require(encodedBlockquote.content)
        #expect(encodedBlockquote.attrs?["dataKind"] == .string("annotation"))
        #expect(encodedContent.count == 2)
        #expect(encodedContent[0].attrs?["id"] == .string("quote-paragraph-1"))
        #expect(encodedContent[0].content?.first?.text == "Edited quote")
        #expect(encodedContent[1] == trailingParagraph)
    }

    @Test(arguments: [
        [Self.list(["One", "Two"])],
        [ProseMirrorNode(type: "heading", attrs: ["level": .int(2)], content: [Self.text("Title")])],
        [Self.image, Self.list(["One"])]
    ])
    func keepsAQuoteThatDoesNotStartWithAParagraph(content: [ProseMirrorNode]) {
        let original = ProseMirrorDocument(content: [ProseMirrorNode(type: "blockquote", content: content)])

        #expect(NativeEditorDocument(proseMirrorDocument: original).proseMirrorDocument == original)
    }

    /// Its text comes from the list, so there is nothing an edit could be saved to.
    @Test func aQuoteThatHoldsOnlyAListIsShownButCannotBeEdited() {
        let quote = ProseMirrorNode(type: "blockquote", content: [Self.list(["One", "Two"]), Self.image])
        let document = NativeEditorDocument(proseMirrorDocument: ProseMirrorDocument(content: [quote]))

        #expect(String(document.blocks[0].text.characters) == "One\nTwo")
        #expect(document.blocks[0].isEditable == false)
    }

    @Test(arguments: [nil, [], [ProseMirrorNode(type: "paragraph")]] as [[ProseMirrorNode]?])
    func anEmptyQuoteCanBeEdited(content: [ProseMirrorNode]?) {
        let quote = ProseMirrorNode(type: "blockquote", content: content)
        var document = NativeEditorDocument(proseMirrorDocument: ProseMirrorDocument(content: [quote]))
        #expect(document.blocks[0].isEditable)

        document.blocks[0].text = AttributedString("Text")

        let paragraph = document.proseMirrorDocument.content.first?.content?.first
        #expect(paragraph?.type == "paragraph")
        #expect(paragraph?.content == [Self.text("Text")])
    }

    nonisolated private static let image = ProseMirrorNode(type: "image", attrs: ["src": .string("/api/files/1/a.png")])

    nonisolated private static func text(_ text: String) -> ProseMirrorNode {
        ProseMirrorNode(type: "text", text: text)
    }

    nonisolated private static func list(_ items: [String]) -> ProseMirrorNode {
        ProseMirrorNode(type: "bulletList", content: items.map { item in
            ProseMirrorNode(type: "listItem", content: [
                ProseMirrorNode(type: "paragraph", content: [text(item)])
            ])
        })
    }
}
