import Foundation
import SwiftData
import Testing
@testable import docmostly

/// Inline comments the editor marked in the shared document with their local ID. Runs on the shipped CRDT runtime.
@MainActor
struct OfflineInlineCommentTests {
    private static let localID = "offline-comment-1"

    @Test func theMarkGetsTheServersIDInTheSharedDocument() async throws {
        let page = try SharedCRDTPage(paragraphs: ["Check the total", "Then stop"])
        let harness = try makeHarness(page: page)
        try await markOffline(in: harness, page: page)
        try await harness.signIn()

        await harness.replay()

        #expect(try page.commentIDs == ["comment-1"])
        #expect(try page.texts == ["Check the total", "Then stop"])
        #expect(try await harness.documentStore.hasUnsentChanges(harness.documentKey("page-1")) == false)
        #expect(try await harness.pendingChanges().isEmpty)
        #expect(harness.appState.unsentOfflineChanges.isEmpty)
    }

    /// What somebody else wrote while the comment waited must survive the correction.
    @Test func correctingTheMarkKeepsConcurrentEdits() async throws {
        let page = try SharedCRDTPage(paragraphs: ["Check the total", "Then stop"])
        let harness = try makeHarness(page: page)
        try await markOffline(in: harness, page: page)
        _ = try page.change("fragment.get(0).get(0).insert(15, ' twice'); fragment.get(1).get(0).insert(0, 'And ');")
        try await harness.signIn()

        await harness.replay()

        #expect(try page.commentIDs == ["comment-1"])
        #expect(try page.texts == ["Check the total twice", "And Then stop"])
    }

    /// Text that is added at the edge of the marked text can take over the mark, which only shows once it arrives.
    @Test func aMarkThatArrivesWithSomebodyElsesTextIsCorrectedInTheSamePass() async throws {
        let page = try SharedCRDTPage(paragraphs: ["Check the total", "Then stop"])
        let harness = try makeHarness(page: page)
        try await markOffline(in: harness, page: page)
        _ = try page.change("""
        fragment.get(1).get(0).insert(0, 'And ', { comment: { commentId: '\(Self.localID)', resolved: false } });
        """)
        try await harness.signIn()

        await harness.replay()

        #expect(try page.commentIDs == ["comment-1"])
        #expect(try page.texts == ["Check the total", "And Then stop"])
        #expect(try await harness.pendingChanges().isEmpty)
    }

    @Test func anOpenEditorShowsTheServersIDAndKeepsWhatIsTyped() async throws {
        let page = try SharedCRDTPage(paragraphs: ["Check the total", "Then stop"])
        let harness = try makeHarness(page: page)
        try await markOffline(in: harness, page: page)
        try await harness.signIn()
        let prepared = try await harness.appState.makeDocumentSession(
            pageID: "page-1", title: "Page", document: NativeEditorDocument()
        )
        let session = try #require(prepared?.session)
        let editor = NativeRichEditorViewModel(pageID: "page-1", initialTitle: "Page")
        editor.configureDocumentSession(session, restoredLocalState: session.restoredLocalState)
        editor.type("Then stop here", inBlock: 1)

        await harness.replay()
        try await session.refreshInitialSnapshot()

        #expect(editor.blockTexts == ["Check the total", "Then stop here"])
        #expect(editor.document.proseMirrorDocument.commentIDs == ["comment-1"])
        #expect(session.initialSnapshot?.document.proseMirrorDocument.commentIDs == ["comment-1"])
    }

    /// The editor can write its mark into the document after the comment was already sent.
    @Test func aMarkThatArrivesAfterTheCommentIsCorrectedToo() async throws {
        let page = try SharedCRDTPage(paragraphs: ["Check the total"])
        let harness = try makeHarness(page: page)
        try harness.queue.enqueue(Self.comment, scope: harness.scope())
        try await harness.signIn()
        await harness.replay()
        #expect(try await harness.pendingChanges().isEmpty)

        try await mark(in: harness, page: page)
        try await harness.appState.queueOfflineMutation(Self.marker)
        await harness.replay()

        #expect(try page.commentIDs == ["comment-1"])
        #expect(try await harness.pendingChanges().isEmpty)
    }

