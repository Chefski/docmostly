import Foundation
import SwiftUI
import Testing
@testable import docmostly

@MainActor
struct NativeEditorBlockDeletionTests {
    @Test func deletingTheOnlyBlockClearsPreservedContent() throws {
        let viewModel = NativeRichEditorViewModel(pageID: "page-1", initialTitle: "Page")
        viewModel.document = NativeEditorDocument(proseMirrorDocument: ProseMirrorDocument(content: [
            ProseMirrorNode(type: "paragraph", content: [
                ProseMirrorNode(type: "text", marks: [ProseMirrorMark(type: "sparkle")], text: "Unknown mark")
            ])
        ]))
        viewModel.resetEditingHistory()
        let block = viewModel.document.blocks[0]
        #expect(block.isEditable == false)

        let destination = viewModel.deleteBlock(block.id)

        #expect(destination == block.id)
        #expect(viewModel.activeBlockID == block.id)
        #expect(viewModel.document.blocks.count == 1)
        #expect(viewModel.document.blocks[0].isEditable)
        #expect(viewModel.document.proseMirrorDocument.content.first?.content?.isEmpty != false)

        viewModel.undo()
        let restored = try #require(viewModel.document.proseMirrorDocument.content.first?.content?.first)
        #expect(restored.text == "Unknown mark")
        #expect(restored.marks == [ProseMirrorMark(type: "sparkle")])
    }

    @Test func onlyTheActiveBlockReportsTypingMarks() {
        var bold = AttributedString("Bold")
        bold.inlinePresentationIntent = .stronglyEmphasized
        let blocks = (0..<2).map { _ in NativeEditorBlock(kind: .paragraph, text: bold, alignment: .left) }
        let viewModel = NativeRichEditorViewModel(pageID: "page-1", initialTitle: "Page")
        viewModel.document = NativeEditorDocument(blocks: blocks)

        #expect(viewModel.typingInlineMarks(for: blocks[0].id).isEmpty)

        viewModel.focus(blockID: blocks[0].id)

        #expect(viewModel.typingInlineMarks(for: blocks[0].id) == [.bold])
        #expect(viewModel.typingInlineMarks(for: blocks[1].id).isEmpty)
    }
}
