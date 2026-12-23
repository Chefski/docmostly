import Foundation
import Testing
@testable import docmostly

@MainActor
struct NativeEditorNestedEditorTests {
    @Test func theViewModelIsCreatedOnce() {
        let editor = NativeEditorNestedEditor()
        let blockID = UUID()

        let viewModel = editor.viewModel(blockID: blockID, content: [paragraph("Inside")])

        #expect(editor.viewModel(blockID: blockID, content: [paragraph("Later")]) === viewModel)
        #expect(NativeEditorTypingFixture.plainText(in: viewModel) == "Inside")
    }

    @Test func undoGoesBackToTheOriginalContentAndNoFurther() {
        let editor = NativeEditorNestedEditor()
        let viewModel = editor.viewModel(blockID: UUID(), content: [paragraph("Inside")])
        #expect(viewModel.canUndo == false)

        viewModel.focus(blockID: viewModel.document.blocks[0].id)
        NativeEditorTypingFixture.type("!", at: 6, in: viewModel)
        #expect(NativeEditorTypingFixture.plainText(in: viewModel) == "Inside!")

        viewModel.undo()

        #expect(NativeEditorTypingFixture.plainText(in: viewModel) == "Inside")
        #expect(viewModel.canUndo == false)
    }

    @Test func undoCannotOverwriteContentThatCameFromElsewhere() {
        let editor = NativeEditorNestedEditor()
        let viewModel = editor.viewModel(blockID: UUID(), content: [paragraph("Inside")])
        viewModel.focus(blockID: viewModel.document.blocks[0].id)
        NativeEditorTypingFixture.type("!", at: 6, in: viewModel)

        editor.reload([paragraph("From a collaborator")])
        viewModel.undo()

        #expect(NativeEditorTypingFixture.plainText(in: viewModel) == "From a collaborator")
    }

    @Test func onlyEditsMadeHereAreStoredInThePage() throws {
        let editor = NativeEditorNestedEditor()
        let content = [paragraph("Inside")]
        let viewModel = editor.viewModel(blockID: UUID(), content: content)
        #expect(viewModel.document.proseMirrorDocument.content != content, "Loading adds missing node IDs")
        #expect(editor.editedContent(comparedTo: content) == nil)

        viewModel.focus(blockID: viewModel.document.blocks[0].id)
        NativeEditorTypingFixture.type("!", at: 6, in: viewModel)
        let edited = try #require(editor.editedContent(comparedTo: content))
        #expect(edited.first?.content?.first?.text == "Inside!")

        viewModel.undo()
        let undone = try #require(editor.editedContent(comparedTo: edited), "Undoing is an edit too")
        #expect(undone.first?.content?.first?.text == "Inside")

        editor.reload([paragraph("From undo on the page")])
        #expect(editor.editedContent(comparedTo: [paragraph("From undo on the page")]) == nil)
    }

    private func paragraph(_ text: String) -> ProseMirrorNode {
        ProseMirrorNode(type: "paragraph", content: [ProseMirrorNode(type: "text", text: text)])
    }
}
