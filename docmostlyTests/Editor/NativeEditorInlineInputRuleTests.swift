import Foundation
import SwiftUI
import Testing
@testable import docmostly

@MainActor
struct NativeEditorInlineInputRuleTests {
    @Test func inlineShortcutKeepsOtherFormattingInTheBlock() throws {
        let viewModel = NativeEditorTypingFixture.viewModel(text: formattedText() + AttributedString(" and _x"))
        let length = NativeEditorTypingFixture.plainText(in: viewModel).count

        NativeEditorTypingFixture.type("_", at: length, in: viewModel)

        #expect(NativeEditorTypingFixture.plainText(in: viewModel) == "Bold link @Alice noted and x")
        try expectFormattingIsIntact(in: viewModel)
        #expect(try marks(on: "x", in: viewModel) == [ProseMirrorMark(type: "italic")])
    }

    @Test func shortcutInTheMiddleOfTextLeavesTheCaretAfterIt() throws {
        let viewModel = NativeEditorTypingFixture.viewModel(text: AttributedString("Use **bold* in here"))

        NativeEditorTypingFixture.type("*", at: 11, in: viewModel)

        #expect(NativeEditorTypingFixture.plainText(in: viewModel) == "Use bold in here")
        #expect(try NativeEditorTypingFixture.caretOffset(in: viewModel) == 8)
        #expect(try marks(on: "bold", in: viewModel) == [ProseMirrorMark(type: "bold")])
    }

    @Test(arguments: ["**bold**", "*italic*", "`code`", "~~strike~~"])
    func textTypedAfterAShortcutIsPlain(shortcut: String) throws {
        let viewModel = NativeEditorTypingFixture.viewModel(text: AttributedString(""))
        typeEachCharacter(of: shortcut + " then", in: viewModel)

        #expect(try marks(on: " then", in: viewModel) == nil)
        let firstNode = try #require(inlineNodes(in: viewModel).first)
        #expect(firstNode.marks?.count == 1)
    }

    @Test(arguments: [
        "my_var_name", "2 * 3 * 4", "5*3*4", "a ** b ** c", "~5 to ~6", "`unclosed", "[note] (aside)",
        #"\*literal\*"#, #"C:\_temp"#, "2__3__4"
    ])
    func ordinaryTextIsLeftAsTyped(text: String) {
        let viewModel = NativeEditorTypingFixture.viewModel(text: AttributedString(""))
        typeEachCharacter(of: text, in: viewModel)

        #expect(NativeEditorTypingFixture.plainText(in: viewModel) == text)
        #expect(inlineNodes(in: viewModel) == [ProseMirrorNode(type: "text", text: text)])
    }

    @Test(arguments: ["Node.js", "config.yaml", "README.md", "main.swift", "script.sh", "end.Then", "3.14"])
    func fileNamesAreNotLinked(word: String) {
        let viewModel = NativeEditorTypingFixture.viewModel(text: AttributedString(""))
        typeEachCharacter(of: word + " ", in: viewModel)

        #expect(inlineNodes(in: viewModel) == [ProseMirrorNode(type: "text", text: word + " ")])
    }

    @Test(arguments: ["example.com", "docs.example.io/start", "www.example.photography", "https://localhost:3000/x"])
    func webAddressesAreLinkedAfterWhitespace(address: String) throws {
        let viewModel = NativeEditorTypingFixture.viewModel(text: AttributedString(""))
        typeEachCharacter(of: address + " ", in: viewModel)

        #expect(try marks(on: address, in: viewModel)?.map(\.type) == ["link"])
        #expect(try marks(on: " ", in: viewModel) == nil)
    }

