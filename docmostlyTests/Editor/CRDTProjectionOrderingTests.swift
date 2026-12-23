import Foundation
import SwiftUI
import Testing
@testable import docmostly

@MainActor
struct CRDTProjectionOrderingTests {
    @Test func typingWhileARemoteUpdateIsStoredIsKeptAndSent() async throws {
        let page = try CRDTPageFixture(paragraphs: ["First", "Second"])
        let editor = try await page.openEditor()
        let remote = try page.shared.change("paragraph.get(0).insert(0, 'Remote ')")
        // The text view has written the text, but the view update that reports it has not run yet.
        page.factory.willValidate = { editor.document.blocks[1].text = AttributedString("Second typed") }

        try await page.receive(remote)
        try await page.sendPendingUpdates()

        #expect(editor.blockTexts == ["Remote First", "Second typed"])
        #expect(try page.shared.texts == ["Remote First", "Second typed"])
    }

    @Test func ownEditsNeverComeBackToTheEditorThatMadeThem() async throws {
        let page = try CRDTPageFixture(paragraphs: ["First", "Second"])
        let editor = try await page.openEditor()
        let recorder = ProjectionRecorder()
        let session = try await page.session()
        session.attachEditor(sourceID: editor.crdtSessionAttachmentID, editor: .init(
            integrateLocalEdits: { true },
            hasUnintegratedLocalEdits: { false },
            project: { _ in
                recorder.count += 1
                return true
            },
            refuseEditing: { _ in }
        ))

        editor.type("First typed", inBlock: 0)
        try await editor.waitForPendingCRDTLocalChange()
        // Another editor's projection is the signal that this commit has been projected.
        let other = session.snapshots()
        editor.type("First typed more", inBlock: 0)
        try await editor.waitForPendingCRDTLocalChange()
        for await snapshot in other where snapshot.document.blocks.first?.text == AttributedString("First typed more") {
            break
        }

        #expect(recorder.count == 0)
        #expect(editor.canUndo)
    }

    @Test func aRepeatedOwnUpdateKeepsUndoHistory() async throws {
        let page = try CRDTPageFixture(paragraphs: ["First"])
        let editor = try await page.openEditor()
        let table = try #require(NativeEditorCommand.table.replacementBlock(reusing: UUID()))
        editor.performUndoableEdit { editor.document.blocks.append(table) }
        try await editor.waitForPendingCRDTLocalChange()
        let documentBefore = editor.document
        #expect(editor.canUndo)

        for update in try await page.peer.pendingLocalUpdates(page.key) {
            try await page.receive(update.payload)
        }

        #expect(editor.document == documentBefore)
        #expect(editor.canUndo)
    }

    @Test func aSecondWindowSeesEditsAndSendsNothingBackAsDeletions() async throws {
        let page = try CRDTPageFixture(paragraphs: ["First", "Second"])
        let first = try await page.openEditor()
        first.type("First typed", inBlock: 0)
        let second = try await page.openEditor()
        #expect(second.blockTexts == ["First typed", "Second"])

        let secondUpdates = try await page.session().snapshots(for: second.crdtSessionAttachmentID)
        first.type("First typed again", inBlock: 0)
        for await _ in secondUpdates where second.blockTexts.first == "First typed again" {
            break
        }
        let firstUpdates = try await page.session().snapshots(for: first.crdtSessionAttachmentID)
        second.type("Second typed", inBlock: 1)
        for await _ in firstUpdates where first.blockTexts.last == "Second typed" {
            break
        }
        try await page.sendPendingUpdates()

        #expect(first.blockTexts == ["First typed again", "Second typed"])
        #expect(second.blockTexts == ["First typed again", "Second typed"])
        #expect(try page.shared.texts == ["First typed again", "Second typed"])
    }

    @Test func anEditorThatIsBehindCatchesUpOnAnUpdateThatChangesNothing() async throws {
        let page = try CRDTPageFixture(paragraphs: ["First"])
        let editor = try await page.openEditor()
        let recorder = ProjectionRecorder()
        try await page.session().attachEditor(sourceID: UUID(), editor: .init(
            integrateLocalEdits: {
                recorder.attempts += 1
                if recorder.isBlocked {
                    throw DocumentSessionError.localEditsStillPending
                }
                return true
            },
            hasUnintegratedLocalEdits: { false },
            project: { snapshot in
                recorder.snapshots.append(snapshot)
                return true
            },
            refuseEditing: { _ in }
        ))
        recorder.isBlocked = true
        editor.type("First typed", inBlock: 0)
        try await editor.waitForPendingCRDTLocalChange()
        while recorder.attempts == 0 {
            await Task.yield()
        }
        recorder.isBlocked = false
        #expect(recorder.snapshots.isEmpty)

        let update = try #require(try await page.peer.pendingLocalUpdates(page.key).first)
        try await page.receive(update.payload)

        #expect(recorder.snapshots.map(\.changesDocument) == [true])
        #expect(recorder.snapshots.last?.document.blocks.first?.text == AttributedString("First typed"))
    }

    @Test func aRestoredVersionIsSentBeforeARemoteUpdateIsShown() async throws {
        let page = try CRDTPageFixture(paragraphs: ["First", "Second"])
        let editor = try await page.openEditor()
        var restored = editor.document
        restored.blocks[1].text = AttributedString("Restored")
        editor.applyServerHistorySnapshot(title: "Page", document: restored.proseMirrorDocument)

        try await page.receive(page.shared.change("paragraph.get(0).insert(0, 'Remote ')"))

        #expect(editor.blockTexts == ["Remote First", "Restored"])
    }

    @Test func typingInFrontOfACollaboratorsCursorMovesIt() async throws {
        let page = try CRDTPageFixture(paragraphs: ["First"])
        let editor = try await page.openEditor()
        let position = NativeEditorRemoteTextPosition(blockIndex: 0, characterOffset: 3)
        let cursor = try #require(try await page.session().documentEngine.encodeLocalAwarenessCursor(
            for: NativeEditorLocalTextSelection(anchor: position, head: position)
        ))
        editor.remoteCursors = [
            NativeEditorRemoteCursor(id: "client-2", name: "Alice", colorName: "#2563EB", cursor: cursor)
        ]

        editor.type("My First", inBlock: 0)
        try await editor.waitForPendingCRDTLocalChange()

        #expect(editor.resolvedRemoteCursors.map(\.head.characterOffset) == [6])
    }

    @Test func reopeningAPageLeavesItEditableAndClean() async throws {
        let page = try CRDTPageFixture(paragraphs: ["First"])
        _ = try await page.openEditor()

        let reopened = try await page.openEditor()

        #expect(reopened.canEdit)
        #expect(reopened.isDirty == false)
        #expect(reopened.localEditRevision == 0)
        #expect(reopened.blockTexts == ["First"])
    }
}

@MainActor
private final class ProjectionRecorder {
    var count = 0
    var attempts = 0
    var isBlocked = false
    var snapshots: [NativeEditorCRDTDocumentSnapshot] = []
}
