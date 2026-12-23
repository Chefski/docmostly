#if os(macOS)
import AppKit
import SwiftUI

struct NativeEditorTextInputView: NSViewRepresentable {
    /// The block to show. Event handlers read `blockAccess` instead, because this copy may be out of date by then.
    let block: NativeEditorBlock
    let blockAccess: NativeEditorBlockAccess
    let textRestorationToken: UInt
    let isEditable: Bool
    let isFocused: Bool
    let focusRequestID: UUID?
    let retainsResponderDuringFocusHandoff: Bool
    let focusChanged: (Bool) -> Void
    let typingInlineMarks: Set<NativeEditorInlineMark>
    let invalidateTypingContext: () -> Void
    let accessibilityLabel: String
    let actions: NativeEditorTextInputActions
    var remotePresenceSegments: [NativeEditorRemotePresenceSegment] = []

    func makeCoordinator() -> NativeEditorTextInputCoordinator {
        NativeEditorTextInputCoordinator(parent: self)
    }

    func makeNSView(context: Context) -> NativeEditorNSTextView {
        let textView = NativeEditorNSTextView(frame: .zero)
        textView.delegate = context.coordinator
        textView.drawsBackground = false
        textView.isRichText = true
        textView.isEditable = isEditable
        textView.isSelectable = true
        // The page's history handles undo. See `NativeEditorNSTextView.undo(_:)`.
        textView.allowsUndo = false
        textView.isHorizontallyResizable = false
        textView.isVerticallyResizable = true
        textView.textContainerInset = .zero
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.heightTracksTextView = false
        textView.compositionEndedAction = { [weak coordinator = context.coordinator, weak textView] in
            guard let coordinator, let textView else { return }
            coordinator.compositionDidEnd(in: textView)
        }
        textView.history = actions.history
        context.coordinator.load(textView)
        context.coordinator.updateFocus(textView)
        textView.updateRemotePresence(remotePresenceSegments)
        return textView
    }

    func updateNSView(_ textView: NativeEditorNSTextView, context: Context) {
        context.coordinator.parent = self
        textView.isEditable = isEditable
        textView.history = actions.history
        context.coordinator.update(textView)
        context.coordinator.updateFocus(textView)
        textView.updateRemotePresence(remotePresenceSegments)
    }

    static func dismantleNSView(
        _ textView: NativeEditorNSTextView,
        coordinator: NativeEditorTextInputCoordinator
    ) {
        textView.requestsFirstResponder = false
        if textView.window?.firstResponder === textView {
            textView.window?.makeFirstResponder(nil)
        }
        coordinator.parent.focusChanged(false)
        textView.delegate = nil
    }

    func sizeThatFits(
        _ proposal: ProposedViewSize,
        nsView: NativeEditorNSTextView,
        context: Context
    ) -> CGSize? {
        guard
            let width = proposal.width,
            width.isFinite,
            width > 0,
            let textContainer = nsView.textContainer,
            let layoutManager = nsView.layoutManager
        else {
            return nil
        }

        textContainer.containerSize = CGSize(width: width, height: .greatestFiniteMagnitude)
        layoutManager.ensureLayout(for: textContainer)
        let usedHeight = layoutManager.usedRect(for: textContainer).height
        let lineHeight = context.coordinator.renderedStyle?.font.boundingRectForFont.height ?? 0
        return CGSize(width: width, height: ceil(max(usedHeight, lineHeight)))
    }
}

@MainActor
final class NativeEditorTextInputCoordinator: NSObject, NSTextViewDelegate {
    var parent: NativeEditorTextInputView
    private(set) var sourceText: AttributedString

    private(set) var renderedStyle: NativeEditorTextStyle?
    private var renderedPlainText: String
    private var proseInputTraits: NativeEditorProseInputTraits?
    private var handledRestorationToken: UInt
    private var isApplyingSource = false
    private var pendingTextDelta: NativeEditorTextDelta?
    private var textDrivenSelection: Range<Int>?
    private var pendingSelectionCorrection: Range<Int>?
    private var handledFocusRequestID: UUID?
    private var bindingEchoReconciler = NativeEditorTextBindingEchoReconciler()
    private var focusBindingEchoReconciler = NativeEditorFocusBindingEchoReconciler()

    init(parent: NativeEditorTextInputView) {
        self.parent = parent
        sourceText = parent.block.text
        renderedPlainText = String(parent.block.text.characters)
        handledRestorationToken = parent.textRestorationToken
        super.init()
    }