    @Test func autolinkKeepsOtherFormattingAndPunctuation() throws {
        let viewModel = NativeEditorTypingFixture.viewModel(
            text: formattedText() + AttributedString(" (https://example.com/a).")
        )
        let length = NativeEditorTypingFixture.plainText(in: viewModel).count

        NativeEditorTypingFixture.type(" ", at: length, in: viewModel)

        try expectFormattingIsIntact(in: viewModel)
        #expect(try marks(on: "https://example.com/a", in: viewModel) == [
            ProseMirrorMark(type: "link", attrs: ["href": .string("https://example.com/a")])
        ])
        #expect(try NativeEditorTypingFixture.caretOffset(in: viewModel) == length + 1)
    }

    @Test func typingASpaceElsewhereDoesNotTouchLiteralAddressesOrMarkdown() {
        let text = "See https://example.com/a and `code` or **bold** here"
        let viewModel = NativeEditorTypingFixture.viewModel(text: AttributedString(text))

        NativeEditorTypingFixture.type(" ", at: text.count, in: viewModel)
        NativeEditorTypingFixture.type("_", at: text.count + 1, in: viewModel)

        #expect(inlineNodes(in: viewModel) == [ProseMirrorNode(type: "text", text: text + " _")])
    }

    @Test func shortcutsIgnoreSyntaxInsideInlineCode() {
        var code = AttributedString("a*b")
        code.inlinePresentationIntent = .code
        let viewModel = NativeEditorTypingFixture.viewModel(text: AttributedString("*") + code + AttributedString(" c"))

        NativeEditorTypingFixture.type("*", at: 6, in: viewModel)

        #expect(NativeEditorTypingFixture.plainText(in: viewModel) == "a*b c")
        #expect(inlineNodes(in: viewModel).first?.marks?.map(\.type) == ["italic", "code"])
    }

    @Test func offsetsSurviveACombiningAccentAtAFormattingBoundary() {
        var bold = AttributedString("Cafe")
        bold.inlinePresentationIntent = .stronglyEmphasized
        let viewModel = NativeEditorTypingFixture.viewModel(text: bold + AttributedString("\u{301} and *more"))

        NativeEditorTypingFixture.type("*", at: 14, in: viewModel)

        #expect(NativeEditorTypingFixture.plainText(in: viewModel) == "Cafe\u{301} and more")
        #expect(inlineNodes(in: viewModel).last?.text == "more")
        #expect(inlineNodes(in: viewModel).last?.marks == [ProseMirrorMark(type: "italic")])
    }

    @Test func linkShortcutFormatsTheLabelInPlace() throws {
        var label = AttributedString("docs")
        label.inlinePresentationIntent = .stronglyEmphasized
        let viewModel = NativeEditorTypingFixture.viewModel(
            text: AttributedString("See [") + label + AttributedString("](https://example.com/a_b_c")
        )
        let length = NativeEditorTypingFixture.plainText(in: viewModel).count

        NativeEditorTypingFixture.type(")", at: length, in: viewModel)

        #expect(NativeEditorTypingFixture.plainText(in: viewModel) == "See docs")
        #expect(try marks(on: "docs", in: viewModel) == [
            ProseMirrorMark(type: "bold"),
            ProseMirrorMark(type: "link", attrs: ["href": .string("https://example.com/a_b_c")])
        ])
    }

    @Test func inlineMathBecomesOneAtomAndKeepsTheRest() throws {
        var emphasized = AttributedString("mc")
        emphasized.inlinePresentationIntent = .emphasized
        let viewModel = NativeEditorTypingFixture.viewModel(
            text: formattedText() + AttributedString(" $$E = ") + emphasized + AttributedString("^2$")
        )
        let length = NativeEditorTypingFixture.plainText(in: viewModel).count

        NativeEditorTypingFixture.type("$", at: length, in: viewModel)

        try expectFormattingIsIntact(in: viewModel)
        let formulas = inlineNodes(in: viewModel).filter { $0.type == "mathInline" }
        #expect(formulas.map { $0.attrs?["text"] } == [.string("E = mc^2")])
    }

    @Test func nestedMarkdownArrivingAtOnceIsFormatted() throws {
        let viewModel = NativeEditorTypingFixture.viewModel(text: AttributedString(""))

        NativeEditorTypingFixture.type(#"**bold _both_ a\*b** and *it*"#, at: 0, in: viewModel)

        #expect(NativeEditorTypingFixture.plainText(in: viewModel) == "bold both a*b and it")
        #expect(try marks(on: "both", in: viewModel) == [
            ProseMirrorMark(type: "bold"),
            ProseMirrorMark(type: "italic")
        ])
        #expect(try marks(on: "it", in: viewModel) == [ProseMirrorMark(type: "italic")])
        #expect(try NativeEditorTypingFixture.caretOffset(in: viewModel) == 20)
    }

    @Test func inlineShortcutIsItsOwnUndoStep() {
        let viewModel = NativeEditorTypingFixture.viewModel(text: AttributedString(""))
        typeEachCharacter(of: "a **b** c", in: viewModel)
        #expect(NativeEditorTypingFixture.plainText(in: viewModel) == "a b c")

        viewModel.undo()
        #expect(NativeEditorTypingFixture.plainText(in: viewModel) == "a b")
        viewModel.undo()
        #expect(NativeEditorTypingFixture.plainText(in: viewModel) == "a **b*")
        viewModel.undo()
        #expect(NativeEditorTypingFixture.plainText(in: viewModel).isEmpty)
    }

    private func typeEachCharacter(of text: String, in viewModel: NativeRichEditorViewModel) {
        for character in text {
            let offset = (try? NativeEditorTypingFixture.caretOffset(in: viewModel)) ?? 0
            NativeEditorTypingFixture.type(String(character), at: offset, in: viewModel)
        }
    }

    /// "Bold" in bold, a link, a mention, and a commented word.
    private func formattedText() -> AttributedString {
        var bold = AttributedString("Bold")
        bold.inlinePresentationIntent = .stronglyEmphasized
        var link = AttributedString("link")
        NativeEditorDocument.applyLinkMark(href: "https://example.com/doc", isInternal: false, to: &link)
        var mention = AttributedString("@Alice")
        mention[NativeEditorMentionAttribute.self] = NativeEditorMention(label: "Alice", entityType: "user")
        var comment = AttributedString("noted")
        comment.setNativeEditorInlineComments([
            NativeEditorInlineCommentMark(commentID: "comment-1", isResolved: false)
        ])
        let space = AttributedString(" ")
        return bold + space + link + space + mention + space + comment
    }

    private func expectFormattingIsIntact(in viewModel: NativeRichEditorViewModel) throws {
        #expect(try marks(on: "Bold", in: viewModel) == [ProseMirrorMark(type: "bold")])
        #expect(try marks(on: "link", in: viewModel)?.map(\.type) == ["link"])
        #expect(try marks(on: "noted", in: viewModel)?.map(\.type) == ["comment"])
        let mention = try #require(inlineNodes(in: viewModel).first { $0.type == "mention" })
        #expect(mention.attrs?["label"] == .string("Alice"))
    }

    private func inlineNodes(in viewModel: NativeRichEditorViewModel) -> [ProseMirrorNode] {
        viewModel.document.proseMirrorDocument.content.first?.content ?? []
    }

    private func marks(on text: String, in viewModel: NativeRichEditorViewModel) throws -> [ProseMirrorMark]? {
        try #require(inlineNodes(in: viewModel).first { $0.text == text }).marks
    }
}
