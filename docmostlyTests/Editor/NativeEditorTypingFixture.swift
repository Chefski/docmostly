import Foundation
import SwiftUI
import Testing
@testable import docmostly

/// Edits the first block the way a focused text view does.
@MainActor
enum NativeEditorTypingFixture {
    static func viewModel(
        kind: NativeEditorBlockKind = .paragraph,
        text: AttributedString,
        now: @escaping () -> ContinuousClock.Instant = { .now }
    ) -> NativeRichEditorViewModel {
        let block = NativeEditorBlock(kind: kind, text: text, alignment: .left)
        let viewModel = NativeRichEditorViewModel(pageID: "page-1", initialTitle: "Page", now: now)
        viewModel.document = NativeEditorDocument(blocks: [block])
        viewModel.resetEditingHistory()
        viewModel.focus(blockID: block.id)
        return viewModel
    }

    static func type(_ insertion: String, at offset: Int, in viewModel: NativeRichEditorViewModel) {
        replace(offset..<offset, with: insertion, in: viewModel)
    }

    static func replace(_ range: Range<Int>, with insertion: String, in viewModel: NativeRichEditorViewModel) {
        let block = viewModel.document.blocks[0]
        let delta = NativeEditorTextDelta(replacedCharacterRange: range, replacement: insertion)
        let caret = delta.insertionCharacterOffset
        viewModel.document.blocks[0] = NativeEditorTextBlockMutation.updating(
            block,
            authoritativeText: delta.applying(
                to: block.text,
                typingInlineMarks: viewModel.typingInlineMarks(for: block.id)
            ),
            characterSelection: caret..<caret
        )
        viewModel.handleDocumentChanged()
    }

    static func plainText(in viewModel: NativeRichEditorViewModel) -> String {
        String(viewModel.document.blocks[0].text.characters)
    }

    static func caretOffset(in viewModel: NativeRichEditorViewModel) throws -> Int {
        let block = viewModel.document.blocks[0]
        let range = try #require(NativeEditorCharacterRange.characterRange(for: block.selection, in: block.text))
        #expect(range.isEmpty)
        return range.lowerBound
    }
}