    func load(_ textView: NSTextView) {
        applySource(parent.block, to: textView)
        updatePresentation(of: textView)
    }

    func update(_ textView: NSTextView) {
        if needsTextRestoration {
            restoreText(from: parent.block, in: textView)
        } else {
            updateFromBoundBlock(textView)
        }
        updatePresentation(of: textView)
    }

    /// Whether the block holds text from undo, redo, or a shortcut that the text view does not show yet.
    private var needsTextRestoration: Bool {
        handledRestorationToken != parent.textRestorationToken
    }

    /// Shows the block's text even if it matches something typed a moment ago. Replacing text that is still being
    /// composed would break the input method, so this does nothing until the composition ends.
    private func restoreText(from block: NativeEditorBlock, in textView: NSTextView) {
        guard needsTextRestoration, textView.hasMarkedText() == false else { return }
        handledRestorationToken = parent.textRestorationToken
        applySource(block, to: textView)
    }

    private func restoreTextAfterEvent(in textView: NSTextView) {
        guard needsTextRestoration, let block = parent.blockAccess.read() else { return }
        restoreText(from: block, in: textView)
        updatePresentation(of: textView)
        textView.invalidateIntrinsicContentSize()
    }

    func compositionDidEnd(in textView: NSTextView) {
        guard needsTextRestoration else { return }
        // AppKit may still be in the middle of the edit that ended the composition.
        Task { @MainActor [weak self, weak textView] in
            guard let self, let textView else { return }
            restoreTextAfterEvent(in: textView)
        }
    }

    private func updatePresentation(of textView: NSTextView) {
        updateInputTraits(of: textView)
        textView.setAccessibilityLabel(parent.accessibilityLabel)

        guard textView.hasMarkedText() == false else { return }
        let style = NativeEditorTextStyle(kind: parent.block.kind, alignment: parent.block.alignment)
        if style != renderedStyle {
            let selectedRange = textView.selectedRange()
            render(sourceText, in: textView)
            isApplyingSource = true
            textView.setSelectedRange(selectedRange)
            isApplyingSource = false
        }
        textView.defaultParagraphStyle = style.paragraphStyle
        // AppKit resets these whenever the selection changes, so set them after the text and the selection.
        textView.typingAttributes = NativeEditorPlatformTypingAttributes.attributes(
            baseFont: style.font,
            marks: parent.typingInlineMarks,
            kind: parent.block.kind,
            paragraphStyle: style.paragraphStyle
        )
    }

    /// Code is typed literally. Text views are reused when a block changes kind, so prose gets its settings back.
    private func updateInputTraits(of textView: NSTextView) {
        let isCode = if case .codeBlock = parent.block.kind { true } else { false }
        if isCode, proseInputTraits == nil {
            proseInputTraits = NativeEditorProseInputTraits(textView)
            NativeEditorProseInputTraits.literal.apply(to: textView)
        } else if isCode == false, let proseInputTraits {
            proseInputTraits.apply(to: textView)
            self.proseInputTraits = nil
        }
    }

    private func updateFromBoundBlock(_ textView: NSTextView) {
        let boundText = parent.block.text
        if textView.hasMarkedText(), boundText != sourceText {
            return
        }

        switch bindingEchoReconciler.disposition(
            for: boundText,
            authoritativeText: sourceText
        ) {
        case .current:
            applyBoundSelectionIfNeeded(from: parent.block, to: textView)
        case .staleLocalEcho:
            return
        case .external:
            applySource(parent.block, to: textView)
        }
    }

    private func applySource(_ block: NativeEditorBlock, to textView: NSTextView) {
        sourceText = block.text
        bindingEchoReconciler.reset()
        render(sourceText, in: textView)
        applyBoundSelectionIfNeeded(from: block, to: textView)
    }

    /// Replaces the text view's text. This is the only place that does, so inline fonts always survive.
    private func render(_ text: AttributedString, in textView: NSTextView) {
        isApplyingSource = true
        defer { isApplyingSource = false }

        let style = NativeEditorTextStyle(kind: parent.block.kind, alignment: parent.block.alignment)
        renderedStyle = style
        renderedPlainText = String(text.characters)
        pendingTextDelta = nil
        textView.textStorage?.setAttributedString(style.render(text))
        (textView as? NativeEditorNSTextView)?.invalidateRemotePresenceRendering()
    }

