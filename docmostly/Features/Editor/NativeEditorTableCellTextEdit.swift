import Foundation

/// One change to the visible text of a table cell, mapped onto the paragraphs that hold the text.
///
/// Works on the saved nodes, so everything outside the change keeps its marks and attributes, including ones the editor
/// does not know. Offsets count Unicode scalars in the text of all paragraphs together, because a character on screen
/// can span two nodes.
nonisolated struct NativeEditorTableCellTextEdit {
    /// An inline node and the text it shows. Mentions and other atoms can only be kept or removed whole.
    private struct Piece {
        let node: ProseMirrorNode
        let range: Range<Int>

        var isText: Bool {
            node.type == "text"
        }

        var isAtom: Bool {
            isText == false && node.type != "hardBreak"
        }
    }

    private struct Paragraph {
        let node: ProseMirrorNode
        let pieces: [Piece]
        let range: Range<Int>
    }

    private let paragraphs: [Paragraph]
    private let textCount: Int
    private let replacedRange: Range<Int>
    private let insertedText: String

    /// Returns nil when the text does not change, or does not match the paragraphs.
    init?(paragraphs nodes: [ProseMirrorNode], text: String, newText: String) {
        guard let delta = NativeEditorTextDelta(previousText: text, updatedText: newText) else { return nil }

        let paragraphs = Self.paragraphs(from: nodes)
        let scalars = Array(text.unicodeScalars)
        guard paragraphs.last?.range.upperBound == scalars.count else { return nil }

        let start = text.index(text.startIndex, offsetBy: delta.replacedCharacterRange.lowerBound)
        let end = text.index(text.startIndex, offsetBy: delta.replacedCharacterRange.upperBound)
        let lowerBound = text.unicodeScalars.distance(from: text.startIndex, to: start)
        let upperBound = text.unicodeScalars.distance(from: text.startIndex, to: end)

        // A mention cannot be partly edited. Replace all of it with the text that is now in its place.
        let editedAtoms = paragraphs.flatMap(\.pieces).filter {
            $0.isAtom && $0.range.lowerBound < upperBound && lowerBound < $0.range.upperBound
        }
        let expandedLowerBound = min(lowerBound, editedAtoms.first?.range.lowerBound ?? lowerBound)
        let expandedUpperBound = max(upperBound, editedAtoms.last?.range.upperBound ?? upperBound)

        self.paragraphs = paragraphs
        textCount = scalars.count
        replacedRange = expandedLowerBound..<expandedUpperBound
        insertedText = Self.string(scalars[expandedLowerBound..<lowerBound]) + delta.replacement +
            Self.string(scalars[upperBound..<expandedUpperBound])
    }

    /// The paragraphs after the edit, or nil when it is unclear which paragraph the new text belongs to.
    ///
    /// Text typed where two paragraphs meet goes to the end of the first one. Deleting across paragraphs shortens each
    /// of them. Replacing all of the text leaves a single paragraph.
    func editedParagraphs() -> [ProseMirrorNode]? {
        if replacedRange.isEmpty == false, replacedRange == 0..<textCount {
            let marks = insertionMarks(in: paragraphs.flatMap(\.pieces))
            let emptied = paragraphs.dropFirst().map { edited($0) }.filter { $0.content?.isEmpty == false }
            return paragraphs.prefix(1).map { edited($0, inserting: insertedText, marks: marks) } + emptied
        }

        if let target = paragraphs.firstIndex(where: {
            $0.range.lowerBound <= replacedRange.lowerBound && replacedRange.upperBound <= $0.range.upperBound
        }) {
            var nodes = paragraphs.map(\.node)
            nodes[target] = edited(
                paragraphs[target],
                inserting: insertedText,
                marks: insertionMarks(in: paragraphs[target].pieces)
            )
            return nodes
        }

        guard insertedText.isEmpty else { return nil }
        return paragraphs.map { paragraph in
            paragraph.range.overlaps(replacedRange) ? edited(paragraph) : paragraph.node
        }
    }

    private func edited(
        _ paragraph: Paragraph,
        inserting text: String = "",
        marks: [ProseMirrorMark]? = nil
    ) -> ProseMirrorNode {
        var leading: [ProseMirrorNode] = []
        var trailing: [ProseMirrorNode] = []

        for piece in paragraph.pieces {
            if piece.isText {
                let scalars = Array((piece.node.text ?? "").unicodeScalars)
                let leadingCount = min(max(replacedRange.lowerBound - piece.range.lowerBound, 0), scalars.count)
                let removedEnd = min(max(replacedRange.upperBound - piece.range.lowerBound, 0), scalars.count)
                leading += Self.textNodes(like: piece.node, text: Self.string(scalars[..<leadingCount]))
                trailing += Self.textNodes(like: piece.node, text: Self.string(scalars[removedEnd...]))
            } else if piece.range.upperBound <= replacedRange.lowerBound {
                leading.append(piece.node)
            } else if piece.range.lowerBound >= replacedRange.upperBound {
                trailing.append(piece.node)
            } else if piece.range.isEmpty {
                // Nobody can see this node, so the edit cannot have meant to remove it.
                leading.append(piece.node)
            }
        }

        let inserted = NativeEditorDocument.inlineNodes(from: AttributedString(text)).map { node in
            var node = node
            if node.type == "text" {
                node.marks = marks
            }
            return node
        }

        var node = paragraph.node
        node.content = Self.joiningEqualText(leading + inserted + trailing)
        return node
    }

    /// The marks new text takes, chosen as they are for typing in a paragraph: from the first replaced character, or
    /// else from the character before the caret, or else from the one after it. Atoms pass on no marks.
    private func insertionMarks(in pieces: [Piece]) -> [ProseMirrorMark]? {
        let offset = replacedRange.lowerBound
        let replaced = replacedRange.isEmpty ? nil : pieces.first { $0.range.contains(offset) }
        let preceding = pieces.last { $0.range.lowerBound < offset && offset <= $0.range.upperBound }
        let following = pieces.first { $0.range.contains(replacedRange.upperBound) }
        return [replaced, preceding, following].lazy.compactMap(\.self).first { $0.isAtom == false }?.node.marks
    }

    private static func paragraphs(from nodes: [ProseMirrorNode]) -> [Paragraph] {
        var offset = 0
        return nodes.map { node in
            let start = offset
            let pieces = (node.content ?? []).map { child in
                let count = NativeEditorDocument.inlineContent(from: child).plainText.unicodeScalars.count
                defer { offset += count }
                return Piece(node: child, range: offset..<(offset + count))
            }
            return Paragraph(node: node, pieces: pieces, range: start..<offset)
        }
    }

    private static func string(_ scalars: ArraySlice<Unicode.Scalar>) -> String {
        String(String.UnicodeScalarView(scalars))
    }

    private static func textNodes(like node: ProseMirrorNode, text: String) -> [ProseMirrorNode] {
        guard text.isEmpty == false else { return [] }
        var node = node
        node.text = text
        return [node]
    }

    private static func joiningEqualText(_ nodes: [ProseMirrorNode]) -> [ProseMirrorNode] {
        nodes.reduce(into: []) { result, node in
            guard
                let last = result.last,
                last.type == "text",
                node.type == "text",
                last.attrs == node.attrs,
                last.marks ?? [] == node.marks ?? []
            else {
                result.append(node)
                return
            }
            result[result.count - 1].text = (last.text ?? "") + (node.text ?? "")
        }
    }
}

