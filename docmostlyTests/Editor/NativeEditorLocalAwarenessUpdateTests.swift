import Foundation
import SwiftUI
import Testing
@testable import docmostly

@MainActor
struct NativeEditorLocalAwarenessUpdateTests {
    @Test func viewModelPublishesLocalAwarenessUpdatesForFocusAndDocumentChanges() async {
        let blockID = UUID()
        let viewModel = NativeRichEditorViewModel(pageID: "page-1", initialTitle: "Page")
        viewModel.document = NativeEditorDocument(blocks: [
            NativeEditorBlock(id: blockID, kind: .paragraph, text: AttributedString("Body"), alignment: .left)
        ])
        var iterator = viewModel.localAwarenessUpdates().makeAsyncIterator()

        viewModel.focus(blockID: blockID)
        #expect(await iterator.next() != nil)

        viewModel.document.blocks[0].text = AttributedString("Body updated")
        viewModel.handleDocumentChanged()
        #expect(await iterator.next() != nil)

        viewModel.clearFocus()
        #expect(await iterator.next() != nil)
    }

    @Test func collaborationSessionExposesLocalAwarenessUpdateStream() async {
        let blockID = UUID()
        let viewModel = NativeRichEditorViewModel(pageID: "page-1", initialTitle: "Page")
        viewModel.document = NativeEditorDocument(blocks: [
            NativeEditorBlock(id: blockID, kind: .paragraph, text: AttributedString("Body"), alignment: .left)
        ])
        let session = viewModel.collaborationSession(participation: .interactive)
        var iterator = session.localAwarenessUpdates?.makeAsyncIterator()

        viewModel.focus(blockID: blockID)

        #expect(await iterator?.next() != nil)
    }

    @Test func caretUpdatesReachTheNextConnectionAfterAReconnect() async {
        let viewModel = NativeRichEditorViewModel(pageID: "page-1", initialTitle: "Page")
        let firstUpdates = viewModel.localAwarenessUpdates()
        let firstConnection = Task {
            for await _ in firstUpdates { }
        }
        firstConnection.cancel()
        await firstConnection.value

        var secondConnection = viewModel.localAwarenessUpdates().makeAsyncIterator()
        viewModel.handleLocalSelectionChanged()

        #expect(await secondConnection.next() != nil)
    }

    @Test func receiveOnlyCollaborationSessionSuppressesLocalAwarenessUpdates() {
        let blockID = UUID()
        let viewModel = NativeRichEditorViewModel(pageID: "page-1", initialTitle: "Page")
        viewModel.document = NativeEditorDocument(blocks: [
            NativeEditorBlock(id: blockID, kind: .paragraph, text: AttributedString("Body"), alignment: .left)
        ])

        let session = viewModel.collaborationSession(participation: .receiveOnly)

        #expect(session.participation == .receiveOnly)
        #expect(session.localAwarenessCursor == nil)
        #expect(session.localAwarenessUpdates == nil)
    }

    @Test func selectionChangesPublishLocalAwarenessWithoutDirtyingDocument() async {
        let viewModel = NativeRichEditorViewModel(pageID: "page-1", initialTitle: "Page")
        var iterator = viewModel.localAwarenessUpdates().makeAsyncIterator()

        viewModel.handleLocalSelectionChanged()

        #expect(await iterator.next() != nil)
        #expect(viewModel.isDirty == false)
        #expect(viewModel.canUndo == false)
    }
}
