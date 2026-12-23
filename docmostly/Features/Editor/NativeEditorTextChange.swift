import Foundation

/// What one edit did to a block's text, so input rules can tell the edit apart from text that was already there.
nonisolated struct NativeEditorTextChange {
    /// The text the edit left alone.
    let keptText: String
    /// Where the inserted text sits in the updated text. Empty for a deletion, at the point text was removed.
    private(set) var insertedRange: Range<Int>

    init?(previousText: String, updatedText: String) {
        guard let delta = NativeEditorTextDelta(previousText: previousText, updatedText: updatedText) else {
            return nil
        }

        let lowerBound = delta.replacedCharacterRange.lowerBound
        insertedRange = lowerBound..<(lowerBound + delta.replacement.count)
        keptText = NativeEditorTextDelta(
            replacedCharacterRange: delta.replacedCharacterRange,
            replacement: ""
        ).applying(to: previousText)
    }

    /// Whether the edit inserted part of `range`, or joined its two sides by deleting what was between them.
    func completes(_ range: Range<Int>) -> Bool {
        range.lowerBound < insertedRange.upperBound && insertedRange.lowerBound < range.upperBound
    }

    mutating func move(through replacements: [NativeEditorTextReplacement]) {
        insertedRange = NativeEditorTextReplacement.mappedRange(insertedRange, through: replacements)
    }
}