nonisolated extension NativeEditorTableCell {
    /// The cell with its visible text changed to `newText`, keeping all formatting outside the change.
    ///
    /// Returns nil when nothing changes, or when the change cannot be made without losing or moving other content.
    func changingText(to newText: String) -> NativeEditorTableCell? {
        guard allowsTextEditing else { return nil }

        let content = NativeEditorTableNodeFactory.cellNode(from: self).content ?? []
        let paragraphs = content.isEmpty ? [ProseMirrorNode(type: "paragraph")] : content
        guard
            let edit = NativeEditorTableCellTextEdit(paragraphs: paragraphs, text: plainText, newText: newText),
            let editedParagraphs = edit.editedParagraphs()
        else {
            return nil
        }

        var cell = self
        cell.setContent(editedParagraphs)
        return cell.plainText == newText ? cell : nil
    }

    /// Replaces the content along with the text and preserved nodes derived from it, so none of them can go stale.
    private mutating func setContent(_ content: [ProseMirrorNode]) {
        let inlineContent = NativeEditorDocument.inlineContent(from: content)
        plainText = inlineContent.plainText
        self.inlineContent = inlineContent.preservedForTableCell
        preservedContent = NativeEditorDocument.preservedTableCellContent(from: content, inlineContent: inlineContent)
    }
}
