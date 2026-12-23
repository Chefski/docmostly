import Foundation
import SwiftUI
import Testing
@testable import docmostly

@MainActor
struct NativeEditorUndoGroupingTests {
    @Test func quickTypingInOneBlockIsOneUndoStep() throws {
        let clock = ManualClock()
        let viewModel = typingViewModel(text: "Say", clock: clock)

        for (offset, character) in " hello".enumerated() {
            NativeEditorTypingFixture.type(String(character), at: 3 + offset, in: viewModel)
            clock.advance(by: .milliseconds(900))
        }

        #expect(viewModel.undoStack.count == 1)
        viewModel.undo()
        #expect(NativeEditorTypingFixture.plainText(in: viewModel) == "Say")
        #expect(viewModel.canUndo == false)
        viewModel.redo()
        #expect(NativeEditorTypingFixture.plainText(in: viewModel) == "Say hello")
    }

    @Test func undoReturnsTheCaretToWhereTypingStarted() throws {
        let viewModel = typingViewModel(text: "One three", clock: ManualClock())
        let blockID = viewModel.document.blocks[0].id

        for (offset, character) in "two ".enumerated() {
            NativeEditorTypingFixture.type(String(character), at: 4 + offset, in: viewModel)
        }
        viewModel.undo()

        #expect(NativeEditorTypingFixture.plainText(in: viewModel) == "One three")
        #expect(try NativeEditorTypingFixture.caretOffset(in: viewModel) == 4)
        #expect(viewModel.activeBlockID == blockID)
    }

    @Test func aPauseStartsANewUndoStep() {
        let clock = ManualClock()
        let viewModel = typingViewModel(text: "", clock: clock)

        NativeEditorTypingFixture.type("a", at: 0, in: viewModel)
        clock.advance(by: .milliseconds(1_001))
        NativeEditorTypingFixture.type("b", at: 1, in: viewModel)

        #expect(viewModel.undoStack.count == 2)
        viewModel.undo()
        #expect(NativeEditorTypingFixture.plainText(in: viewModel) == "a")
    }

    @Test func structuralEditsAndFocusChangesEndTheGroup() {
        let viewModel = typingViewModel(text: "", clock: ManualClock())
        let blockID = viewModel.document.blocks[0].id

        NativeEditorTypingFixture.type("a", at: 0, in: viewModel)
        viewModel.setActiveAlignment(.center)
        NativeEditorTypingFixture.type("b", at: 1, in: viewModel)
        #expect(viewModel.undoStack.count == 3)

        viewModel.clearFocus()
        viewModel.focus(blockID: blockID)
        NativeEditorTypingFixture.type("c", at: 2, in: viewModel)
        #expect(viewModel.undoStack.count == 4)
    }

    @Test func typingAfterUndoIsANewStep() {
        let viewModel = typingViewModel(text: "", clock: ManualClock())

        NativeEditorTypingFixture.type("a", at: 0, in: viewModel)
        viewModel.setActiveAlignment(.center)
        viewModel.undo()
        NativeEditorTypingFixture.type("b", at: 1, in: viewModel)
        NativeEditorTypingFixture.type("c", at: 2, in: viewModel)

        #expect(viewModel.canRedo == false)
        viewModel.undo()
        #expect(NativeEditorTypingFixture.plainText(in: viewModel) == "a")
        viewModel.undo()
        #expect(NativeEditorTypingFixture.plainText(in: viewModel).isEmpty)
    }

    @Test func clearingHistoryDuringTypingDoesNotSwallowTheNextStep() {
        let viewModel = typingViewModel(text: "", clock: ManualClock())

        NativeEditorTypingFixture.type("a", at: 0, in: viewModel)
        viewModel.resetEditingHistory()
        NativeEditorTypingFixture.type("b", at: 1, in: viewModel)

        #expect(viewModel.canUndo)
        viewModel.undo()
        #expect(NativeEditorTypingFixture.plainText(in: viewModel) == "a")
    }

    @Test func longTypingDoesNotEvictEarlierEdits() {
        let viewModel = typingViewModel(text: "", clock: ManualClock())
        viewModel.setActiveBlockKind(.blockquote)

        for offset in 0..<150 {
            NativeEditorTypingFixture.type("x", at: offset, in: viewModel)
        }

        viewModel.undo()
        viewModel.undo()
        #expect(viewModel.document.blocks[0].kind == .paragraph)
    }

    @Test func everyGroupedEditStillReachesAutosave() {
        let viewModel = typingViewModel(text: "", clock: ManualClock())

        for offset in 0..<5 {
            NativeEditorTypingFixture.type("x", at: offset, in: viewModel)
        }

        #expect(viewModel.undoStack.count == 1)
        #expect(viewModel.localEditRevision == 5)
        #expect(viewModel.isDirty)
    }

    @Test func everyGroupedEditStillReachesTheCRDTEngine() async throws {
        let engine = IntegrationRecordingCRDTEngine()
        let block = NativeEditorBlock(kind: .paragraph, text: AttributedString(""), alignment: .left)
        let clock = ManualClock()
        let viewModel = NativeRichEditorViewModel(
            pageID: "page-1",
            initialTitle: "Page",
            crdtDocumentEngine: engine,
            now: { clock.now }
        )
        viewModel.document = NativeEditorDocument(blocks: [block])
        viewModel.resetEditingHistory()
        viewModel.focus(blockID: block.id)

        for (offset, character) in "abc".enumerated() {
            NativeEditorTypingFixture.type(String(character), at: offset, in: viewModel)
        }
        try await viewModel.waitForPendingCRDTLocalChange()

        #expect(viewModel.undoStack.count == 1)
        #expect(engine.integratedTexts == ["a", "ab", "abc"])
    }

    private func typingViewModel(text: String, clock: ManualClock) -> NativeRichEditorViewModel {
        NativeEditorTypingFixture.viewModel(text: AttributedString(text), now: { clock.now })
    }
}

@MainActor
private final class ManualClock {
    private(set) var now = ContinuousClock.now

    func advance(by duration: Duration) {
        now = now.advanced(by: duration)
    }
}

@MainActor
private final class IntegrationRecordingCRDTEngine: NativeEditorCRDTDocumentEngine {
    private(set) var integratedTexts: [String] = []

    func encodeStateVector() async throws -> Data { Data() }

    func encodeStateAsUpdate(for stateVector: Data) async throws -> Data { Data() }

    func applyRemoteUpdate(_ update: Data) async throws { }

    func integrateLocalChange(_ change: NativeEditorCRDTLocalChange) async throws {
        integratedTexts.append(change.after.document.blocks.map { String($0.text.characters) }.joined())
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
}
