import Foundation
import SwiftUI
import Testing
@testable import docmostly

@MainActor
struct NativeEditorBlockShortcutTests {
    @Test(arguments: ["# comment", "- item", "> quote", "1. step", "```", ":::info"])
    func editingCodeNeverConvertsTheBlock(code: String) {
        let viewModel = viewModel(kind: .codeBlock(language: "sh"), text: AttributedString(code))

        type(" ", at: code.count, in: viewModel)

        #expect(viewModel.document.blocks[0].kind == .codeBlock(language: "sh"))
        #expect(plainText(in: viewModel) == code + " ")
    }

    @Test(arguments: [NativeEditorBlockKind.heading(level: 2), .blockquote, .bulletListItem])
    func editingNumberedTextKeepsTheBlockKind(kind: NativeEditorBlockKind) {
        let viewModel = viewModel(kind: kind, text: AttributedString("1. Overview"))

        type("s", at: 11, in: viewModel)

        #expect(viewModel.document.blocks[0].kind == kind)
        #expect(plainText(in: viewModel) == "1. Overviews")
    }

    @Test func editingAParagraphThatAlreadyLooksLikeAListKeepsIt() {
        let viewModel = viewModel(text: AttributedString("- not a list"))

        type("!", at: 12, in: viewModel)

        #expect(viewModel.document.blocks[0].kind == .paragraph)
        #expect(plainText(in: viewModel) == "- not a list!")
    }

    @Test func shortcutBeforeExistingTextKeepsFormattingAndCaret() throws {
        var text = AttributedString("#Plan ")
        var bold = AttributedString("today")
        bold.inlinePresentationIntent = .stronglyEmphasized
        text += bold
        let viewModel = viewModel(text: text)

        type(" ", at: 1, in: viewModel)

        #expect(viewModel.document.blocks[0].kind == .heading(level: 1))
        #expect(plainText(in: viewModel) == "Plan today")
        #expect(try caretOffset(in: viewModel) == 0)
        let nodes = try #require(viewModel.document.proseMirrorDocument.content.first?.content)
        #expect(nodes.last == ProseMirrorNode(type: "text", marks: [ProseMirrorMark(type: "bold")], text: "today"))
    }

    @Test func codeFenceTypedBeforeExistingTextKeepsItAsCode() throws {
        let viewModel = viewModel(text: AttributedString("``let value = 1"))

        type("`", at: 2, in: viewModel)

        #expect(viewModel.document.blocks[0].kind == .codeBlock(language: nil))
        #expect(plainText(in: viewModel) == "let value = 1")
        #expect(try caretOffset(in: viewModel) == 0)
    }

    @Test func codeFenceArrivingWithALanguageUsesIt() {
        let viewModel = viewModel(text: AttributedString(""))

        type("```swift", at: 0, in: viewModel)

        #expect(viewModel.document.blocks[0].kind == .codeBlock(language: "swift"))
        #expect(plainText(in: viewModel).isEmpty)
    }

    @Test func codeFenceArrivingWithCodeKeepsTheCode() {
        let viewModel = viewModel(text: AttributedString(""))

        type("```swift\nlet value = 1", at: 0, in: viewModel)

        #expect(viewModel.document.blocks[0].kind == .codeBlock(language: nil))
        #expect(plainText(in: viewModel) == "swift\nlet value = 1")
    }

    @Test func calloutShortcutDoesNotReplaceAnExistingWord() {
        let viewModel = viewModel(text: AttributedString("::Overview "))

        type(":", at: 0, in: viewModel)

        #expect(viewModel.document.blocks[0].kind == .paragraph)
        #expect(plainText(in: viewModel) == ":::Overview ")
    }

    @Test func shortcutThatCannotHoldAMentionLeavesTheParagraphAlone() {
        var mention = AttributedString("@Alice")
        mention[NativeEditorMentionAttribute.self] = NativeEditorMention(label: "Alice", entityType: "user")
        let viewModel = viewModel(text: AttributedString("``") + mention)

        type("`", at: 2, in: viewModel)

        #expect(viewModel.document.blocks[0].kind == .paragraph)
        #expect(viewModel.document.blocks[0].text.runs.contains { $0[NativeEditorMentionAttribute.self] != nil })
    }

