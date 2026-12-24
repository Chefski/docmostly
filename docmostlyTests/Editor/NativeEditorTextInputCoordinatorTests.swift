#if os(iOS)
import SwiftUI
import Testing
import UIKit
@testable import docmostly

/// Drives the real iOS text view and its coordinator against a view model, without a window.
@MainActor
struct NativeEditorTextInputCoordinatorTests {
    @Test func inlineFontsSurviveUpdatesThatChangeNothing() throws {
        let editor = try NativeEditorTextInputFixture(text: styledText())
        let expected = editor.fontTraits
        #expect(expected["plain "] == [])
        #expect(expected["bold"] == .traitBold)
        #expect(expected["italic"] == .traitItalic)
        #expect(expected["code"] == .traitMonoSpace)

        editor.update()
        editor.update()

        #expect(editor.fontTraits == expected)
    }

    @Test func inlineFontsSurviveTypingAndCaretMoves() throws {
        let editor = try NativeEditorTextInputFixture(text: styledText())

        editor.type("!", at: 0)
        editor.moveCaret(to: 9)
        editor.type("d", at: 9)

        #expect(editor.textView.text == "!plain bodld italic code")
        #expect(editor.traits(of: "bodld") == .traitBold)
        #expect(editor.traits(of: "italic") == .traitItalic)
        #expect(editor.traits(of: "code") == .traitMonoSpace)
        #expect(editor.traits(of: "!plain ") == [])
    }

    @Test func changingTheBlockKindRestylesTheTextAndKeepsItalic() throws {
        let editor = try NativeEditorTextInputFixture(text: styledText())
        let bodySize = try #require(editor.font(of: "plain")).pointSize

        editor.viewModel.document.blocks[0].kind = .heading(level: 1)
        editor.update()

        #expect(try #require(editor.font(of: "plain")).pointSize > bodySize)
        #expect(try #require(editor.traits(of: "italic")).contains(.traitItalic))

        editor.viewModel.document.blocks[0].kind = .paragraph
        editor.update()

        #expect(try #require(editor.font(of: "plain")).pointSize == bodySize)
        #expect(editor.traits(of: "italic") == .traitItalic)
    }

    @Test func undoReachesTheTextViewEvenThoughTheTextWasJustTyped() throws {
        let editor = try NativeEditorTextInputFixture(text: "")
        editor.type("abc", at: 0)
        editor.type("d", at: 3)

        editor.viewModel.undo()
        editor.update()

        #expect(editor.plainText == "")
        #expect(editor.textView.text == "")

        editor.viewModel.redo()
        editor.update()

        #expect(editor.plainText == "abcd")
        #expect(editor.textView.text == "abcd")
    }

    @Test func aLateCopyOfTypedTextDoesNotReplaceNewerText() throws {
        let editor = try NativeEditorTextInputFixture(text: "")
        editor.type("a", at: 0)
        let lateBlock = editor.viewModel.document.blocks[0]
        editor.type("b", at: 1)

        editor.update(showing: lateBlock)

        #expect(editor.textView.text == "ab")
        #expect(editor.plainText == "ab")
    }

    @Test func undoWaitsForTheInputMethodToFinish() async throws {
        let editor = try NativeEditorTextInputFixture(text: "")
        editor.type("ab", at: 0)
        editor.textView.setMarkedText("に", selectedRange: NSRange(location: 1, length: 0))
        editor.commit()
        try #require(editor.textView.markedTextRange != nil)

        editor.viewModel.undo()
        editor.update()

        #expect(editor.plainText == "")
        #expect(editor.textView.text == "abに")
        #expect(editor.textView.markedTextRange != nil)

        editor.textView.setMarkedText("にほ", selectedRange: NSRange(location: 2, length: 0))
        #expect(editor.plainText == "", "Composing must not bring back what undo removed")

        editor.textView.unmarkText()
        await editor.waitUntil { $0.textView.text == "" }

        #expect(editor.textView.text == "")
        #expect(editor.plainText == "")
    }

    @Test func systemUndoUsesThePageHistory() throws {
        let editor = try NativeEditorTextInputFixture(text: "")
        let undoManager = try #require(editor.textView.undoManager)
        #expect(undoManager.canUndo == false)

        editor.type("# ", at: 0)
        editor.type("Title", at: 0)
        #expect(editor.viewModel.document.blocks[0].kind == .heading(level: 1))
        #expect(undoManager.canUndo)

        while undoManager.canUndo {
            undoManager.undo()
            editor.update()
            #expect(editor.textView.text == editor.plainText)
        }

        #expect(editor.plainText == "")
        #expect(editor.viewModel.document.blocks[0].kind == .paragraph)
        #expect(undoManager.canRedo)

        undoManager.redo()
        editor.update()
        #expect(editor.textView.text == editor.plainText)
        #expect(undoManager.canUndo)
    }

    @Test func theTextViewCannotRegisterUndoStepsOfItsOwn() throws {
        let editor = try NativeEditorTextInputFixture(text: "")
        let undoManager = try #require(editor.textView.undoManager)
        undoManager.registerUndo(withTarget: editor.textView) { _ in
            Issue.record("Ran an undo step that the page does not know about")
        }

        #expect(undoManager.canUndo == false)
        undoManager.undo()
    }

