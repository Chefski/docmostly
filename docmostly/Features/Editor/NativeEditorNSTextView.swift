#if os(macOS)
import AppKit

@MainActor
final class NativeEditorNSTextView: NSTextView {
    var requestsFirstResponder = false
    var history: NativeEditorHistoryActions?
    var compositionEndedAction: (() -> Void)?
    var renderedRemotePresenceSegments: [NativeEditorRemotePresenceSegment] = []
    var remotePresenceHighlightRanges: [NSRange] = []
    var remotePresenceOverlayViews: [NSView] = []
    var remotePresenceRenderingIsInvalid = true

    override func layout() {
        super.layout()
        layoutRemotePresenceOverlays()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        requestFirstResponderIfPossible()
    }

    func requestFirstResponderIfPossible() {
        guard
            requestsFirstResponder,
            let window,
            window.firstResponder !== self
        else {
            return
        }
        window.makeFirstResponder(self)
    }

    override func unmarkText() {
        super.unmarkText()
        compositionEndedAction?()
    }

    // The Edit menu sends `undo:` and `redo:` to the first responder. They go to the page's history, because a text
    // view's own stack holds ranges that go stale when the editor replaces its text.

    @objc func undo(_ sender: Any?) {
        guard history?.canUndo() == true else { return }
        history?.undo()
    }

    @objc func redo(_ sender: Any?) {
        guard history?.canRedo() == true else { return }
        history?.redo()
    }

    override func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        historyValidation(for: menuItem.action) ?? super.validateMenuItem(menuItem)
    }

    override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        historyValidation(for: item.action) ?? super.validateUserInterfaceItem(item)
    }

    /// Whether an undo or redo command is available, or nil for any other command.
    private func historyValidation(for action: Selector?) -> Bool? {
        switch action {
        case #selector(undo(_:)):
            history?.canUndo() ?? false
        case #selector(redo(_:)):
            history?.canRedo() ?? false
        default:
            nil
        }
    }
}
#endif
