import Foundation
import Observation
import SwiftUI
import Testing
@testable import docmostly

@MainActor
struct NativeEditorSearchReplaceTests {
    @Test func replacingKeepsFormattingInTheBlock() throws {
        var bold = AttributedString("old plan")
        bold.inlinePresentationIntent = .stronglyEmphasized
        var link = AttributedString("old docs")
        NativeEditorDocument.applyLinkMark(href: "https://example.com", isInternal: false, to: &link)
        let viewModel = viewModel(blocks: [
            paragraph(AttributedString("The ") + bold + AttributedString(" and ") + link)
        ])
        viewModel.searchQuery = "old"
        viewModel.replacementText = "newer"

        viewModel.replaceAllSearchMatches()

        let nodes = try #require(viewModel.document.proseMirrorDocument.content.first?.content)
        #expect(nodes == [
            ProseMirrorNode(type: "text", text: "The "),
            ProseMirrorNode(type: "text", marks: [ProseMirrorMark(type: "bold")], text: "newer plan"),
            ProseMirrorNode(type: "text", text: " and "),
            ProseMirrorNode(
                type: "text",
                marks: [ProseMirrorMark(type: "link", attrs: ["href": .string("https://example.com")])],
                text: "newer docs"
            )
        ])
        #expect(viewModel.undoStack.count == 1)
        #expect(viewModel.searchMatches.isEmpty)
    }

    @Test func replacingOneMatchLeavesTheOthers() {
        let viewModel = viewModel(blocks: [paragraph("one old, two old, three old")])
        viewModel.searchQuery = "old"
        viewModel.replacementText = "new"
        viewModel.selectNextSearchMatch()

        viewModel.replaceCurrentSearchMatch()

        #expect(String(viewModel.document.blocks[0].text.characters) == "one old, two new, three old")
        #expect(viewModel.searchMatches.count == 2)
    }

    /// Saving ignores the preview text of a callout and of blocks with unknown inline content.
    @Test func replacingSkipsTextThatWouldNotBeSaved() {
        let source = ProseMirrorDocument(content: [
            ProseMirrorNode(type: "callout", attrs: ["type": .string("info")], content: [
                textNode(type: "paragraph", "old callout")
            ]),
            ProseMirrorNode(type: "paragraph", content: [
                ProseMirrorNode(type: "text", marks: [ProseMirrorMark(type: "sparkle")], text: "old unknown")
            ]),
            textNode(type: "paragraph", "old text")
        ])
        let viewModel = viewModel(blocks: NativeEditorDocument(proseMirrorDocument: source).blocks)
        viewModel.searchQuery = "old"
        viewModel.replacementText = "new"
        #expect(viewModel.searchMatches.count == 3)

        viewModel.replaceAllSearchMatches()

        #expect(viewModel.document.blocks.map { String($0.text.characters) } == [
            "old callout", "old unknown", "new text"
        ])
    }

    @Test func replacingSkipsMentions() throws {
        var mention = AttributedString("@Alice")
        mention[NativeEditorMentionAttribute.self] = NativeEditorMention(label: "Alice", entityType: "user")
        let viewModel = viewModel(blocks: [paragraph(mention + AttributedString(" and Alice"))])
        viewModel.searchQuery = "Alice"
        viewModel.replacementText = "Bob"

        viewModel.replaceAllSearchMatches()

        #expect(String(viewModel.document.blocks[0].text.characters) == "@Alice and Bob")
        let nodes = try #require(viewModel.document.proseMirrorDocument.content.first?.content)
        #expect(nodes.map(\.type) == ["mention", "text"])
        #expect(nodes[0].attrs?["label"] == .string("Alice"))
    }

    @Test func navigationAndReplaceAllWriteTheDocumentOnce() throws {
        let viewModel = viewModel(blocks: (0..<40).map { paragraph(AttributedString("row \($0) old")) })
        viewModel.searchQuery = "old"
        viewModel.replacementText = "new"
        let writes = DocumentWriteCounter(viewModel: viewModel)

        viewModel.selectNextSearchMatch()
        #expect(writes.count == 1)

        viewModel.replaceAllSearchMatches()
        #expect(writes.count == 2)
        #expect(viewModel.document.blocks.allSatisfy { String($0.text.characters).hasSuffix("new") })
    }

    @Test func matchesAreCurrentAfterAnEditWithManyWrites() {
        let viewModel = viewModel(blocks: (1...4).map { ordinal in
            NativeEditorBlock(kind: .orderedListItem(ordinal: ordinal), text: "old item", alignment: .left)
        })
        viewModel.searchQuery = "old"

        viewModel.splitBlock(viewModel.document.blocks[0].id, at: 3)

        #expect(viewModel.document.blocks.map(\.kind) == (1...5).map { .orderedListItem(ordinal: $0) })
        #expect(viewModel.searchMatches.map(\.blockIndex) == [0, 2, 3, 4])
    }

    private func viewModel(blocks: [NativeEditorBlock]) -> NativeRichEditorViewModel {
        let viewModel = NativeRichEditorViewModel(pageID: "page-1", initialTitle: "Page")
        viewModel.document = NativeEditorDocument(blocks: blocks)
        viewModel.resetEditingHistory()
        return viewModel
    }

    private func paragraph(_ text: AttributedString) -> NativeEditorBlock {
        NativeEditorBlock(kind: .paragraph, text: text, alignment: .left)
    }

    private func textNode(type: String, _ text: String) -> ProseMirrorNode {
        ProseMirrorNode(type: type, content: [ProseMirrorNode(type: "text", text: text)])
    }
}

/// Counts the document writes that views are told about, including writes to a single block.
@MainActor
private final class DocumentWriteCounter {
    private(set) var count = 0
    private let viewModel: NativeRichEditorViewModel

    init(viewModel: NativeRichEditorViewModel) {
        self.viewModel = viewModel
        track()
    }

    private func track() {
        withObservationTracking {
            _ = viewModel.document
        } onChange: { [weak self] in
            MainActor.assumeIsolated {
                self?.count += 1
                self?.track()
            }
        }
    }
}