    @Test func theCorrectionSurvivesARelaunchInBetween() async throws {
        let page = try SharedCRDTPage(paragraphs: ["Check the total"])
        let earlier = SessionTestHarness { request in
            request.path == "/api/comments" ? .list([]) : Self.serverComment
        }
        // Without a document runtime, the first launch can send the comment but not correct the mark.
        try earlier.queue.enqueue(Self.comment, scope: earlier.scope())
        try await earlier.signIn()
        await earlier.replay()

        let harness = try makeHarness(page: page, container: earlier.container)
        try await mark(in: harness, page: page)
        try harness.queue.enqueue(Self.marker, scope: harness.scope())
        try await harness.signIn()
        await harness.replay()

        #expect(try page.commentIDs == ["comment-1"])
    }

    /// The app can stay closed for longer than the IDs of a sent comment are kept.
    @Test func anOldCommentIsForgottenOnlyAfterItsMarkWasSent() async throws {
        let page = try SharedCRDTPage(paragraphs: ["Check the total"])
        let earlier = SessionTestHarness { request in
            request.path == "/api/comments" ? .list([]) : Self.serverComment
        }
        try earlier.queue.enqueue(Self.comment, scope: earlier.scope())
        try await earlier.signIn()
        await earlier.replay()
        let context = ModelContext(earlier.container)
        for mutation in try context.fetch(FetchDescriptor<QueuedOfflineMutation>()) {
            mutation.updatedAt = .distantPast
        }
        try context.save()

        let harness = try makeHarness(page: page, container: earlier.container)
        try await mark(in: harness, page: page)
        try await harness.signIn()
        await harness.appState.loadSpaces()
        await harness.appState.cacheMaintenanceTask?.value
        await harness.appState.offlineReplayTask?.value

        #expect(try page.commentIDs == ["comment-1"])
        #expect(try await harness.pendingChanges().isEmpty)
        #expect(try harness.queue.contents(scope: harness.scope()).settledComments.count == 1)

        try await harness.appState.finishCommentMarks()
        #expect(try harness.queue.contents(scope: harness.scope()).settledComments.isEmpty)
    }

    /// The correction is not the user going on with the page.
    @Test func correctingAMarkDoesNotBringDiscardedEditsBack() async throws {
        let page = try SharedCRDTPage(paragraphs: ["Check the total"])
        let harness = try makeHarness(page: page)
        try await markOffline(in: harness, page: page)
        try await harness.signIn()
        _ = try await harness.appState.makeDocumentSession(
            pageID: "page-1", title: "Page", document: NativeEditorDocument()
        )
        let edit = try #require(try harness.queue.pending(scope: harness.scope()).first { $0.kind == .updatePage })

        try await harness.appState.discardUnsentChange(id: edit.id)
        await harness.replay()
        #expect(try harness.queue.contents(scope: harness.scope()).settledComments.count == 1)
        #expect(try harness.storedDocumentPageIDs() == ["page-1"])

        let relaunched = try makeHarness(page: page, container: harness.container)
        try await relaunched.signIn()
        await relaunched.appState.finishDiscardingPageEdits()

        #expect(try relaunched.storedDocumentPageIDs().isEmpty)
        #expect(try await relaunched.pendingChanges().isEmpty)
        #expect(try page.commentIDs.isEmpty)
    }

    private static let marker = OfflineMutationPayload.updatePageMetadata(
        pageId: "page-1",
        title: "Page",
        baseTitle: "Page"
    )

    private static let comment = OfflineMutationPayload.createComment(
        localId: localID,
        pageId: "page-1",
        content: CommentBody(plainText: "Reword").jsonString,
        plainText: "Reword",
        type: .inline,
        selection: "the total",
        yjsSelection: nil
    )

    nonisolated private static let serverComment = ScriptedHTTPResponse.json("""
    {"id":"comment-1","content":{"type":"doc","content":[]},"type":"inline","creatorId":"user-1","pageId":"page-1"}
    """)

