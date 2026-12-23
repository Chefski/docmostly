import AppKit
import SwiftUI
import Testing
@testable import DocmostlyMac

/// Drives the real macOS text view and its coordinator against a view model, without a window.
@MainActor
struct NativeEditorMacTextViewTests {
    @Test func inlineFontsSurviveUpdatesTypingAndRestyling() throws {
        var text = AttributedString("plain bold italic code")
        text[try #require(text.range(of: "bold"))].inlinePresentationIntent = .stronglyEmphasized
        text[try #require(text.range(of: "italic"))].inlinePresentationIntent = .emphasized
        text[try #require(text.range(of: "code"))].inlinePresentationIntent = .code
        let editor = NativeEditorMacTextFixture(text: text)

        editor.update()
        editor.type("d", at: 8)

        #expect(editor.textView.string == "plain bodld italic code")
        #expect(editor.traits(of: "plain") == [])
        #expect(editor.traits(of: "bodld") == .bold)
        #expect(editor.traits(of: "italic") == .italic)
        #expect(editor.traits(of: "code") == .monoSpace)

        editor.viewModel.document.blocks[0].kind = .heading(level: 1)
        editor.update()
        editor.viewModel.document.blocks[0].kind = .paragraph
        editor.update()

        #expect(editor.traits(of: "plain") == [])
        #expect(editor.traits(of: "italic") == .italic)
        #expect(editor.textView.selectedRange() == NSRange(location: 9, length: 0))
    }

    @Test func editMenuUndoAndRedoUseThePageHistory() {
        let editor = NativeEditorMacTextFixture(text: "")
        let undo = NSMenuItem(title: "Undo", action: #selector(NativeEditorNSTextView.undo(_:)), keyEquivalent: "z")
        let redo = NSMenuItem(title: "Redo", action: #selector(NativeEditorNSTextView.redo(_:)), keyEquivalent: "Z")
        #expect(editor.textView.allowsUndo == false)
        #expect(editor.textView.validateMenuItem(undo) == false)

        editor.type("# ", at: 0)
        editor.type("Title", at: 0)
        #expect(editor.viewModel.document.blocks[0].kind == .heading(level: 1))
        #expect(editor.textView.validateMenuItem(undo))
        #expect(editor.textView.validateMenuItem(redo) == false)

        while editor.textView.validateMenuItem(undo) {
            editor.textView.undo(nil)
            editor.update()
            #expect(editor.textView.string == editor.plainText)
        }

        #expect(editor.plainText == "")
        #expect(editor.viewModel.document.blocks[0].kind == .paragraph)
        #expect(editor.textView.validateMenuItem(redo))

        editor.textView.redo(nil)
        editor.update()
        #expect(editor.textView.string == editor.plainText)
        #expect(editor.textView.validateMenuItem(undo))
    }

    @Test func codeIsTypedLiterallyAndProseGetsItsSettingsBack() {
        let editor = NativeEditorMacTextFixture(text: "let a = 1")
        editor.textView.isAutomaticQuoteSubstitutionEnabled = true
        editor.textView.isAutomaticDashSubstitutionEnabled = false
        let proseTraits = NativeEditorProseInputTraits(editor.textView)

        editor.viewModel.document.blocks[0].kind = .codeBlock(language: "swift")
        editor.update()
        #expect(NativeEditorProseInputTraits(editor.textView) == .literal)

        editor.viewModel.document.blocks[0].kind = .paragraph
        editor.update()
        #expect(NativeEditorProseInputTraits(editor.textView) == proseTraits)
    }
}

/// One block of a page, shown in a real text view that is updated the way SwiftUI would.
@MainActor
private final class NativeEditorMacTextFixture {
    let viewModel = NativeRichEditorViewModel(pageID: "page-1", initialTitle: "Page")
    let textView = NativeEditorNSTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 100))
    private let coordinator: NativeEditorTextInputCoordinator

    init(text: AttributedString) {
        let block = NativeEditorBlock(kind: .paragraph, text: text, alignment: .left)
        viewModel.document = NativeEditorDocument(blocks: [block])
        viewModel.resetEditingHistory()
        viewModel.focus(blockID: block.id)

        let input = Self.input(for: viewModel)
        coordinator = NativeEditorTextInputCoordinator(parent: input)
        textView.delegate = coordinator
        textView.isRichText = true
        textView.allowsUndo = false
        textView.history = input.actions.history
        coordinator.load(textView)
    }

    var plainText: String {
        String(viewModel.document.blocks[0].text.characters)
    }

    func update() {
        coordinator.parent = Self.input(for: viewModel)
        coordinator.update(textView)
    }

    func type(_ text: String, at offset: Int) {
        textView.setSelectedRange(NSRange(location: offset, length: 0))
        update()
        for character in text {
            textView.insertText(String(character), replacementRange: NSRange(location: NSNotFound, length: 0))
            viewModel.handleDocumentChanged()
            update()
        }
    }

    /// The font traits of a piece of text, or nil if it is missing or uses several fonts.
    func traits(of substring: String) -> NSFontDescriptor.SymbolicTraits? {
        let range = (textView.string as NSString).range(of: substring)
        guard range.location != NSNotFound else { return nil }
        var effectiveRange = NSRange()
        let font = textView.attributedString().attribute(
            .font,
            at: range.location,
            longestEffectiveRange: &effectiveRange,
            in: range
        ) as? NSFont
        guard effectiveRange == range else { return nil }
        return font?.fontDescriptor.symbolicTraits.intersection([.bold, .italic, .monoSpace])
    }

    private static func input(for viewModel: NativeRichEditorViewModel) -> NativeEditorTextInputView {
        let block = viewModel.document.blocks[0]
        return NativeEditorTextInputView(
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
