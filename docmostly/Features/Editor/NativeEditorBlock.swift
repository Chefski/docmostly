import Foundation
import SwiftUI

nonisolated struct NativeEditorBlock: Identifiable, Equatable {
    let id: UUID
    var kind: NativeEditorBlockKind
    var text: AttributedString
    var alignment: NativeEditorTextAlignment
    var indentLevel: Int
    var selection: AttributedTextSelection
    var inlineContent: [NativeEditorInlineContent]?
    var rawNode: ProseMirrorNode?

    init(
        id: UUID = UUID(),
        kind: NativeEditorBlockKind,
        text: AttributedString,
        alignment: NativeEditorTextAlignment,
        indentLevel: Int = 0,
        selection: AttributedTextSelection = AttributedTextSelection(),
        inlineContent: [NativeEditorInlineContent]? = nil,
        rawNode: ProseMirrorNode? = nil
    ) {
        self.id = id
        self.kind = kind
        self.text = text
        self.alignment = alignment
        self.indentLevel = indentLevel
        self.selection = selection
        self.inlineContent = inlineContent
        self.rawNode = rawNode
    }

    var isEditable: Bool {
        kind.isEditable && inlineContent == nil && isQuoteWithoutText == false
    }

    /// Whether this is a quote that holds only other blocks, such as a list. It shows their text, and saving an edit to
    /// that text would lose the blocks.
    private var isQuoteWithoutText: Bool {
        guard kind == .blockquote, let rawNode, rawNode.type == "blockquote", rawNode.content?.isEmpty == false else {
            return false
        }
        return NativeEditorDocument.firstTextContainer(in: rawNode) == nil
    }

    static func == (lhs: NativeEditorBlock, rhs: NativeEditorBlock) -> Bool {
        lhs.id == rhs.id &&
            lhs.kind == rhs.kind &&
            lhs.text == rhs.text &&
            lhs.alignment == rhs.alignment &&
            lhs.indentLevel == rhs.indentLevel &&
            lhs.inlineContent == rhs.inlineContent &&
            lhs.rawNode == rhs.rawNode
    }
}
