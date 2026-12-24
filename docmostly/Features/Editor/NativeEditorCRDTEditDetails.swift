import Foundation

/// What the editor knows about an edit and its result does not show.
///
/// The runtime gives text the marks back that the editor cannot show. To do that it has to know which text stayed.
/// Usually the pages before and after tell. Where they do not, for example when one of two equal words was deleted, it
/// uses these details, and without them it leaves a mark out rather than put it on the wrong text.
nonisolated struct NativeEditorCRDTEditDetails: Encodable, Equatable, Sendable {
    /// Where an edit to a single range of one block ended.
    struct Caret: Encodable, Equatable, Sendable {
        /// Nil if the block is saved without an ID, such as code.
        let textBlockID: String?
        /// Counted as ProseMirror does: UTF-16 code units of text, and one for each inline node.
        let offset: Int
    }

    /// Set only if nothing but the text of this block changed. The other details are left out then.
    var caret: Caret?
    /// The IDs of all text blocks before the edit, in document order. The shared page may not have them yet.
    var previousTextBlockIDs: [String?]?
    /// New IDs that stand for a block that had another one before, by new ID.
    var renamedTextBlockIDs: [String: String] = [:]
    /// IDs made from a place inside a table or callout. After an edit another paragraph can have the same one.
    var generatedTextBlockIDs: [String] = []

    init(change: NativeEditorCRDTLocalChange) {
        if let caret = Self.caret(for: change) {
            self.caret = caret
            return
        }

        let previousBlocks = Dictionary(change.before.document.blocks.map { ($0.id, $0) }) { first, _ in first }
        let keptBlocks = change.after.document.blocks.filter { previousBlocks[$0.id] != nil }
        // Without a block in common the pages were not made from one another.
        guard keptBlocks.isEmpty == false else { return }

        let previousPage = change.before.document.proseMirrorDocument
        previousTextBlockIDs = NativeEditorDocument.textBlockIDs(in: previousPage.content)
        for block in keptBlocks {
            guard let previousBlock = previousBlocks[block.id], previousBlock != block else { continue }

            let previousID = NativeEditorDocument.textBlockID(of: previousBlock)
            if let id = NativeEditorDocument.textBlockID(of: block), let previousID, id != previousID {
                renamedTextBlockIDs[id] = previousID
            }
            generatedTextBlockIDs += NativeEditorDocument.generatedTextBlockIDs(in: previousBlock)
            generatedTextBlockIDs += NativeEditorDocument.generatedTextBlockIDs(in: block)
        }
    }

    private static func caret(for change: NativeEditorCRDTLocalChange) -> Caret? {
        guard
            let block = change.after.document.blocks.first(where: { $0.id == change.typedBlockID }),
            let selection = NativeEditorCharacterRange.characterRange(for: block.selection, in: block.text)
        else {
            return nil
        }

        let range = NativeEditorCharacterRange.attributedRange(for: 0..<selection.upperBound, in: block.text)
        let nodes = NativeEditorDocument.inlineNodes(from: AttributedString(block.text[range]))
        return Caret(
            textBlockID: NativeEditorDocument.textBlockID(of: block),
            offset: nodes.reduce(0) { $0 + ($1.text?.utf16.count ?? 1) }
        )
    }
}
