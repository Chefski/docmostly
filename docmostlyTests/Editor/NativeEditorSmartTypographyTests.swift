import Foundation
import SwiftUI
import Testing
@testable import docmostly

@MainActor
struct NativeEditorSmartTypographyTests {
    @Test func replacementKeepsFormattingAndCaret() throws {
        var bold = AttributedString("Bold (c")
        bold.inlinePresentationIntent = .stronglyEmphasized
        let viewModel = NativeEditorTypingFixture.viewModel(text: bold + AttributedString(" plain"))

        NativeEditorTypingFixture.type(")", at: 7, in: viewModel)

        #expect(NativeEditorTypingFixture.plainText(in: viewModel) == "Bold © plain")
        #expect(try NativeEditorTypingFixture.caretOffset(in: viewModel) == 6)
        #expect(viewModel.document.proseMirrorDocument.content.first?.content == [
            ProseMirrorNode(type: "text", marks: [ProseMirrorMark(type: "bold")], text: "Bold ©"),
            ProseMirrorNode(type: "text", text: " plain")
        ])
    }

    @Test func textThatWasAlreadyThereIsNotRewritten() {
        let text = "A 501(c) group -> wait..."
        let viewModel = NativeEditorTypingFixture.viewModel(text: AttributedString(text))

        NativeEditorTypingFixture.type("!", at: 1, in: viewModel)

        #expect(NativeEditorTypingFixture.plainText(in: viewModel) == "A! 501(c) group -> wait...")
    }

    @Test func inlineCodeIsNotRewritten() {
        var code = AttributedString("wait..")
        code.inlinePresentationIntent = .code
        let viewModel = NativeEditorTypingFixture.viewModel(text: code)

        NativeEditorTypingFixture.type(".", at: 6, in: viewModel)

        #expect(NativeEditorTypingFixture.plainText(in: viewModel) == "wait...")
    }

    @Test(arguments: [
        ("Wait... A -> B", "Wait… A → B"),
        ("A <- B -- C ", "A ← B – C "),
        ("(c) and (r)", "© and ®"),
        ("....", "….")
    ])
    func textArrivingAtOnceIsNormalized(text: String, expected: String) {
        let viewModel = NativeEditorTypingFixture.viewModel(text: AttributedString(""))

        NativeEditorTypingFixture.type(text, at: 0, in: viewModel)

        #expect(NativeEditorTypingFixture.plainText(in: viewModel) == expected)
    }
}
