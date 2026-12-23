import Foundation
import SwiftUI
import Testing
@testable import docmostly

struct NativeEditorBlockPresentationTests {
    @Test func cardLabelsIncludeTheNameAndDetails() {
        #expect(
            NativeEditorBlockCardLabel.text(kind: "File attachment", title: "report.pdf", subtitle: "2 MB")
                == "File attachment, report.pdf, 2 MB"
        )
        #expect(NativeEditorBlockCardLabel.text(kind: "Video", title: "Video", subtitle: "Demo") == "Video, Demo")
        #expect(NativeEditorBlockCardLabel.text(kind: "Subpages", title: "Subpages", subtitle: nil) == "Subpages")
        #expect(NativeEditorBlockCardLabel.text(kind: "PDF", title: "PDF", subtitle: "") == "PDF")
    }

    @Test(arguments: [
        ("/", true),
        ("/heading 1", true),
        ("Ship /status", true),
        ("either / or", false),
        ("either / ", false),
        ("either / or /to", true),
        ("No slash", false)
    ])
    func slashMenuStaysClosedWhenASpaceFollowsTheSlash(text: String, offersCommands: Bool) {
        let block = NativeEditorBlock(kind: .paragraph, text: AttributedString(text), alignment: .left)

        #expect(NativeEditorSlashMenuPolicy.offersCommands(in: block) == offersCommands)
    }

    @Test func slashMenuLooksOnlyAtTextBeforeTheCaret() {
        let text = AttributedString("/to and / or")
        let block = NativeEditorBlock(
            kind: .paragraph,
            text: text,
            alignment: .left,
            selection: NativeEditorCharacterRange.attributedSelection(for: 3..<3, in: text)
        )

        #expect(NativeEditorSlashMenuPolicy.offersCommands(in: block))
    }
}