    private func applyBoundSelectionIfNeeded(from block: NativeEditorBlock, to textView: NSTextView) {
        guard
            let requestedRange = NativeEditorCharacterRange.characterRange(
                for: block.selection,
                in: block.text
            )
        else {
            return
        }

        let safeRange = NativeEditorAtomicTextRange.selectionRange(
            for: requestedRange,
            in: block.text
        )
        let requestedSelection = NativeEditorCharacterRange.nsRange(
            for: safeRange,
            in: textView.string
        )
        if safeRange != requestedRange {
            scheduleBoundSelectionCorrection(safeRange)
        }
        guard textView.selectedRange() != requestedSelection else { return }

        isApplyingSource = true
        textView.setSelectedRange(requestedSelection)
        isApplyingSource = false
    }

    func textDidChange(_ notification: Notification) {
        guard
            isApplyingSource == false,
            let textView = notification.object as? NSTextView
        else {
            return
        }
        guard needsTextRestoration == false else {
            restoreTextAfterEvent(in: textView)
            return
        }

        let updatedPlainText = textView.string
        guard let delta = resolvedTextDelta(for: updatedPlainText) else {
            synchronizeSelection(from: textView)
            return
        }

        let safeDelta = delta.adjustedForAtomicInlineContent(in: sourceText)
        let updatedSource = safeDelta.applying(to: sourceText, typingInlineMarks: parent.typingInlineMarks)
        let updatedSourcePlainText = String(updatedSource.characters)
        let insertionOffset = min(safeDelta.insertionCharacterOffset, updatedSource.characters.count)
        textDrivenSelection = insertionOffset..<insertionOffset
        bindingEchoReconciler.recordLocalTransition(from: sourceText, to: updatedSource)
        sourceText = updatedSource

        if updatedSourcePlainText == updatedPlainText {
            renderedPlainText = updatedPlainText
            synchronizeSelection(from: textView)
        } else {
            let insertionRange = insertionOffset..<insertionOffset
            commitSourceText(selection: insertionRange)
            reconcilePlatformText(
                updatedSource,
                selection: insertionRange,
                in: textView
            )
        }
        textView.invalidateIntrinsicContentSize()
    }

    func textView(
        _ textView: NSTextView,
        shouldChangeTextIn affectedCharRange: NSRange,
        replacementString: String?
    ) -> Bool {
        if isApplyingSource == false, needsTextRestoration, textView.hasMarkedText() == false {
            restoreTextAfterEvent(in: textView)
            return false
        }
        guard
            isApplyingSource == false,
            let replacementString,
            let characterRange = NativeEditorCharacterRange.characterRange(
                for: affectedCharRange,
                in: textView.string
            )
        else {
            return true
        }

        pendingTextDelta = NativeEditorTextDelta(
            replacedCharacterRange: characterRange,
            replacement: replacementString
        )
        let insertionOffset = characterRange.lowerBound + replacementString.count
        textDrivenSelection = insertionOffset..<insertionOffset
        return true
    }

    func textViewDidChangeSelection(_ notification: Notification) {
        guard
            isApplyingSource == false,
            needsTextRestoration == false,
            let textView = notification.object as? NSTextView,
            textView.string == renderedPlainText
        else {
            return
        }
        let currentSelection = selectedCharacterRange(in: textView)
        if currentSelection != textDrivenSelection {
            parent.invalidateTypingContext()
            textDrivenSelection = nil
        }
        synchronizeSelection(from: textView)
    }

    func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        guard textView.hasMarkedText() == false else { return false }

