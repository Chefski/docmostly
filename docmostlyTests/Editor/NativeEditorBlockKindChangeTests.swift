import Foundation
import Testing
@testable import docmostly

@MainActor
struct NativeEditorBlockKindChangeTests {
    private let first = Self.paragraph("First")
    private let second = Self.paragraph("Second")
    private let code = ProseMirrorNode(type: "codeBlock", content: [ProseMirrorNode(type: "text", text: "let x = 1")])

    @Test func bulletKeepsItsOtherContentAsATask() throws {
        let viewModel = viewModel(for: list("bulletList", item: "listItem", content: [first, second, code]))

        viewModel.setActiveBlockKind(.taskListItem(isChecked: false))

        let saved = viewModel.document.proseMirrorDocument.content
        #expect(saved.map(\.type) == ["taskList"])
        let item = try #require(saved.first?.content?.first)
        #expect(item.type == "taskItem")
        #expect(item.content == [first, second, code])
    }

    @Test func taskKeepsItsOtherContentAsABulletWithoutACheckedState() throws {
        let viewModel = viewModel(for: list(
            "taskList",
            item: "taskItem",
            attrs: ["checked": .bool(true), "id": .string("item-1")],
            content: [first, second]
        ))

        viewModel.setActiveBlockKind(.bulletListItem)

        let item = try #require(viewModel.document.proseMirrorDocument.content.first?.content?.first)
        #expect(item.type == "listItem")
        #expect(item.attrs == ["id": .string("item-1")])
        #expect(item.content == [first, second])
    }

    @Test(arguments: ["listItem", "blockquote"])
    func otherContentBecomesBlocksWhenTheNewKindCannotHoldIt(containerType: String) {
        let node = containerType == "blockquote"
            ? ProseMirrorNode(type: "blockquote", content: [first, second, code])
            : list("bulletList", item: "listItem", content: [first, second, code])
        let viewModel = viewModel(for: node)

        viewModel.setActiveBlockKind(.heading(level: 2))

        let saved = viewModel.document.proseMirrorDocument.content
        #expect(saved.map(\.type) == ["heading", "paragraph", "codeBlock"])
        #expect(Array(saved.dropFirst()) == [second, code])

        viewModel.setActiveBlockKind(.bulletListItem)
        #expect(viewModel.document.proseMirrorDocument.content.first?.content?.first?.content?.count == 1)
    }

    @Test func nestedItemsAreNotDuplicated() {
        let nested = list("bulletList", item: "listItem", content: [Self.paragraph("Nested")])
        let viewModel = viewModel(for: list("bulletList", item: "listItem", content: [first, second, nested]))

        viewModel.setActiveBlockKind(.paragraph)

        #expect(viewModel.document.blocks.map { String($0.text.characters) } == ["First", "Second", "Nested"])
    }

    @Test func undoPutsTheOtherContentBack() {
        let node = list("bulletList", item: "listItem", content: [first, second])
        let viewModel = viewModel(for: node)

        viewModel.setActiveBlockKind(.paragraph)
        viewModel.undo()

        #expect(viewModel.document.proseMirrorDocument.content == [node])
    }

    private static func paragraph(_ text: String) -> ProseMirrorNode {
        ProseMirrorNode(
            type: "paragraph",
            attrs: ["id": .string(text)],
            content: [ProseMirrorNode(type: "text", text: text)]
        )
    }

    private func list(
        _ type: String,
        item: String,
        attrs: [String: ProseMirrorJSONValue]? = nil,
        content: [ProseMirrorNode]
    ) -> ProseMirrorNode {
        ProseMirrorNode(type: type, content: [ProseMirrorNode(type: item, attrs: attrs, content: content)])
    }

    private func viewModel(for node: ProseMirrorNode) -> NativeRichEditorViewModel {
        let viewModel = NativeRichEditorViewModel(pageID: "page-1", initialTitle: "Page")
        viewModel.document = NativeEditorDocument(proseMirrorDocument: ProseMirrorDocument(content: [node]))
        viewModel.resetEditingHistory()
        viewModel.focus(blockID: viewModel.document.blocks[0].id)
        return viewModel
    }
}
