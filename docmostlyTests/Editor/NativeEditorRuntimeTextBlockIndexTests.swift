import Foundation
import Observation
import SwiftUI
import Testing
@testable import docmostly

@MainActor
struct NativeEditorRuntimeTextBlockIndexTests {
    @Test func countsOnlyTheTextBlocksThatTheRuntimeCounts() {
        let document = mixedDocument()
        let indexes = document.blocks.indices.map {
            NativeEditorRemotePresenceProjection.textBlockIndex(forRootBlockAt: $0, in: document)
        }

        // Paragraph, divider, paragraph, table (2 cells), quote (2 paragraphs), callout (2), list (3), paragraph.
        #expect(indexes == [0, nil, 1, nil, 4, nil, 8, 9, 10, 11])
        #expect(NativeEditorRemotePresenceProjection.textBlockIndex(forRootBlockAt: 99, in: document) == nil)
    }

    @Test func matchesTheIndexTheBundledRuntimeUses() async throws {
        let document = mixedDocument()
        let engine = try NativeEditorJSCRDTDocumentEngine(
            pageID: "page-1",
            title: "Page",
            document: NativeEditorDocument(),
            runtimeSource: NativeEditorJSCRDTRuntimeSource.bundled(in: .main)
        )
        _ = try await engine.flushPendingLocalChanges(title: "Page", document: document)

        for (blockIndex, block) in document.blocks.enumerated() {
            guard
                let textBlockIndex = NativeEditorRemotePresenceProjection.textBlockIndex(
                    forRootBlockAt: blockIndex,
                    in: document
                )
            else { continue }

            // Only the right block is long enough to hold a caret at its own end.
            let end = NativeEditorRemoteTextPosition(
                blockIndex: textBlockIndex,
                characterOffset: String(block.text.characters).utf16.count
            )
            let cursor = try #require(try await engine.encodeLocalAwarenessCursor(
                for: NativeEditorLocalTextSelection(anchor: end, head: end)
            ))
            let resolved = try #require(try await engine.resolveRemoteCursor(NativeEditorRemoteCursor(
                id: "client-1",
                name: "Alice",
                colorName: "#958DF1",
                cursor: cursor
            )))
            let projection = NativeEditorRemotePresenceProjection(document: document, cursors: [resolved])
            #expect(projection.segments(scope: [], blockIndex: blockIndex).first?.caretOffset == end.characterOffset)
        }
    }

    @Test func localSelectionAfterADividerUsesTheRuntimeIndex() {
        let viewModel = NativeRichEditorViewModel(pageID: "page-1", initialTitle: "Page")
        viewModel.document = NativeEditorDocument(blocks: [
            NativeEditorBlock(kind: .divider, text: "Divider", alignment: .left),
            NativeEditorBlock(kind: .paragraph, text: "First", alignment: .left),
            NativeEditorBlock(kind: .paragraph, text: "Second", alignment: .left)
        ])
        viewModel.focus(blockID: viewModel.document.blocks[2].id)

        #expect(viewModel.currentLocalTextSelection()?.anchor.blockIndex == 1)
    }

    @Test func commentSelectionWaitsForPendingEditsAndUsesTheRuntimeIndex() async throws {
        let engine = OrderRecordingCRDTEngine()
        let viewModel = commentViewModel(engine: engine)
        let context = try commentContext(in: viewModel)

        viewModel.document.blocks[1].text = "Edited"
        viewModel.handleDocumentChanged()
        let selection = await viewModel.inlineCommentYjsSelection(for: context)

        #expect(selection != nil)
        #expect(engine.events == ["integrate", "encode block 2"])
    }

    @Test func commentSelectionIsDroppedWhenItsTextChangesWhileWaiting() async throws {
        let engine = OrderRecordingCRDTEngine()
        let viewModel = commentViewModel(engine: engine)
        let context = try commentContext(in: viewModel)
        engine.onIntegrate = { [weak viewModel] in
            viewModel?.document.blocks[3].text = "Changed"
        }

        viewModel.document.blocks[1].text = "Edited"
        viewModel.handleDocumentChanged()
        let selection = await viewModel.inlineCommentYjsSelection(for: context)

        #expect(selection == nil)
        #expect(engine.events == ["integrate"])
    }

    @Test func editingWithoutRemoteCursorsLeavesThePresenceProjectionAlone() {
        let viewModel = NativeRichEditorViewModel(pageID: "page-1", initialTitle: "Page")
        var didChange = false
        withObservationTracking {
            _ = viewModel.remotePresenceProjection
        } onChange: {
            MainActor.assumeIsolated { didChange = true }
        }

        viewModel.document = mixedDocument()
        viewModel.document.blocks[0].text = "Typed"

        #expect(didChange == false)
    }

    @Test func blockCountMatchesTheBlocksThatDecodingBuilds() {
        for node in mixedDocument().proseMirrorDocument.content {
            #expect(NativeEditorDocument.blockCount(from: node) == NativeEditorDocument.blocks(from: node).count)
        }
        let emptyList = ProseMirrorNode(type: "bulletList", content: [])
        #expect(NativeEditorDocument.blockCount(from: emptyList) == 0)
    }

    private func mixedDocument() -> NativeEditorDocument {
        NativeEditorDocument(proseMirrorDocument: ProseMirrorDocument(content: [
            paragraph("Introduction"),
            ProseMirrorNode(type: "horizontalRule"),
            paragraph("After the divider"),
            ProseMirrorNode(type: "table", content: [ProseMirrorNode(type: "tableRow", content: [
                ProseMirrorNode(type: "tableCell", content: [paragraph("a")]),
                ProseMirrorNode(type: "tableCell", content: [paragraph("b")])
            ])]),
            ProseMirrorNode(type: "blockquote", content: [paragraph("Quoted text"), paragraph("c")]),
            ProseMirrorNode(type: "callout", attrs: ["type": .string("info")], content: [
                paragraph("d"), paragraph("e")
            ]),
            ProseMirrorNode(type: "bulletList", content: [
                ProseMirrorNode(type: "listItem", content: [
                    paragraph("Parent item"),
                    ProseMirrorNode(type: "orderedList", content: [
                        ProseMirrorNode(type: "listItem", content: [paragraph("Nested item one")])
                    ])
                ]),
                ProseMirrorNode(type: "listItem", content: [paragraph("Second item")])
            ]),
            paragraph("The last paragraph")
        ]))
    }

    private func paragraph(_ text: String) -> ProseMirrorNode {
        ProseMirrorNode(type: "paragraph", content: [ProseMirrorNode(type: "text", text: text)])
    }

    /// The commented paragraph is the fourth block, but only the third one with text.
    private func commentViewModel(engine: OrderRecordingCRDTEngine) -> NativeRichEditorViewModel {
        let viewModel = NativeRichEditorViewModel(
            pageID: "page-1",
            initialTitle: "Page",
            crdtDocumentEngine: engine
        )
        viewModel.document = NativeEditorDocument(blocks: [
            NativeEditorBlock(kind: .divider, text: "Divider", alignment: .left),
            NativeEditorBlock(kind: .paragraph, text: "Draft", alignment: .left),
            NativeEditorBlock(kind: .codeBlock(language: nil), text: "let a = 1", alignment: .left),
            NativeEditorBlock(kind: .paragraph, text: "Comment here", alignment: .left)
        ])
        viewModel.resetEditingHistory()
        return viewModel
    }

    private func commentContext(in viewModel: NativeRichEditorViewModel) throws -> NativeEditorInlineCommentContext {
        let block = viewModel.document.blocks[3]
        let range = try #require(block.text.range(of: "here"))
        return NativeEditorInlineCommentContext(
            blockID: block.id,
            selectedText: "here",
            selection: AttributedTextSelection(range: range)
        )
    }
}

