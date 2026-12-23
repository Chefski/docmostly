import Foundation
import Testing
@testable import docmostly

@MainActor
struct NativeEditorTableCellTextEditTests {
    private static let bold = [ProseMirrorMark(type: "bold")]
    private static let link = [ProseMirrorMark(type: "link", attrs: [
        "href": .string("https://example.com"),
        "target": .string("_blank")
    ])]

    @Test func editingBoldTextKeepsTheMark() throws {
        let content = [paragraph([text("Status: "), text("Ready", Self.bold), text(" now")])]

        #expect(try edited(content, to: "Status: Ready! now") == [
            paragraph([text("Status: "), text("Ready!", Self.bold), text(" now")])
        ])
        #expect(try edited(content, to: "Status: Rdy now") == [
            paragraph([text("Status: "), text("Rdy", Self.bold), text(" now")])
        ])
        #expect(try edited(content, to: "Status: Done now") == [
            paragraph([text("Status: "), text("Done", Self.bold), text(" now")])
        ])
        #expect(try edited(content, to: "State: Ready now") == [
            paragraph([text("State: "), text("Ready", Self.bold), text(" now")])
        ])
    }

    @Test func editingAroundALinkKeepsItsAttributes() throws {
        let content = [paragraph([text("See "), text("the docs", Self.link), text(" first")])]

        #expect(try edited(content, to: "Read the docs first") == [
            paragraph([text("Read "), text("the docs", Self.link), text(" first")])
        ])
        #expect(try edited(content, to: "See the new docs first") == [
            paragraph([text("See "), text("the new docs", Self.link), text(" first")])
        ])
    }

    @Test func editingAroundAMentionKeepsIt() throws {
        let content = [paragraph([text("Ask "), mention, text(" today", Self.bold)])]

        #expect(try edited(content, to: "Ask @Alice tomorrow") == [
            paragraph([text("Ask "), mention, text(" tomorrow", Self.bold)])
        ])
        #expect(try edited(content, to: "Please ask @Alice today") == [
            paragraph([text("Please ask "), mention, text(" today", Self.bold)])
        ])
        // Next to a mention, new text takes the marks of the text on the other side of the caret.
        #expect(try edited([paragraph([mention, text(" today", Self.bold)])], to: "@Alice! today") == [
            paragraph([mention, text("! today", Self.bold)])
        ])
    }

    @Test func editingPartOfAMentionReplacesAllOfIt() throws {
        let content = [paragraph([text("Ask "), mention, text(" today")])]

        #expect(try edited(content, to: "Ask @Alic today") == [paragraph([text("Ask @Alic today")])])
        #expect(try edited(content, to: "Ask @Bob today") == [paragraph([text("Ask @Bob today")])])
        #expect(try edited(content, to: "Ask @Alxice today") == [paragraph([text("Ask @Alxice today")])])
        #expect(try edited(content, to: "Ask  today") == [paragraph([text("Ask  today")])])
    }

    @Test func editingOneParagraphLeavesTheOtherAlone() throws {
        let first = paragraph([text("First ", Self.bold), mention], id: "first", alignment: "center")
        let second = paragraph([text("Second")], id: "second", alignment: "right")

        #expect(try edited([first, second], to: "First @AliceSecond line") == [
            first,
            paragraph([text("Second line")], id: "second", alignment: "right")
        ])
        #expect(try edited([first, second], to: "The first @AliceSecond") == [
            paragraph([text("The first ", Self.bold), mention], id: "first", alignment: "center"),
            second
        ])
    }

    @Test func textTypedBetweenTwoParagraphsGoesToTheEndOfTheFirst() throws {
        #expect(try edited([paragraph([text("One")]), paragraph([text("Two")])], to: "One!Two") == [
            paragraph([text("One!")]), paragraph([text("Two")])
        ])
    }

    @Test func deletingAcrossParagraphsKeepsBoth() throws {
        #expect(try edited([paragraph([text("One")]), paragraph([text("Two", Self.bold)])], to: "Oo") == [
            paragraph([text("O")]), paragraph([text("o", Self.bold)])
        ])
    }

    @Test func replacingTextAcrossParagraphsIsRefused() throws {
        let viewModel = viewModel(content: [paragraph([text("One")]), paragraph([text("Two")])])
        let before = viewModel.document.proseMirrorDocument

        update(viewModel, to: "OXo")

        #expect(viewModel.document.proseMirrorDocument == before)
        #expect(viewModel.canUndo == false)
    }

    @Test func clearingOrReplacingAWholeCellLeavesOneParagraph() throws {
        let content = [paragraph([text("One", Self.bold)], id: "first"), paragraph([text("Two")], id: "second")]

        #expect(try edited(content, to: "") == [paragraph([], id: "first")])
        #expect(try edited(content, to: "New") == [paragraph([text("New", Self.bold)], id: "first")])
    }

    @Test func editsNeverTouchTheNeighboringCell() throws {
        let neighbor = [
            paragraph([text("Linked", Self.link), mention]),
            paragraph([text("Second", Self.bold)])
        ]
        for content in [[paragraph([text("Linked", Self.link)])], neighbor] {
            let viewModel = viewModel(content: [paragraph([text("Edit me")])], neighbor: content)

            update(viewModel, to: "Edited")

            #expect(try savedContent(of: 0, in: viewModel) == [paragraph([text("Edited")])])
            #expect(try savedContent(of: 1, in: viewModel) == content)
        }
    }

    @Test func consecutiveEditsBuildOnEachOtherAndUndoRestoresTheOriginal() throws {
        let content = [paragraph([text("Go", Self.bold), mention], id: "first"), paragraph([text("End")])]
        let viewModel = viewModel(content: content)

        update(viewModel, to: "Got@AliceEnd")
        update(viewModel, to: "Got @AliceEnd")
        update(viewModel, to: "Got @AliceEnd.")

        let expected = [paragraph([text("Got ", Self.bold), mention], id: "first"), paragraph([text("End.")])]
        #expect(try savedContent(of: 0, in: viewModel) == expected)
        let reloaded = NativeEditorDocument(proseMirrorDocument: viewModel.document.proseMirrorDocument)
        guard case .table(let table) = reloaded.blocks[0].kind else {
            Issue.record("Expected a table")
            return
        }
        #expect(table.rows[0].cells[0].plainText == "Got @AliceEnd.")

        for _ in 0..<3 {
            viewModel.undo()
        }
        #expect(try savedContent(of: 0, in: viewModel) == content)
    }

    @Test func lineBreaksAndEmojiKeepTheirPlace() throws {
        let lineBreak = ProseMirrorNode(type: "hardBreak")
        let content = [paragraph([text("👨‍👩‍👧 a", Self.bold), lineBreak, text("b")])]

        #expect(try edited(content, to: "👨‍👩‍👧 a\nbc") == [
            paragraph([text("👨‍👩‍👧 a", Self.bold), lineBreak, text("bc")])
        ])
        #expect(try edited(content, to: "👨‍👩‍👧 ax\nb") == [
            paragraph([text("👨‍👩‍👧 ax", Self.bold), lineBreak, text("b")])
        ])
        #expect(try edited([paragraph([text("ab")])], to: "a\nb") == [
            paragraph([text("a"), lineBreak, text("b")])
        ])
    }

    @Test func contentWithoutVisibleTextSurvivesEdits() throws {
        let unknown = ProseMirrorNode(type: "inlineWidget", attrs: ["key": .string("value")])
        let content = [paragraph([text("ab"), unknown, text("cd", [ProseMirrorMark(type: "sparkle")])])]

        #expect(try edited(content, to: "abcde") == [
            paragraph([text("ab"), unknown, text("cde", [ProseMirrorMark(type: "sparkle")])])
        ])
        #expect(try edited(content, to: "aXd") == [
            paragraph([text("a"), unknown, text("X"), text("d", [ProseMirrorMark(type: "sparkle")])])
        ])
    }

    private var mention: ProseMirrorNode {
        ProseMirrorNode(type: "mention", attrs: [
            "id": .string("mention-1"),
            "label": .string("Alice"),
            "entityType": .string("user"),
            "entityId": .string("user-1")
        ])
    }

    private func text(_ text: String, _ marks: [ProseMirrorMark]? = nil) -> ProseMirrorNode {
        ProseMirrorNode(type: "text", marks: marks, text: text)
    }

    private func paragraph(
        _ content: [ProseMirrorNode],
        id: String? = nil,
        alignment: String? = nil
    ) -> ProseMirrorNode {
        ProseMirrorNode(
            type: "paragraph",
            attrs: NativeEditorDocument.optionalAttrs(["id": id, "textAlign": alignment]),
            content: content
        )
    }

    private func edited(_ content: [ProseMirrorNode], to newText: String) throws -> [ProseMirrorNode] {
        let viewModel = viewModel(content: content)
        update(viewModel, to: newText)
        return try savedContent(of: 0, in: viewModel)
    }

    private func viewModel(
        content: [ProseMirrorNode],
        neighbor: [ProseMirrorNode] = []
    ) -> NativeRichEditorViewModel {
        let viewModel = NativeRichEditorViewModel(pageID: "page-1", initialTitle: "Page")
        viewModel.document = NativeEditorDocument(proseMirrorDocument: ProseMirrorDocument(content: [
            ProseMirrorNode(type: "table", content: [ProseMirrorNode(type: "tableRow", content: [
                ProseMirrorNode(type: "tableCell", content: content),
                ProseMirrorNode(type: "tableCell", content: neighbor)
            ])])
        ]))
        viewModel.resetEditingHistory()
        return viewModel
    }

    private func update(_ viewModel: NativeRichEditorViewModel, to text: String) {
        viewModel.updateTableCell(
            blockID: viewModel.document.blocks[0].id,
            rowIndex: 0,
            columnIndex: 0,
            text: text
        )
    }

    /// The nodes the table block holds for saving, before missing paragraph IDs are filled in.
    private func savedContent(of column: Int, in viewModel: NativeRichEditorViewModel) throws -> [ProseMirrorNode] {
        let table = try #require(viewModel.document.blocks[0].rawNode)
        return try #require(table.content?.first?.content?[column].content)
    }
}
