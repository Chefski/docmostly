import Foundation
import SwiftData
import Testing
@testable import docmostly

/// Body edits that were stored offline, sent by a replay pass after the app was launched again.
@MainActor
struct OfflineBodySyncTests {
    private static let marker = OfflineMutationPayload.updatePageMetadata(
        pageId: "page-1",
        title: "Page",
        baseTitle: "Page"
    )

    @Test func bodyEditsAreSentAfterARelaunchBeforeTheMarkerIsRemoved() async throws {
        let container = try await storeWithOfflineEdit()
        let synchronizer = RecordingSynchronizer()
        let harness = harness(container: container, synchronizer: synchronizer)
        try await harness.signIn()

        await harness.replay()

        #expect(synchronizer.sentUpdates == [Data("offline edit".utf8)])
        #expect(try await harness.documentStore.hasUnsentChanges(harness.documentKey("page-1")) == false)
        #expect(try await harness.pendingChanges().isEmpty)
    }

    @Test func aFailedSyncKeepsTheMarkerAndShowsIt() async throws {
        let synchronizer = RecordingSynchronizer()
        synchronizer.failure = NativeEditorOfflineCRDTSyncError.writeAccessRequired
        let harness = harness(container: try await storeWithOfflineEdit(), synchronizer: synchronizer)
        try await harness.signIn()

        await harness.replay()

        #expect(try await harness.pendingChanges() == [Self.marker])
        #expect(harness.appState.unsentOfflineChanges.map(\.payload) == [Self.marker])
        #expect(try await harness.documentStore.hasUnsentChanges(harness.documentKey("page-1")))
        #expect(harness.appState.isOffline == false)
    }

    @Test func aTitleChangeOpensNoDocumentSession() async throws {
        let factory = SessionTestDocumentEngineFactory()
        let harness = SessionTestHarness(crdtDocumentEngineFactory: factory) { _ in Self.page(title: "Old") }
        try await harness.signIn()
        try await harness.appState.queueOfflineMutation(
            .updatePageMetadata(pageId: "page-1", title: "New", baseTitle: "Old")
        )

        await harness.replay()

        #expect(factory.engines.isEmpty)
        #expect(await harness.loader.requestedPaths == ["/api/pages/info", "/api/pages/update"])
        #expect(try await harness.pendingChanges().isEmpty)
    }

