import Foundation

nonisolated enum NativeEditorSlashMenuPolicy {
    /// Whether a slash before the caret can start a command. In "either / or" the space after it says it does not.
    static func offersCommands(in block: NativeEditorBlock) -> Bool {
        let caret = NativeEditorCharacterRange.characterRange(for: block.selection, in: block.text)?.lowerBound
        let textBeforeCaret = String(block.text.characters).prefix(caret ?? Int.max)
        guard let slashIndex = textBeforeCaret.lastIndex(of: "/") else { return false }
        return textBeforeCaret[slashIndex...].dropFirst().first?.isWhitespace != true
    }
}
