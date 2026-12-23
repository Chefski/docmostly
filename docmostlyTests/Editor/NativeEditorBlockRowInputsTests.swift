import Foundation
import SwiftUI
import Testing
@testable import docmostly

/// A row is skipped when its inputs are equal, so every input has to count.
@MainActor
struct NativeEditorBlockRowInputsTests {
    private let viewModel = NativeRichEditorViewModel(pageID: "page-1", initialTitle: "Page")

    @Test func rowsWithTheSameInputsAreEqual() {
        #expect(inputs() == inputs())
    }

    @Test func everyInputMakesARowDifferent() {
        let otherViewModel = NativeRichEditorViewModel(pageID: "page-1", initialTitle: "Page")
        let variations: [(String, NativeEditorBlockRowInputs)] = [
            ("editor", inputs(editorID: ObjectIdentifier(otherViewModel))),
            ("block ID", inputs(block: block(id: UUID()))),
            ("text", inputs(block: block(text: "Body!"))),
            ("kind", inputs(block: block(kind: .heading(level: 1)))),
            ("alignment", inputs(block: block(alignment: .center))),
            ("indent level", inputs(block: block(indentLevel: 1))),
            ("inline content", inputs(block: block(inlineContent: []))),
            ("raw node", inputs(block: block(rawNode: ProseMirrorNode(type: "paragraph")))),
            ("inline marks", inputs(block: block(intent: .stronglyEmphasized))),
            ("selection", inputs(block: block(caretOffset: 2))),
            ("block index", inputs(blockIndex: 1)),
            ("restoration token", inputs(textRestorationToken: 1)),
            ("active", inputs(isActive: true)),
            ("focus request", inputs(focusRequestID: UUID())),
            ("focus handoff", inputs(retainsResponderDuringFocusHandoff: true)),
            ("selected", inputs(isSelected: true)),
            ("controls", inputs(isShowingControls: true)),
            ("edit mode", inputs(isAuthoringEnabled: false)),
            ("read-only", inputs(isReadOnly: true)),
            ("typing marks", inputs(typingInlineMarks: [.bold])),
            ("page", inputs(pageID: "page-2")),
            ("space", inputs(spaceID: "space-2")),
            ("server", inputs(serverURLString: "https://other.example.com")),
            ("presence segments", inputs(remotePresenceSegments: [presenceSegment])),
            ("presence projection", inputs(presenceProjection: presenceProjection)),
            ("presence scope", inputs(presenceScope: [presenceScope]))
        ]

        for (name, variation) in variations {
            #expect(variation != inputs(), "A change to the \(name) must update the row")
        }

        let inputCount = Mirror(reflecting: inputs()).children.count
        #expect(inputCount == 19, "Add a variation for the new input, then update this count")
    }

    @Test func typingInOneBlockLeavesEveryOtherRowUnchanged() {
        fillPage()
        let before = rows()

        NativeEditorTypingFixture.type("x", at: 0, in: viewModel)

        #expect(changedRows(from: before, to: rows()) == [0])
    }

    @Test func movingTheCaretUpdatesOnlyItsRow() {
        fillPage()
        let before = rows()

        let block = viewModel.document.blocks[0]
        viewModel.document.blocks[0].selection = NativeEditorCharacterRange.attributedSelection(
            for: 1..<1,
            in: block.text
        )

        #expect(viewModel.document.blocks[0] == block, "Block equality ignores the selection")
        #expect(changedRows(from: before, to: rows()) == [0])
    }

    @Test func insertingABlockUpdatesTheRowsThatMoved() {
        fillPage()
        let before = rows()

        viewModel.insertBlock(after: viewModel.document.blocks[1].id)
        viewModel.focus(blockID: viewModel.document.blocks[0].id)

        let after = rows()
        #expect(after.count == before.count + 1)
        #expect(after[0] == before[0])
        #expect(after[1] == before[1])
        #expect(after[3] != before[2])
        #expect(after[4] != before[3])
    }

    @Test func undoUpdatesEveryRow() {
        fillPage()
        NativeEditorTypingFixture.type("x", at: 0, in: viewModel)
        let before = rows()

        viewModel.undo()

        #expect(changedRows(from: before, to: rows()) == [0, 1, 2, 3])
    }

    @Test func editsFollowABlockThatHasMoved() throws {
        fillPage()
        let movedBlock = viewModel.document.blocks[1]
        let access = NativeEditorBlockAccess(blockID: movedBlock.id, in: viewModel)

        viewModel.insertBlock(after: viewModel.document.blocks[0].id)
        var block = try #require(access.read())
        #expect(block.id == movedBlock.id)
        block.text = AttributedString("Edited")
        access.write(block)

        let texts = viewModel.document.blocks.map { String($0.text.characters) }
        #expect(texts == ["Block 0", "", "Edited", "Block 2", "Block 3"])
    }

    @Test func editsToADeletedBlockAreDropped() {
        fillPage()
        let deletedBlock = viewModel.document.blocks[3]
        let access = NativeEditorBlockAccess(blockID: deletedBlock.id, in: viewModel)
        viewModel.deleteBlock(deletedBlock.id)
        let before = viewModel.document

        access.write(deletedBlock)

        #expect(access.read() == nil)
        #expect(viewModel.document == before)
    }