    /// The draft stays unsent after a successful sync, so asking until it is gone would never end.
    @Test func aDraftThatCannotBeMergedIsKeptAndShown() async throws {
        let harness = SessionTestHarness(
            crdtDocumentEngineFactory: DraftRefusingEngineFactory(),
            offlineCRDTSynchronizer: RecordingSynchronizer()
        ) { _ in Self.page(title: "Page") }
        let key = harness.documentKey("page-1")
        _ = try await harness.documentStore.append(Data("base".utf8), origin: .remote, key: key)
        try await harness.documentStore.retainDraft(ProseMirrorDocument(), title: "Page", key: key)
        try await harness.signIn()
        try await harness.appState.queueOfflineMutation(Self.marker)

        await harness.replay()

        #expect(harness.appState.unsentOfflineChanges.first?.errorMessage
            == OfflinePageReplayError.draftCannotBeMerged.localizedDescription)
        #expect(try await harness.documentStore.load(key).retainedDraft != nil)
    }

    @Test func editsMadeDuringTheSyncKeepTheMarker() async throws {
        let synchronizer = RecordingSynchronizer()
        let harness = harness(container: try await storeWithOfflineEdit(), synchronizer: synchronizer)
        let store = harness.documentStore
        let key = harness.documentKey("page-1")
        synchronizer.afterSending = {
            _ = try await store.append(Data("typed meanwhile".utf8), origin: .local, key: key)
        }
        try await harness.signIn()

        await harness.replay()
        #expect(try await harness.pendingChanges() == [Self.marker])
        #expect(harness.appState.unsentOfflineChanges.isEmpty)

        synchronizer.afterSending = nil
        await harness.replay()
        #expect(synchronizer.sentUpdates == [Data("offline edit".utf8), Data("typed meanwhile".utf8)])
        #expect(try await harness.pendingChanges().isEmpty)
    }

    /// Earlier versions removed the marker without sending the edit.
    @Test func anEditWithoutAMarkerIsSentAfterTheUpgrade() async throws {
        let synchronizer = RecordingSynchronizer()
        let harness = harness(
            container: try await storeWithOfflineEdit(isQueued: false),
            synchronizer: synchronizer
        )
        try await harness.signIn()

        await harness.appState.loadSpaces()
        await harness.appState.cacheMaintenanceTask?.value
        await harness.appState.offlineReplayTask?.value

        #expect(synchronizer.sentUpdates == [Data("offline edit".utf8)])
        #expect(try await harness.pendingChanges().isEmpty)
    }

    @Test func aRejectedTitleKeepsTheMarkerForUnsentBodyEdits() async throws {
        let container = try await storeWithOfflineEdit(isQueued: false)
        let harness = SessionTestHarness(
            container: container,
            crdtDocumentEngineFactory: SessionTestDocumentEngineFactory()
        ) { _ in .status(403) }
        try await harness.signIn()

        await #expect(throws: APIError.self) {
            try await harness.appState.updateCollaborativePageTitle(
                pageId: "page-1", title: "Page", documentSnapshot: ProseMirrorDocument(), baseTitle: "Page"
            )
        }

        #expect(try await harness.pendingChanges() == [Self.marker])
    }

    @Test func discardingAnUnsentEditRemovesOnlyThatPage() async throws {
        let harness = try await harnessWithTwoEditedPages(synchronizer: RecordingSynchronizer())

        let change = try #require(try harness.queue.pending(scope: harness.scope()).first)
        try await harness.appState.discardUnsentChange(id: change.id)

        #expect(try await harness.pendingChanges().isEmpty)
        #expect(try harness.storedDocumentPageIDs() == ["page-2"])
        #expect(try await harness.documentStore.hasUnsentChanges(harness.documentKey("page-2")))
        #expect(try harness.storedCache.loadEditablePage(idOrSlugId: "page-1", scope: harness.scope()) == nil)
        #expect(try harness.storedCache.loadEditablePage(idOrSlugId: "page-2", scope: harness.scope()) != nil)
    }

    /// A session can still build on the stored state, so removing it has to wait for the next launch.
    @Test func discardingAnEditToAPageOpenedSinceLaunchFinishesAtTheNextLaunch() async throws {
        let synchronizer = RecordingSynchronizer()
        synchronizer.failure = NativeEditorOfflineCRDTSyncError.writeAccessRequired
        let harness = try await harnessWithTwoEditedPages(synchronizer: synchronizer)
        await harness.replay()

        let change = try #require(harness.appState.unsentOfflineChanges.first)
        try await harness.appState.discardUnsentChange(id: change.id)

        #expect(harness.appState.unsentOfflineChanges.isEmpty)
        #expect(try await harness.pendingChanges().isEmpty)
        #expect(try harness.storedDocumentPageIDs() == ["page-1", "page-2"])

        let relaunched = self.harness(container: harness.container, synchronizer: RecordingSynchronizer())
        try await relaunched.signIn()
        await relaunched.appState.finishDiscardingPageEdits()
        await relaunched.appState.queueStrandedPageEdits()

        #expect(try relaunched.storedDocumentPageIDs() == ["page-2"])
        #expect(try await relaunched.pendingChanges().compactMap(\.pageID) == ["page-2"])
    }

    @Test func editsMadeAfterDiscardingAreNotDiscarded() async throws {
        let harness = try await harnessWithTwoEditedPages(synchronizer: RecordingSynchronizer())
        let change = try #require(try harness.queue.pending(scope: harness.scope()).first)
        try harness.queue.setDiscarded(at: .distantPast, id: change.id, scope: harness.scope())

        await harness.appState.finishDiscardingPageEdits()

        #expect(try harness.storedDocumentPageIDs() == ["page-1", "page-2"])
        #expect(try await harness.pendingChanges() == [Self.marker])
    }

    private func harnessWithTwoEditedPages(synchronizer: RecordingSynchronizer) async throws -> SessionTestHarness {
        let harness = harness(container: try await storeWithOfflineEdit(), synchronizer: synchronizer)
        _ = try await harness.documentStore.append(
            Data("other".utf8), origin: .local, key: harness.documentKey("page-2")
        )
        for pageID in ["page-1", "page-2"] {
            try harness.storedCache.saveEditablePage(Self.editablePage(pageID), scope: harness.scope())
        }
        try await harness.signIn()
        return harness
    }

    private func storeWithOfflineEdit(isQueued: Bool = true) async throws -> ModelContainer {
        let earlierLaunch = SessionTestHarness { _ in .empty }
        _ = try await earlierLaunch.documentStore.append(
            Data("offline edit".utf8),
            origin: .local,
            key: earlierLaunch.documentKey("page-1")
        )
        if isQueued {
            try earlierLaunch.queue.enqueue(Self.marker, scope: earlierLaunch.scope())
        }
        return earlierLaunch.container
    }

    private func harness(container: ModelContainer, synchronizer: RecordingSynchronizer) -> SessionTestHarness {
        SessionTestHarness(
            container: container,
            crdtDocumentEngineFactory: SessionTestDocumentEngineFactory(),
            offlineCRDTSynchronizer: synchronizer
        ) { request in
            switch request.path {
            case "/api/auth/collab-token": .json(#"{"token":"token"}"#)
            case "/api/pages/info": Self.page(title: "Page")
            default: .list([])
            }
        }
    }

    nonisolated private static func page(title: String) -> ScriptedHTTPResponse {
        .json(#"{"id":"page-1","slugId":"page-1","title":"\#(title)","spaceId":"space-1"}"#)
    }

    private static func editablePage(_ id: String) -> DocmostEditablePage {
        DocmostEditablePage(
            id: id, slugId: id, title: id, content: ProseMirrorDocument(), icon: nil, spaceId: "space-1",
            updatedAt: nil, permissions: nil, lastUpdatedBy: nil
        )
    }
}

/// Stands in for the collaboration server: takes every pending update, or fails.
@MainActor
private final class RecordingSynchronizer: NativeEditorOfflineCRDTSynchronizing {
    private(set) var sentUpdates: [Data] = []
    var failure: (any Error)?
    var afterSending: (() async throws -> Void)?

    func synchronize(
        pageID: String,
        session: DocumentSession,
        url: URL,
        token: String,
        user: DocmostUser?
    ) async throws {
        if let failure { throw failure }
        let updates = try await session.pendingLocalUpdatePayloads()
        sentUpdates += updates
        try await session.syncCoordinator?.recordLocalUpdatesAcknowledged(updates)
        try await afterSending?()
    }
}

@MainActor
private final class DraftRefusingEngineFactory: NativeEditorCRDTDocumentEngineFactory {
    func makeDocumentEngine(
        pageID: String,
        title: String,
        document: NativeEditorDocument
    ) async throws -> any NativeEditorCRDTDocumentEngine {
        DraftRefusingEngine()
    }
}

/// Holds content that merging a draft would delete.
@MainActor
private final class DraftRefusingEngine: NativeEditorCRDTDocumentEngine {
    func encodeStateVector() async throws -> Data { Data([0]) }
    func encodeStateAsUpdate(for stateVector: Data) async throws -> Data { Data([1]) }
    func encodeDocumentState() async throws -> Data { Data([1]) }
    func applyRemoteUpdate(_ update: Data) async throws {}

    func flushPendingLocalChanges(
        title: String,
        document: NativeEditorDocument
    ) async throws -> NativeEditorCRDTSaveResult {
        throw NativeEditorJSCRDTEngineError.unsupportedContent(["mystery"])
    }
}
