#if os(iOS)
import UIKit

@MainActor
final class NativeEditorUITextView: UITextView {
    var requestsFirstResponder = false
    var shiftReturnAction: (() -> Void)?
    var backspaceAtStartAction: (() -> Bool)?
    var compositionEndedAction: (() -> Void)?
    var renderedRemotePresenceSegments: [NativeEditorRemotePresenceSegment] = []
    var remotePresenceOverlayViews: [UIView] = []
    var remotePresenceRenderingIsInvalid = true

    let pageUndoManager = NativeEditorPageUndoManager()

    /// Shake, the three-finger gestures, and the system undo shortcuts ask the first responder for its undo manager.
    override var undoManager: UndoManager? {
        pageUndoManager
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layoutRemotePresenceOverlays()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        requestFirstResponderIfPossible()
    }

    func requestFirstResponderIfPossible() {
        guard requestsFirstResponder, window != nil, isFirstResponder == false else { return }
        becomeFirstResponder()
    }

    override var keyCommands: [UIKeyCommand]? {
        var commands = super.keyCommands ?? []
        let shiftReturn = UIKeyCommand(
            input: "\r",
            modifierFlags: .shift,
            action: #selector(handleShiftReturn)
        )
        shiftReturn.wantsPriorityOverSystemBehavior = true
        commands.append(shiftReturn)
        return commands
    }

    override func deleteBackward() {
        if markedTextRange == nil,
           selectedRange.location == 0,
           selectedRange.length == 0,
           backspaceAtStartAction?() == true {
            return
        }
        super.deleteBackward()
    }

    override func unmarkText() {
        super.unmarkText()
        compositionEndedAction?()
    }

    @objc private func handleShiftReturn() {
        shiftReturnAction?()
    }
}

/// Sends undo and redo to the page's history instead of keeping a stack of its own.
///
/// A text view records its undo steps as ranges in its text. The editor replaces that text whenever a shortcut, a
/// collaborator, or undo itself changes the block, and undoing a range that no longer exists raises an exception.
final class NativeEditorPageUndoManager: UndoManager {
    var history: NativeEditorHistoryActions?

    override init() {
        super.init()
        disableUndoRegistration()
    }

    override var canUndo: Bool {
        history?.canUndo() ?? false
    }

    override var canRedo: Bool {
        history?.canRedo() ?? false
    }

    override func undo() {
        guard canUndo else { return }
        history?.undo()
    }

    override func redo() {
        guard canRedo else { return }
        history?.redo()
    }
}
#endif