    @Test func codeIsTypedLiterallyAndProseGetsItsDefaultsBack() throws {
        let editor = try NativeEditorTextInputFixture(text: "let a = 1")
        #expect(editor.textView.smartQuotesType == .default)

        editor.viewModel.document.blocks[0].kind = .codeBlock(language: "swift")
        editor.update()

        #expect(editor.textView.smartQuotesType == .no)
        #expect(editor.textView.smartDashesType == .no)
        #expect(editor.textView.autocorrectionType == .no)
        #expect(editor.textView.autocapitalizationType == .none)

        editor.viewModel.document.blocks[0].kind = .paragraph
        editor.update()

        #expect(editor.textView.smartQuotesType == .default)
        #expect(editor.textView.smartDashesType == .default)
        #expect(editor.textView.autocorrectionType == .default)
        #expect(editor.textView.autocapitalizationType == .sentences)
    }

    private func styledText() throws -> AttributedString {
        var text = AttributedString("plain bold italic code")
        text[try #require(text.range(of: "bold"))].inlinePresentationIntent = .stronglyEmphasized
        text[try #require(text.range(of: "italic"))].inlinePresentationIntent = .emphasized
        text[try #require(text.range(of: "code"))].inlinePresentationIntent = .code
        return text
    }
}

/// One block of a page, shown in a real text view that is updated the way SwiftUI would.
@MainActor
final class NativeEditorTextInputFixture {
    let viewModel: NativeRichEditorViewModel
    let textView = NativeEditorUITextView()
    private let coordinator: NativeEditorTextInputCoordinator

    init(text: AttributedString) throws {
        viewModel = NativeEditorTypingFixture.viewModel(text: text)
        let input = Self.input(for: viewModel, showing: viewModel.document.blocks[0])
        coordinator = NativeEditorTextInputCoordinator(parent: input)
        textView.delegate = coordinator
        textView.compositionEndedAction = { [weak coordinator, weak textView] in
            guard let coordinator, let textView else { return }
            coordinator.compositionDidEnd(in: textView)
        }
        textView.pageUndoManager.history = input.actions.history
        coordinator.load(textView)
    }

    var plainText: String {
        NativeEditorTypingFixture.plainText(in: viewModel)
    }

    func update(showing block: NativeEditorBlock? = nil) {
        coordinator.parent = Self.input(for: viewModel, showing: block ?? viewModel.document.blocks[0])
        coordinator.update(textView)
    }

    /// What the row does after its block changes: lets the view model react, then updates the text view.
    func commit() {
        viewModel.handleDocumentChanged()
        update()
    }

    func type(_ text: String, at offset: Int) {
        moveCaret(to: offset)
        for character in text {
            textView.insertText(String(character))
            commit()
        }
    }

    func moveCaret(to offset: Int) {
        textView.selectedRange = NSRange(location: offset, length: 0)
        update()
    }

    /// The font traits of each run of text.
    var fontTraits: [String: UIFontDescriptor.SymbolicTraits] {
        var traits: [String: UIFontDescriptor.SymbolicTraits] = [:]
        let text = textView.attributedText ?? NSAttributedString()
        text.enumerateAttribute(.font, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            let run = text.attributedSubstring(from: range).string
            traits[run] = (value as? UIFont).map(Self.inlineTraits)
        }
        return traits
    }

    func traits(of substring: String) -> UIFontDescriptor.SymbolicTraits? {
        font(of: substring).map(Self.inlineTraits)
    }

    /// The font of a piece of text, or nil if it is missing or uses several fonts.
    func font(of substring: String) -> UIFont? {
        let range = (textView.text as NSString).range(of: substring)
        guard range.location != NSNotFound else { return nil }
        var effectiveRange = NSRange()
        let font = textView.attributedText.attribute(
            .font,
            at: range.location,
            longestEffectiveRange: &effectiveRange,
            in: range
        ) as? UIFont
        return effectiveRange == range ? font : nil
    }

    func waitUntil(_ condition: (NativeEditorTextInputFixture) -> Bool) async {
        for _ in 0..<1000 where condition(self) == false {
            await Task.yield()
        }
    }

    private static func inlineTraits(of font: UIFont) -> UIFontDescriptor.SymbolicTraits {
        font.fontDescriptor.symbolicTraits.intersection([.traitBold, .traitItalic, .traitMonoSpace])
    }

    private static func input(
        for viewModel: NativeRichEditorViewModel,
        showing block: NativeEditorBlock
    ) -> NativeEditorTextInputView {
        NativeEditorTextInputView(
            block: block,
            blockAccess: NativeEditorBlockAccess(blockID: block.id, in: viewModel),
            textRestorationToken: viewModel.textRestorationToken,
            isEditable: true,
            isFocused: false,
            focusRequestID: nil,
            retainsResponderDuringFocusHandoff: false,
            focusChanged: { _ in },
            typingInlineMarks: viewModel.typingInlineMarks(for: block.id),
            invalidateTypingContext: { viewModel.invalidateInlineTypingContext(for: block.id) },
            accessibilityLabel: block.kind.accessibilityLabel,
            actions: NativeEditorTextInputActions(
                handleReturn: { _ in false },
                insertHardBreak: { _ in false },
                mergeBlockBackward: { false },
                history: NativeEditorHistoryActions(
                    canUndo: { viewModel.canUndo },
                    canRedo: { viewModel.canRedo },
                    undo: viewModel.undo,
                    redo: viewModel.redo
                )
            )
        )
    }
}
#endif