@MainActor
private final class OrderRecordingCRDTEngine: NativeEditorCRDTDocumentEngine {
    var events: [String] = []
    var onIntegrate: () -> Void = { }

    func encodeStateVector() async throws -> Data { Data() }

    func encodeStateAsUpdate(for stateVector: Data) async throws -> Data { Data() }

    func applyRemoteUpdate(_ update: Data) async throws { }

    func integrateLocalChange(_ change: NativeEditorCRDTLocalChange) async throws {
        await Task.yield()
        events.append("integrate")
        onIntegrate()
    }

    func resolveRemoteCursor(_ cursor: NativeEditorRemoteCursor) async throws -> NativeEditorResolvedRemoteCursor? {
        nil
    }

    func flushPendingLocalChanges(
        title: String,
        document: NativeEditorDocument
    ) async throws -> NativeEditorCRDTSaveResult {
        NativeEditorCRDTSaveResult()
    }

    func encodeInlineCommentSelection(
        for selection: NativeEditorLocalTextSelection
    ) async throws -> NativeEditorYjsSelection? {
        events.append("encode block \(selection.anchor.blockIndex)")
        let position = NativeEditorYjsSelectionPosition(
            type: NativeEditorYjsID(client: 1, clock: 1),
            targetName: nil,
            item: nil,
            assoc: 0
        )
        return NativeEditorYjsSelection(anchor: position, head: position)
    }
}
