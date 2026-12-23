import Foundation
import SwiftUI

/// A rewrite of one range of a block's text, in character offsets.
nonisolated struct NativeEditorTextReplacement: Equatable, Sendable {
    let range: Range<Int>
    let text: String

    /// Moves an offset with the text around it. `replacements` must be in ascending order and must not overlap.
    static func mappedOffset(_ offset: Int, through replacements: [Self]) -> Int {
        var shift = 0
        for replacement in replacements {
            if offset >= replacement.range.upperBound {
                shift += replacement.text.count - replacement.range.count
            } else if offset > replacement.range.lowerBound {
                return replacement.range.lowerBound + shift + replacement.text.count
            } else {
                break
            }
        }
        return offset + shift
    }

    static func mappedRange(_ range: Range<Int>, through replacements: [Self]) -> Range<Int> {
        let lowerBound = mappedOffset(range.lowerBound, through: replacements)
        return lowerBound..<max(lowerBound, mappedOffset(range.upperBound, through: replacements))
    }
}

nonisolated extension NativeEditorBlock {
    /// Changes attributes without moving the selection. A selection only belongs to the exact text it was made for, so
    /// even a change that leaves the characters alone would otherwise send the caret to the end.
    mutating func updateAttributes(_ update: (inout AttributedString) -> Void) {
        let selectedRange = NativeEditorCharacterRange.characterRange(for: selection, in: text)
        update(&text)
        selection = selectedRange.map {
            NativeEditorCharacterRange.attributedSelection(for: $0, in: text)
        } ?? AttributedTextSelection()
    }

    /// Rewrites ranges of the text in place, so text outside them keeps its attributes. New text takes the attributes
    /// at the start of the range it replaces, and the selection moves with the text around it.
    ///
    /// `replacements` must be in ascending order and must not overlap.
    mutating func replaceText(_ replacements: [NativeEditorTextReplacement]) {
        guard replacements.isEmpty == false else { return }

        let selectedRange = NativeEditorCharacterRange.characterRange(for: selection, in: text)
        var result = AttributedString()
        var cursor = text.startIndex
        var cursorOffset = 0

        for replacement in replacements {
            let lowerBound = text.characters.index(cursor, offsetBy: replacement.range.lowerBound - cursorOffset)
            let upperBound = text.characters.index(lowerBound, offsetBy: replacement.range.count)
            result.append(text[cursor..<lowerBound])
            if replacement.text.isEmpty == false {
                let attributes = text[lowerBound..<upperBound].runs.first?.attributes ?? AttributeContainer()
                result.append(AttributedString(replacement.text, attributes: attributes))
            }
            cursor = upperBound
            cursorOffset = replacement.range.upperBound
        }
        result.append(text[cursor..<text.endIndex])

        text = result
        selection = selectedRange.map { range in
            NativeEditorCharacterRange.attributedSelection(
                for: NativeEditorTextReplacement.mappedRange(range, through: replacements),
                in: result
            )
        } ?? AttributedTextSelection()
    }
}