    private func makeHarness(
        page: SharedCRDTPage,
        container: ModelContainer = DocmostlyModelContainer.make(isStoredInMemoryOnly: true)
    ) throws -> SessionTestHarness {
        SessionTestHarness(
            container: container,
            crdtDocumentEngineFactory: NativeEditorJSCRDTEngineFactory(
                runtimeSource: try NativeEditorJSCRDTRuntimeSource.bundled()
            ),
            offlineCRDTSynchronizer: SharedPageSynchronizer(page: page)
        ) { request in
            switch request.path {
            case "/api/comments": .list([])
            case "/api/comments/create": Self.serverComment
            case "/api/auth/collab-token": .json(#"{"token":"token"}"#)
            case "/api/pages/info": .json(#"{"id":"page-1","slugId":"page-1","title":"Page","spaceId":"space-1"}"#)
            default: .list([])
            }
        }
    }

    /// Leaves the store as an earlier launch did: the marked page, the comment, and the page's queue entry.
    private func markOffline(in harness: SessionTestHarness, page: SharedCRDTPage) async throws {
        try await mark(in: harness, page: page)
        try harness.queue.enqueue(Self.comment, scope: harness.scope())
        try harness.queue.enqueue(Self.marker, scope: harness.scope())
    }

    /// Writes the comment's mark into the stored document the way an editor does.
    private func mark(in harness: SessionTestHarness, page: SharedCRDTPage) async throws {
        let key = harness.documentKey("page-1")
        let engine = try await NativeEditorJSCRDTEngineFactory(
            runtimeSource: try NativeEditorJSCRDTRuntimeSource.bundled()
        ).makeDocumentEngine(pageID: "page-1", title: "Page", document: NativeEditorDocument())
        let state = try page.state
        try await engine.applyRemoteUpdate(state)
        _ = try await harness.documentStore.append(state, origin: .remote, key: key)

        var document = try #require(try await engine.currentDocumentSnapshot()).document.proseMirrorDocument
        document.content[0].content = [
            ProseMirrorNode(type: "text", text: "Check "),
            ProseMirrorNode(
                type: "text",
                marks: [ProseMirrorMark(type: "comment", attrs: [
                    "commentId": .string(Self.localID), "resolved": .bool(false)
                ])],
                text: "the total"
            )
        ]
        let committed = try await engine.flushPendingLocalChangesForCommit(
            title: "Page",
            document: NativeEditorDocument(proseMirrorDocument: document)
        )
        #expect(committed.updates.isEmpty == false)
        for update in committed.updates {
            _ = try await harness.documentStore.append(update, origin: .local, key: key)
        }
    }
}

/// Exchanges updates with a shared page like the collaboration server does.
@MainActor
private final class SharedPageSynchronizer: NativeEditorOfflineCRDTSynchronizing {
    private let page: SharedCRDTPage

    init(page: SharedCRDTPage) {
        self.page = page
    }

    func synchronize(
        pageID: String,
        session: DocumentSession,
        url: URL,
        token: String,
        user: DocmostUser?
    ) async throws {
        let updates = try await session.pendingLocalUpdatePayloads()
        _ = try await session.syncCoordinator?.receive(.stepTwo(try page.state))
        try page.apply(updates)
        try await session.syncCoordinator?.recordLocalUpdatesAcknowledged(updates)
    }
}

private extension SharedCRDTPage {
    var commentIDs: [String] {
        get throws { ProseMirrorDocument(content: try content).commentIDs }
    }
}

private extension ProseMirrorDocument {
    /// The IDs of the comments marked in this document, in order and without repeats next to each other.
    var commentIDs: [String] {
        var ids: [String] = []
        func visit(_ nodes: [ProseMirrorNode]) {
            for node in nodes {
                for mark in node.marks ?? [] where mark.type == "comment" {
                    if let id = mark.attrs?["commentId"]?.stringValue, ids.last != id {
                        ids.append(id)
                    }
                }
                visit(node.content ?? [])
            }
        }
        visit(content)
        return ids
    }
}
