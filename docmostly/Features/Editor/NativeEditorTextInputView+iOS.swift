#if os(iOS)
import SwiftUI
import UIKit

struct NativeEditorTextInputView: UIViewRepresentable {
    // Fonts are resolved for the current text size, so a new size has to update the text view.
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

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

    func makeUIView(context: Context) -> NativeEditorUITextView {
        let textView = NativeEditorUITextView()
        textView.delegate = context.coordinator
        textView.backgroundColor = .clear
        textView.isEditable = isEditable
        textView.isSelectable = true
        textView.isScrollEnabled = false
        textView.textContainerInset = .zero
        textView.textContainer.lineFragmentPadding = 0
        textView.adjustsFontForContentSizeCategory = true
        textView.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        textView.accessibilityLabel = accessibilityLabel
        textView.shiftReturnAction = { [weak coordinator = context.coordinator, weak textView] in
            guard let coordinator, let textView else { return }
            coordinator.insertHardBreak(in: textView)
        }
        textView.backspaceAtStartAction = { [weak coordinator = context.coordinator] in
            coordinator?.mergeBlockBackward() ?? false
        }
        textView.compositionEndedAction = { [weak coordinator = context.coordinator, weak textView] in
            guard let coordinator, let textView else { return }
            coordinator.compositionDidEnd(in: textView)
        }
        textView.pageUndoManager.history = actions.history
        context.coordinator.load(textView)
        context.coordinator.updateFocus(textView)
        textView.updateRemotePresence(remotePresenceSegments)
        return textView
    }

    func updateUIView(_ textView: NativeEditorUITextView, context: Context) {
        context.coordinator.parent = self
        textView.isEditable = isEditable
        textView.pageUndoManager.history = actions.history
        context.coordinator.update(textView)
        context.coordinator.updateFocus(textView)
        textView.updateRemotePresence(remotePresenceSegments)
    }

    static func dismantleUIView(
        _ textView: NativeEditorUITextView,
        coordinator: NativeEditorTextInputCoordinator
    ) {
        textView.requestsFirstResponder = false
        if textView.isFirstResponder {
            textView.resignFirstResponder()
        }
        coordinator.parent.focusChanged(false)
        textView.delegate = nil
    }

    func sizeThatFits(
        _ proposal: ProposedViewSize,
        uiView: NativeEditorUITextView,
        context: Context
    ) -> CGSize? {
        guard let width = proposal.width, width.isFinite, width > 0 else { return nil }
        let fittingSize = uiView.sizeThatFits(
            CGSize(width: width, height: .greatestFiniteMagnitude)
        )
        return CGSize(width: width, height: ceil(fittingSize.height))
    }
}

@MainActor
final class NativeEditorTextInputCoordinator: NSObject, UITextViewDelegate {
    var parent: NativeEditorTextInputView
    private(set) var sourceText: AttributedString

    private var renderedPlainText: String
    private var renderedStyle: NativeEditorTextStyle?
    private var usesCodeInputTraits = false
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

    func load(_ textView: UITextView) {
        applySource(parent.block, to: textView)
        updatePresentation(of: textView)
    }

