import Foundation
import SwiftUI
import Testing
@testable import docmostly

@MainActor
struct NativeEditorTaskShortcutTests {
    @Test(arguments: [("- [ ] ", false), ("- [x] ", true), ("- [X] ", true)])
    func checkboxTypedOneCharacterAtATimeMakesATask(shortcut: String, isChecked: Bool) {
        let viewModel = NativeEditorTypingFixture.viewModel(text: AttributedString(""))

        typeEachCharacter(of: shortcut, in: viewModel)
        #expect(viewModel.document.blocks[0].kind == .taskListItem(isChecked: isChecked))
        #expect(NativeEditorTypingFixture.plainText(in: viewModel).isEmpty)

        typeEachCharacter(of: "Buy milk", in: viewModel)
        #expect(viewModel.document.blocks[0].kind == .taskListItem(isChecked: isChecked))
        #expect(NativeEditorTypingFixture.plainText(in: viewModel) == "Buy milk")
    }

    @Test func undoReturnsToTheTextBeforeTheCheckboxWasCompleted() {
        let viewModel = NativeEditorTypingFixture.viewModel(text: AttributedString(""))
        typeEachCharacter(of: "- [ ] ", in: viewModel)

        viewModel.undo()

        #expect(viewModel.document.blocks[0].kind == .bulletListItem)
        #expect(NativeEditorTypingFixture.plainText(in: viewModel) == "[ ]")

        viewModel.redo()
        #expect(viewModel.document.blocks[0].kind == .taskListItem(isChecked: false))
    }

    @Test func checkboxBeforeExistingTextKeepsTheTextFormattingAndIndent() throws {
        var bold = AttributedString("milk")
        bold.inlinePresentationIntent = .stronglyEmphasized
        let viewModel = NativeEditorTypingFixture.viewModel(
            kind: .bulletListItem,
            text: AttributedString("Buy ") + bold
        )
        viewModel.document.blocks[0].indentLevel = 2
        viewModel.resetEditingHistory()
        placeCaret(at: 0, in: viewModel)

        typeEachCharacter(of: "[x] ", in: viewModel)

        #expect(viewModel.document.blocks[0].kind == .taskListItem(isChecked: true))
        #expect(viewModel.document.blocks[0].indentLevel == 2)
        #expect(NativeEditorTypingFixture.plainText(in: viewModel) == "Buy milk")
        #expect(viewModel.document.blocks[0].text.runs.contains {
            $0.inlinePresentationIntent == .stronglyEmphasized
        })
        #expect(try NativeEditorTypingFixture.caretOffset(in: viewModel) == 0)
    }

    @Test func convertedItemKeepsItsOtherContent() throws {
        let paragraphs = ["Buy milk", "Semi-skimmed"].map { text in
            ProseMirrorNode(
                type: "paragraph",
                attrs: ["id": .string(text)],
                content: [ProseMirrorNode(type: "text", text: text)]
            )
        }
        let viewModel = NativeRichEditorViewModel(pageID: "page-1", initialTitle: "Page")
        viewModel.document = NativeEditorDocument(proseMirrorDocument: ProseMirrorDocument(content: [
            ProseMirrorNode(type: "bulletList", content: [ProseMirrorNode(type: "listItem", content: paragraphs)])
        ]))
        viewModel.resetEditingHistory()
        viewModel.focus(blockID: viewModel.document.blocks[0].id)
        placeCaret(at: 0, in: viewModel)

        typeEachCharacter(of: "[ ] ", in: viewModel)

        let list = try #require(viewModel.document.proseMirrorDocument.content.first)
        #expect(list.type == "taskList")
        #expect(list.content?.first?.type == "taskItem")
        #expect(list.content?.first?.content == paragraphs)
    }

    @Test(arguments: [
        NativeEditorBlockKind.orderedListItem(ordinal: 1), .taskListItem(isChecked: true), .heading(level: 1),
        .blockquote, .codeBlock(language: nil)
    ])
    func checkboxChangesNoOtherKind(kind: NativeEditorBlockKind) {
        let viewModel = NativeEditorTypingFixture.viewModel(kind: kind, text: AttributedString(""))

        typeEachCharacter(of: "[ ] a", in: viewModel)

        #expect(viewModel.document.blocks[0].kind == kind)
        #expect(NativeEditorTypingFixture.plainText(in: viewModel) == "[ ] a")
    }

    @Test(arguments: ["# a", "> a", "1. a", "- a", "---", "```", "::: a", "a [ ] b"])
    func bulletsIgnoreEveryOtherShortcut(text: String) {
        let viewModel = NativeEditorTypingFixture.viewModel(kind: .bulletListItem, text: AttributedString(""))

        typeEachCharacter(of: text, in: viewModel)

        #expect(viewModel.document.blocks[0].kind == .bulletListItem)
        #expect(NativeEditorTypingFixture.plainText(in: viewModel) == text)
    }

    @Test func bulletThatAlreadyStartsWithACheckboxStaysABullet() {
        let viewModel = NativeEditorTypingFixture.viewModel(
            kind: .bulletListItem,
            text: AttributedString("[ ] literal")
        )

        NativeEditorTypingFixture.type("s", at: 11, in: viewModel)

        #expect(viewModel.document.blocks[0].kind == .bulletListItem)
        #expect(NativeEditorTypingFixture.plainText(in: viewModel) == "[ ] literals")
    }

    private func placeCaret(at offset: Int, in viewModel: NativeRichEditorViewModel) {
        viewModel.document.blocks[0].selection = NativeEditorCharacterRange.attributedSelection(
            for: offset..<offset,
            in: viewModel.document.blocks[0].text
        )
    }

    private func typeEachCharacter(of text: String, in viewModel: NativeRichEditorViewModel) {
        for character in text {
            let offset = (try? NativeEditorTypingFixture.caretOffset(in: viewModel)) ?? 0
            NativeEditorTypingFixture.type(String(character), at: offset, in: viewModel)
        }
    }
}