    @Test(arguments: [
        ("---", "horizontalRule"),
        ("::: ", "callout"),
        (":::details ", "details"),
        ("$$$E = mc^2$$$", "mathBlock")
    ])
    func shortcutsOnServerParagraphsAreSaved(shortcut: String, nodeType: String) throws {
        let viewModel = NativeRichEditorViewModel(pageID: "page-1", initialTitle: "Page")
        viewModel.document = NativeEditorDocument(proseMirrorDocument: ProseMirrorDocument(content: [
            ProseMirrorNode(type: "paragraph", attrs: ["id": .string("server-id")])
        ]))
        viewModel.resetEditingHistory()
        viewModel.focus(blockID: viewModel.document.blocks[0].id)
        #expect(viewModel.document.blocks[0].rawNode != nil)

        type(shortcut, at: 0, in: viewModel)

        let node = try #require(viewModel.document.proseMirrorDocument.content.first)
        #expect(node.type == nodeType)
        if nodeType == "mathBlock" {
            #expect(node.attrs?["text"] == .string("E = mc^2"))
        }

        viewModel.undo()

        let restored = try #require(viewModel.document.proseMirrorDocument.content.first)
        #expect(restored.type == "paragraph")
        #expect(restored.attrs?["id"] == .string("server-id"))
    }

    @Test func headingShortcutKeepsServerParagraphNode() {
        let viewModel = NativeRichEditorViewModel(pageID: "page-1", initialTitle: "Page")
        viewModel.document = NativeEditorDocument(proseMirrorDocument: ProseMirrorDocument(content: [
            ProseMirrorNode(type: "paragraph", attrs: ["id": .string("server-id")])
        ]))
        viewModel.resetEditingHistory()
        viewModel.focus(blockID: viewModel.document.blocks[0].id)

        type("- ", at: 0, in: viewModel)

        #expect(viewModel.document.blocks[0].kind == .bulletListItem)
        let paragraph = viewModel.document.proseMirrorDocument.content.first?.content?.first?.content?.first
        #expect(paragraph?.attrs?["id"] == .string("server-id"))
    }

    /// The focused text view takes the emptied text for an echo of its own typing, so it still holds the prefix when
    /// the next character arrives.
    @Test func prefixSentAgainByTheTextViewIsRemoved() {
        let viewModel = viewModel(text: AttributedString(""))
        type("#", at: 0, in: viewModel)
        type(" ", at: 1, in: viewModel)
        #expect(viewModel.document.blocks[0].kind == .heading(level: 1))
        #expect(plainText(in: viewModel).isEmpty)

        viewModel.handleDocumentChanged()
        viewModel.document.blocks[0].text = AttributedString("# T")
        viewModel.handleDocumentChanged()

        #expect(viewModel.document.blocks[0].kind == .heading(level: 1))
        #expect(plainText(in: viewModel) == "T")

        type("# ", at: 0, in: viewModel)
        type("!", at: 3, in: viewModel)
        #expect(viewModel.document.blocks[0].kind == .heading(level: 1))
    }

    @Test func prefixCanBeTypedAgainAfterUndo() {
        let viewModel = viewModel(text: AttributedString(""))
        type("#", at: 0, in: viewModel)
        type(" ", at: 1, in: viewModel)
        viewModel.undo()
        #expect(plainText(in: viewModel) == "#")

        type(" ", at: 1, in: viewModel)

        #expect(viewModel.document.blocks[0].kind == .heading(level: 1))
        #expect(plainText(in: viewModel).isEmpty)
    }

    @Test func restorationTokenChangesOnlyWhenTextIsRewrittenBehindTheTextView() {
        let viewModel = viewModel(text: AttributedString(""))
        type("a", at: 0, in: viewModel)
        type("b", at: 1, in: viewModel)
        let typedToken = viewModel.textRestorationToken
        #expect(typedToken == 0)

        viewModel.undo()
        let undoToken = viewModel.textRestorationToken
        #expect(undoToken != typedToken)

        viewModel.redo()
        let redoToken = viewModel.textRestorationToken
        #expect(redoToken != undoToken)

        viewModel.undo()
        let shortcutBaseline = viewModel.textRestorationToken
        type("# ", at: 0, in: viewModel)
        #expect(viewModel.textRestorationToken != shortcutBaseline)
    }
}

@MainActor
private func viewModel(
    kind: NativeEditorBlockKind = .paragraph,
    text: AttributedString
) -> NativeRichEditorViewModel {
    NativeEditorTypingFixture.viewModel(kind: kind, text: text)
}

@MainActor
private func type(_ insertion: String, at offset: Int, in viewModel: NativeRichEditorViewModel) {
    NativeEditorTypingFixture.type(insertion, at: offset, in: viewModel)
}

@MainActor
private func plainText(in viewModel: NativeRichEditorViewModel) -> String {
    NativeEditorTypingFixture.plainText(in: viewModel)
}

@MainActor
private func caretOffset(in viewModel: NativeRichEditorViewModel) throws -> Int {
    try NativeEditorTypingFixture.caretOffset(in: viewModel)
}
