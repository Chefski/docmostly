import Foundation

struct NativeEditorTextInputActions {
    let handleReturn: (Range<Int>) -> Bool
    let insertHardBreak: (Range<Int>) -> Bool
    let mergeBlockBackward: () -> Bool
    let history: NativeEditorHistoryActions
}

/// The page's undo history, for the system commands that act on the focused text view.
struct NativeEditorHistoryActions {
    let canUndo: () -> Bool
    let canRedo: () -> Bool
    let undo: () -> Void
    let redo: () -> Void
}

nonisolated enum NativeEditorReturnKeyBehavior: Equatable {
    case splitBlock
    case insertHardBreak

    static func resolve(
        kind: NativeEditorBlockKind,
        text: AttributedString,
        selection: Range<Int>
    ) -> Self {
        guard case .codeBlock = kind else { return .splitBlock }
        let safeSelection = NativeEditorCharacterRange.clamped(selection, count: text.characters.count)
        let exitsCodeBlock = safeSelection.isEmpty &&
            safeSelection.lowerBound == text.characters.count &&
            String(text.characters.suffix(2)) == "\n\n"
        return exitsCodeBlock ? .splitBlock : .insertHardBreak
    }
}
