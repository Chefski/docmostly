import Foundation
import SwiftUI
import Testing
@testable import docmostly

@MainActor
struct CRDTUnsupportedContentTests {
    @Test func anUnknownBlockMakesThePageReadOnlyAndIsNeverTouched() async throws {
        let page = try CRDTPageFixture(paragraphs: ["First"])
        try page.shared.apply([page.shared.change("""
        const unknown = new Element("futureBlock");
        unknown.setAttribute("level", 3);
        fragment.insert(0, [unknown]);
        """)])
        let contentBefore = try page.shared.content
        let editor = try await page.openEditor()
        let engine = try await page.session().documentEngine
        let position = NativeEditorRemoteTextPosition(blockIndex: 0, characterOffset: 1)

        #expect(editor.canEdit == false)
        #expect(editor.unsupportedContent?.names == ["futureBlock"])
        await #expect(throws: NativeEditorJSCRDTEngineError.unsupportedContent(["futureBlock"])) {
            _ = try await engine.encodeLocalAwarenessCursor(
                for: NativeEditorLocalTextSelection(anchor: position, head: position)
            )
        }
        editor.type("Changed", inBlock: 1)
        try await editor.waitForPendingCRDTLocalChange()
        await #expect(throws: NativeEditorJSCRDTEngineError.unsupportedContent(["futureBlock"])) {
            _ = try await engine.flushPendingLocalChangesForCommit(title: "Page", document: editor.document)
        }
        try page.shared.apply([try await engine.encodeDocumentState()])

        #expect(try await page.peer.pendingLocalUpdates(page.key).isEmpty)
        #expect(try page.shared.content == contentBefore)
    }

    @Test func aBaseBlockSurvivesOpeningMovingTheCaretAndEditingElsewhere() async throws {
        let page = try CRDTPageFixture(paragraphs: ["First"])
        try page.shared.apply([page.shared.change("""
        const base = new Element("base");
        base.setAttribute("pageId", "base-1");
        base.setAttribute("futureAttribute", "kept");
        fragment.insert(1, [base]);
        """)])
        let baseBefore = try page.shared.content[1]
        let editor = try await page.openEditor()

        editor.focus(blockID: editor.document.blocks[0].id)
        #expect(await editor.localAwarenessCursor() != nil)
        editor.type("First typed", inBlock: 0)
        try await editor.waitForPendingCRDTLocalChange()
        try await page.sendPendingUpdates()

        #expect(editor.canEdit)
        #expect(try page.shared.content[1] == baseBefore)
        #expect(try page.shared.texts[0] == "First typed")
    }

    @Test func webLinkAttributesSurviveAnEditElsewhere() async throws {
        let page = try CRDTPageFixture(paragraphs: ["Linked", "Second"])
        try page.shared.apply([page.shared.change("""
        paragraph.get(0).format(0, 6, { link: {
          href: "https://a.example", target: "_blank", rel: "noopener", internal: false
        } });
        """)])
        let linkedBefore = try page.shared.content[0]
        let editor = try await page.openEditor()

        editor.type("Second typed", inBlock: 1)
        try await editor.waitForPendingCRDTLocalChange()
        try await page.sendPendingUpdates()

        #expect(try page.shared.content[0] == linkedBefore)
        #expect(try page.shared.texts == ["Linked", "Second typed"])
    }

    @Test func unknownContentArrivingMidEditKeepsTheEditAndLeavesNoDraftBehind() async throws {
        let page = try CRDTPageFixture(paragraphs: ["First"])
        let editor = try await page.openEditor()
        editor.type("First typed", inBlock: 0)

        try await page.receive(page.shared.change("fragment.insert(1, [new Element('futureBlock')]);"))
        try await editor.retainCurrentDocumentDraft(
            title: editor.title,
            document: editor.document.proseMirrorDocument
        )
        try await page.sendPendingUpdates()

        #expect(editor.canEdit == false)
        #expect(editor.blockTexts.first == "First typed")
        #expect(try page.shared.texts == ["First typed", ""])
        // A draft would later be merged over whatever other people write in the meantime.
        #expect(try await page.peer.load(page.key).retainedDraft == nil)
    }

    @Test func thePageIsEditableAgainOnceTheUnknownContentIsRemoved() async throws {
        let page = try CRDTPageFixture(paragraphs: ["First"])
        try page.shared.apply([page.shared.change("fragment.insert(1, [new Element('futureBlock')]);")])
        let editor = try await page.openEditor()
        #expect(editor.canEdit == false)

        try await page.receive(page.shared.change("fragment.delete(1, 1);"))
        #expect(editor.canEdit)
        #expect(editor.unsupportedContent == nil)
        editor.type("First typed", inBlock: 0)
        try await editor.waitForPendingCRDTLocalChange()
        try await page.sendPendingUpdates()

        #expect(try page.shared.texts == ["First typed"])
    }

    @Test func aPageThatGrowsTooLargeToShowStopsBeingEdited() async throws {
        let page = try CRDTPageFixture(paragraphs: ["First"])
        let editor = try await page.openEditor()
        let limit = ProseMirrorDecodingLimits.maximumChildNodesPerNode

        try await page.receive(page.shared.change("""
        fragment.insert(1, Array.from({ length: \(limit) }, () => new Element("horizontalRule")));
        """))
        editor.type("Changed", inBlock: 0)
        _ = await editor.save(appState: AppState())
        try await page.sendPendingUpdates()

        #expect(editor.canEdit == false)
        #expect(editor.unsupportedContent != nil)
        #expect(try page.shared.blockCount == limit + 1)
    }

    @Test func aRefusedDraftDoesNotBlockRemoteUpdatesOrSynchronization() async throws {
        let page = try CRDTPageFixture(paragraphs: ["First"])
        try page.shared.apply([page.shared.change("fragment.insert(1, [new Element('futureBlock')]);")])
        _ = try await page.openEditor()
        let session = try await page.session()
        try await session.retainDraft(title: "Page", document: ProseMirrorDocument(content: [
            ProseMirrorNode(type: "paragraph", content: [ProseMirrorNode(type: "text", text: "Draft")])
        ]))
        #expect(try await session.hasPendingSynchronization())

        try await page.receive(page.shared.change("paragraph.get(0).insert(5, '!')"))

        #expect(session.initialSnapshot?.document.blocks.first?.text == AttributedString("First!"))
        #expect(try await session.hasPendingSynchronization() == false)
        #expect(try await page.peer.load(page.key).retainedDraft != nil)
        #expect(try await page.registry.hasUnsentChanges(for: page.key))
    }

    @Test func statusExplainsWhyThePageIsReadOnly() {
        let content = NativeEditorUnsupportedContent(names: ["futureBlock"])
        for status in [NativeEditorRealtimeStatus.connected, .connecting, .disconnected] {
            let presentation = NativeEditorCollabStatusPresentation(
                realtimeStatus: status,
                canEdit: false,
                pendingRemoteUpdate: nil,
                unsupportedContent: content
            )
            #expect(presentation.isVisible)
            #expect(presentation.title == "Read-only")
            #expect(presentation.message?.contains("futureBlock") == true)
        }
    }
}