    private func fillPage() {
        viewModel.document = NativeEditorDocument(blocks: (0..<4).map { index in
            NativeEditorBlock(kind: .paragraph, text: AttributedString("Block \(index)"), alignment: .left)
        })
        viewModel.resetEditingHistory()
        viewModel.focus(blockID: viewModel.document.blocks[0].id)
    }

    private func rows() -> [NativeEditorBlockRowInputs] {
        viewModel.document.blocks.enumerated().map { index, block in
            NativeEditorBlockRowInputs(
                block: block,
                blockIndex: index,
                viewModel: viewModel,
                focusRequestID: nil,
                isAuthoringEnabled: true,
                isReadOnly: false,
                serverURLString: nil,
                presenceProjection: viewModel.remotePresenceProjection,
                presenceScope: []
            )
        }
    }

    private func changedRows(
        from before: [NativeEditorBlockRowInputs],
        to after: [NativeEditorBlockRowInputs]
    ) -> [Int] {
        after.indices.filter { before.indices.contains($0) == false || before[$0] != after[$0] }
    }
}

private extension NativeEditorBlockRowInputsTests {
    static let blockID = UUID()

    func block(
        id: UUID = blockID,
        text: String = "Body",
        intent: InlinePresentationIntent? = nil,
        kind: NativeEditorBlockKind = .paragraph,
        alignment: NativeEditorTextAlignment = .left,
        indentLevel: Int = 0,
        caretOffset: Int = 0,
        inlineContent: [NativeEditorInlineContent]? = nil,
        rawNode: ProseMirrorNode? = nil
    ) -> NativeEditorBlock {
        var attributedText = AttributedString(text)
        attributedText.inlinePresentationIntent = intent
        return NativeEditorBlock(
            id: id,
            kind: kind,
            text: attributedText,
            alignment: alignment,
            indentLevel: indentLevel,
            selection: NativeEditorCharacterRange.attributedSelection(
                for: caretOffset..<caretOffset,
                in: attributedText
            ),
            inlineContent: inlineContent,
            rawNode: rawNode
        )
    }

    var presenceSegment: NativeEditorRemotePresenceSegment {
        NativeEditorRemotePresenceSegment(
            cursorID: "cursor-1",
            collaboratorID: "user-2",
            name: "Ada",
            colorName: "#ff0000",
            characterRange: 0..<1,
            caretOffset: 1
        )
    }

    var presenceScope: NativeEditorRemotePresenceScope {
        NativeEditorRemotePresenceScope(containerBlockIndex: 0, target: .callout)
    }

    var presenceProjection: NativeEditorRemotePresenceProjection {
        let position = NativeEditorRemoteTextPosition(blockIndex: 0, characterOffset: 1)
        return NativeEditorRemotePresenceProjection(
            document: NativeEditorDocument(blocks: [block()]),
            cursors: [
                NativeEditorResolvedRemoteCursor(
                    id: "cursor-1",
                    name: "Ada",
                    colorName: "#ff0000",
                    anchor: position,
                    head: position
                )
            ]
        )
    }

    func inputs(
        editorID: ObjectIdentifier? = nil,
        block: NativeEditorBlock? = nil,
        blockIndex: Int = 0,
        textRestorationToken: UInt = 0,
        isActive: Bool = false,
        focusRequestID: UUID? = nil,
        retainsResponderDuringFocusHandoff: Bool = false,
        isSelected: Bool = false,
        isShowingControls: Bool = false,
        isAuthoringEnabled: Bool = true,
        isReadOnly: Bool = false,
        typingInlineMarks: Set<NativeEditorInlineMark> = [],
        pageID: String = "page-1",
        spaceID: String? = "space-1",
        serverURLString: String? = "https://docs.example.com",
        remotePresenceSegments: [NativeEditorRemotePresenceSegment] = [],
        presenceProjection: NativeEditorRemotePresenceProjection? = nil,
        presenceScope: [NativeEditorRemotePresenceScope] = []
    ) -> NativeEditorBlockRowInputs {
        let block = block ?? self.block()
        return NativeEditorBlockRowInputs(
            editorID: editorID ?? ObjectIdentifier(viewModel),
            block: block,
            selection: block.selection,
            blockIndex: blockIndex,
            textRestorationToken: textRestorationToken,
            isActive: isActive,
            focusRequestID: focusRequestID,
            retainsResponderDuringFocusHandoff: retainsResponderDuringFocusHandoff,
            isSelected: isSelected,
            isShowingControls: isShowingControls,
            isAuthoringEnabled: isAuthoringEnabled,
            isReadOnly: isReadOnly,
            typingInlineMarks: typingInlineMarks,
            pageID: pageID,
            spaceID: spaceID,
            serverURLString: serverURLString,
            remotePresenceSegments: remotePresenceSegments,
            presenceProjection: presenceProjection ?? viewModel.remotePresenceProjection,
            presenceScope: presenceScope
        )
    }
}