    func update(_ textView: UITextView) {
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
    private func restoreText(from block: NativeEditorBlock, in textView: UITextView) {
        guard needsTextRestoration, textView.markedTextRange == nil else { return }
        handledRestorationToken = parent.textRestorationToken
        applySource(block, to: textView)
    }

    private func restoreTextAfterEvent(in textView: UITextView) {
        guard needsTextRestoration, let block = parent.blockAccess.read() else { return }
        restoreText(from: block, in: textView)
        updatePresentation(of: textView)
        textView.invalidateIntrinsicContentSize()
    }

    func compositionDidEnd(in textView: UITextView) {
        guard needsTextRestoration else { return }
        // UIKit may still be in the middle of the edit that ended the composition.
        Task { @MainActor [weak self, weak textView] in
            guard let self, let textView else { return }
            restoreTextAfterEvent(in: textView)
        }
    }

    private func updatePresentation(of textView: UITextView) {
        updateInputTraits(of: textView)
        textView.accessibilityLabel = parent.accessibilityLabel

        guard textView.markedTextRange == nil else { return }
        let style = NativeEditorTextStyle(kind: parent.block.kind, alignment: parent.block.alignment)
        if style != renderedStyle {
            let selectedRange = textView.selectedRange
            render(sourceText, in: textView)
            isApplyingSource = true
            textView.selectedRange = selectedRange
            isApplyingSource = false
        }
        if textView.text.isEmpty {
            // There is no text to take the line height and alignment from, and none whose fonts this could flatten.
            textView.font = style.font
            textView.textAlignment = style.alignment
        }
        // UIKit clears these whenever the selection changes.
        textView.typingAttributes = NativeEditorPlatformTypingAttributes.attributes(
            baseFont: style.font,
            marks: parent.typingInlineMarks,
            kind: parent.block.kind,
            paragraphStyle: style.paragraphStyle
        )
    }

    /// Code is typed literally. Text views are reused when a block changes kind, so prose gets its defaults back.
    private func updateInputTraits(of textView: UITextView) {
        let isCode = if case .codeBlock = parent.block.kind { true } else { false }
        guard isCode != usesCodeInputTraits else { return }
        usesCodeInputTraits = isCode

        textView.smartQuotesType = isCode ? .no : .default
        textView.smartDashesType = isCode ? .no : .default
        textView.smartInsertDeleteType = isCode ? .no : .default
        textView.autocorrectionType = isCode ? .no : .default
        textView.spellCheckingType = isCode ? .no : .default
        textView.inlinePredictionType = isCode ? .no : .default
        textView.autocapitalizationType = isCode ? .none : .sentences
        if textView.isFirstResponder {
            textView.reloadInputViews()
        }
    }

    private func updateFromBoundBlock(_ textView: UITextView) {
        let boundText = parent.block.text
        if textView.markedTextRange != nil, boundText != sourceText {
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

    private func applySource(_ block: NativeEditorBlock, to textView: UITextView) {
        sourceText = block.text
        bindingEchoReconciler.reset()
        render(sourceText, in: textView)
        applyBoundSelectionIfNeeded(from: block, to: textView)
    }

    /// Replaces the text view's text. This is the only place that does, so inline fonts always survive.
    private func render(_ text: AttributedString, in textView: UITextView) {
        isApplyingSource = true
        defer { isApplyingSource = false }

        let style = NativeEditorTextStyle(kind: parent.block.kind, alignment: parent.block.alignment)
        renderedStyle = style
        renderedPlainText = String(text.characters)
        pendingTextDelta = nil
        textView.attributedText = style.render(text)
        (textView as? NativeEditorUITextView)?.invalidateRemotePresenceRendering()
    }

    private func applyBoundSelectionIfNeeded(from block: NativeEditorBlock, to textView: UITextView) {
        guard
            let characterRange = NativeEditorCharacterRange.characterRange(
                for: block.selection,
                in: block.text
            )
        else {
            return
        }

        let safeRange = NativeEditorAtomicTextRange.selectionRange(
            for: characterRange,
            in: block.text
        )
        let requestedSelection = NativeEditorCharacterRange.nsRange(
            for: safeRange,
            in: textView.text
        )
        if safeRange != characterRange {
            scheduleBoundSelectionCorrection(safeRange)
        }
        guard textView.selectedRange != requestedSelection else { return }

        isApplyingSource = true
        textView.selectedRange = requestedSelection
        isApplyingSource = false
    }

    func updateFocus(_ textView: NativeEditorUITextView) {
        guard parent.isEditable else {
            textView.requestsFirstResponder = false
            guard textView.isFirstResponder else { return }
            textView.resignFirstResponder()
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
            platformIsFocused: textView.isFirstResponder,
            preservesPlatformFocusDuringHandoff: parent.retainsResponderDuringFocusHandoff
        ) {
        case .activate:
            textView.requestsFirstResponder = true
            textView.requestFirstResponderIfPossible()
        case .preserveLocalActivation:
            textView.requestsFirstResponder = true
            return
        case .preserveDuringHandoff:
            textView.requestsFirstResponder = true
            return
        case .deactivate:
            textView.requestsFirstResponder = false
            guard textView.isFirstResponder else { return }
            textView.resignFirstResponder()
        }
    }

    func insertHardBreak(in textView: UITextView) {
        guard let range = selectedCharacterRange(in: textView) else { return }
        _ = parent.actions.insertHardBreak(range)
    }

    func mergeBlockBackward() -> Bool {
        parent.actions.mergeBlockBackward()
    }

    func textViewDidBeginEditing(_ textView: UITextView) {
        focusBindingEchoReconciler.recordLocalActivation()
        parent.focusChanged(true)
    }

    func textView(
        _ textView: UITextView,
        shouldChangeTextIn range: NSRange,
        replacementText text: String
    ) -> Bool {
        if needsTextRestoration, textView.markedTextRange == nil {
            restoreTextAfterEvent(in: textView)
            return false
        }
        guard let characterRange = NativeEditorCharacterRange.characterRange(for: range, in: textView.text) else {
            return true
        }
        if text == "\n", textView.markedTextRange == nil {
            pendingTextDelta = nil
            return parent.actions.handleReturn(characterRange) == false
        }
        pendingTextDelta = NativeEditorTextDelta(
            replacedCharacterRange: characterRange,
            replacement: text
        )
        textDrivenSelection = pendingTextDelta.map { delta in
            delta.insertionCharacterOffset..<delta.insertionCharacterOffset
        }
        return true
    }

    func textViewDidChange(_ textView: UITextView) {
        guard isApplyingSource == false else { return }
        guard needsTextRestoration == false else {
            restoreTextAfterEvent(in: textView)
            return
        }
        let updatedPlainText = textView.text ?? ""
        guard let delta = resolvedTextDelta(for: updatedPlainText) else {
            synchronizeSelection(from: textView)
            return
        }

        let safeDelta = delta.adjustedForAtomicInlineContent(in: sourceText)
        let updatedSource = safeDelta.applying(
            to: sourceText,
            typingInlineMarks: parent.typingInlineMarks
        )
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

    func textViewDidChangeSelection(_ textView: UITextView) {
        guard
            isApplyingSource == false,
            needsTextRestoration == false,
            textView.text == renderedPlainText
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

    private func synchronizeSelection(from textView: UITextView) {
        pendingSelectionCorrection = nil
        guard let requestedRange = NativeEditorCharacterRange.characterRange(
            for: textView.selectedRange,
            in: textView.text
        ) else {
            return
        }
        let safeRange = NativeEditorAtomicTextRange.selectionRange(for: requestedRange, in: sourceText)
        if safeRange != requestedRange {
            isApplyingSource = true
            textView.selectedRange = NativeEditorCharacterRange.nsRange(for: safeRange, in: textView.text)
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

    private func selectedCharacterRange(in textView: UITextView) -> Range<Int>? {
        guard let range = NativeEditorCharacterRange.characterRange(
            for: textView.selectedRange,
            in: textView.text
        ) else {
            return nil
        }
        return NativeEditorAtomicTextRange.selectionRange(for: range, in: sourceText)
    }

    private func reconcilePlatformText(
        _ source: AttributedString,
        selection: Range<Int>,
        in textView: UITextView
    ) {
        render(source, in: textView)
        isApplyingSource = true
        textView.selectedRange = NativeEditorCharacterRange.nsRange(
            for: selection,
            in: renderedPlainText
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
    func textViewDidEndEditing(_ textView: UITextView) {
        focusBindingEchoReconciler.recordLocalDeactivation()
        bindingEchoReconciler.reset()
        restoreTextAfterEvent(in: textView)
        parent.focusChanged(false)
    }
}

#endif