        switch NSStringFromSelector(commandSelector) {
        case "insertLineBreak:":
            return performHardBreak(in: textView)
        case "insertNewline:", "insertNewlineIgnoringFieldEditor:":
            if NSApp.currentEvent?.modifierFlags.contains(.shift) == true {
                return performHardBreak(in: textView)
            }
            guard let range = selectedCharacterRange(in: textView) else { return false }
            return parent.actions.handleReturn(range)
        case "deleteBackward:":
            guard
                textView.selectedRange().location == 0,
                textView.selectedRange().length == 0
            else {
                return false
            }
            return parent.actions.mergeBlockBackward()
        default:
            return false
        }
    }

    private func performHardBreak(in textView: NSTextView) -> Bool {
        guard let range = selectedCharacterRange(in: textView) else { return false }
        return parent.actions.insertHardBreak(range)
    }

    private func synchronizeSelection(from textView: NSTextView) {
        pendingSelectionCorrection = nil
        guard
            let requestedRange = NativeEditorCharacterRange.characterRange(
                for: textView.selectedRange(),
                in: textView.string
            )
        else {
            return
        }

        let safeRange = NativeEditorAtomicTextRange.selectionRange(for: requestedRange, in: sourceText)
        if safeRange != requestedRange {
            isApplyingSource = true
            textView.setSelectedRange(
                NativeEditorCharacterRange.nsRange(for: safeRange, in: textView.string)
            )
            isApplyingSource = false
        }

        guard let block = parent.blockAccess.read() else { return }
        let currentRange = NativeEditorCharacterRange.characterRange(for: block.selection, in: block.text)
        guard currentRange != safeRange || block.text != sourceText else { return }
        commitSourceText(selection: safeRange)
    }

    private func commitSourceText(selection: Range<Int>) {
        guard let block = parent.blockAccess.read() else { return }
        parent.blockAccess.write(NativeEditorTextBlockMutation.updating(
            block,
            authoritativeText: sourceText,
            characterSelection: selection
        ))
    }

    private func selectedCharacterRange(in textView: NSTextView) -> Range<Int>? {
        guard let range = NativeEditorCharacterRange.characterRange(
            for: textView.selectedRange(),
            in: textView.string
        ) else {
            return nil
        }
        return NativeEditorAtomicTextRange.selectionRange(for: range, in: sourceText)
    }

    private func reconcilePlatformText(
        _ source: AttributedString,
        selection: Range<Int>,
        in textView: NSTextView
    ) {
        render(source, in: textView)
        isApplyingSource = true
        textView.setSelectedRange(
            NativeEditorCharacterRange.nsRange(for: selection, in: renderedPlainText)
        )
        isApplyingSource = false
    }

    private func resolvedTextDelta(for updatedPlainText: String) -> NativeEditorTextDelta? {
        defer { pendingTextDelta = nil }
        if let pendingTextDelta,
           pendingTextDelta.applying(to: renderedPlainText) == updatedPlainText {
            return pendingTextDelta
        }
        return NativeEditorTextDelta(
            previousText: renderedPlainText,
            updatedText: updatedPlainText
        )
    }

    private func scheduleBoundSelectionCorrection(_ safeRange: Range<Int>) {
        guard pendingSelectionCorrection != safeRange else { return }
        pendingSelectionCorrection = safeRange
        Task { @MainActor [weak self] in
            await Task.yield()
            guard let self, pendingSelectionCorrection == safeRange else { return }
            defer {
                if pendingSelectionCorrection == safeRange {
                    pendingSelectionCorrection = nil
                }
            }
            guard let block = parent.blockAccess.read() else { return }
            let currentRange = NativeEditorCharacterRange.characterRange(
                for: block.selection,
                in: block.text
            ) ?? safeRange
            guard NativeEditorAtomicTextRange.selectionRange(
                for: currentRange,
                in: block.text
            ) == safeRange else {
                return
            }
            commitSourceText(selection: safeRange)
        }
    }

}

extension NativeEditorTextInputCoordinator {
    func updateFocus(_ textView: NativeEditorNSTextView) {
        guard parent.isEditable else {
            textView.requestsFirstResponder = false
            guard textView.window?.firstResponder === textView else { return }
            textView.window?.makeFirstResponder(nil)
            return
        }

        if let focusRequestID = parent.focusRequestID,
           focusRequestID != handledFocusRequestID,
           parent.isFocused {
            handledFocusRequestID = focusRequestID
            textView.requestsFirstResponder = true
            textView.requestFirstResponderIfPossible()
        }

        switch focusBindingEchoReconciler.disposition(
            for: parent.isFocused,
            platformIsFocused: textView.window?.firstResponder === textView,
            preservesPlatformFocusDuringHandoff: parent.retainsResponderDuringFocusHandoff
        ) {
        case .activate:
            textView.requestsFirstResponder = true
            textView.requestFirstResponderIfPossible()
        case .preserveLocalActivation:
            textView.requestsFirstResponder = true
        case .preserveDuringHandoff:
            textView.requestsFirstResponder = true
        case .deactivate:
            textView.requestsFirstResponder = false
            guard textView.window?.firstResponder === textView else { return }
            textView.window?.makeFirstResponder(nil)
        }
    }

    func textDidBeginEditing(_ notification: Notification) {
        focusBindingEchoReconciler.recordLocalActivation()
        parent.focusChanged(true)
    }

    func textDidEndEditing(_ notification: Notification) {
        focusBindingEchoReconciler.recordLocalDeactivation()
        bindingEchoReconciler.reset()
        if let textView = notification.object as? NSTextView {
            restoreTextAfterEvent(in: textView)
        }
        parent.focusChanged(false)
    }
}

#endif
