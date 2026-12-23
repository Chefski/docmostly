import Foundation

struct NativeEditorBlockRowActions {
    let select: () -> Void
    let showControls: () -> Void
    let insertBelow: () -> Void
    let delete: () -> Void
    let table: NativeEditorTableEditingActions
    let richBlock: NativeEditorRichBlockEditingActions
    let textInputFocusChanged: (Bool) -> Void
    let invalidateInlineTypingContext: () -> Void
    let moveBefore: (UUID) -> Void
    let splitBlock: (Range<Int>) -> Bool
    let insertHardBreak: (Range<Int>) -> Bool
    let mergeBlockBackward: () -> Bool
    let blockChanged: () -> Void
    let selectionChanged: () -> Void
    let dropText: (String) -> Bool
    let history: NativeEditorHistoryActions
}
