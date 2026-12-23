import Foundation
import SwiftData
import Testing
@testable import docmostly

@MainActor
struct AppStateCacheMaintenanceTests {
    @Test func clearingTheCacheKeepsEverythingUnsent() async throws {
        let harness = SessionTestHarness { _ in throw URLError(.notConnectedToInternet) }
        try await harness.signIn()
        try save(["synced", "edited"], in: harness)
        let store = harness.documentStore
        _ = try await store.append(Data([1]), origin: .remote, key: harness.documentKey("synced"))
        _ = try await store.append(Data([2]), origin: .local, key: harness.documentKey("edited"))
        try await store.retainDraft(ProseMirrorDocument(), title: "Draft", key: harness.documentKey("draft"))
        try await harness.appState.queueOfflineMutation(.watchPage(pageId: "synced"))

        try await harness.appState.clearCache()

        #expect(try harness.storedCache.loadEditablePage(idOrSlugId: "synced", scope: harness.scope()) == nil)
        #expect(try harness.storedCache.loadEditablePage(idOrSlugId: "edited", scope: harness.scope()) != nil)
        #expect(try harness.storedDocumentPageIDs() == ["draft", "edited"])
        #expect(try await store.pendingLocalUpdates(harness.documentKey("edited")).map(\.payload) == [Data([2])])
        #expect(try await store.load(harness.documentKey("draft")).retainedDraft != nil)
        #expect(try await harness.pendingChanges() == [.watchPage(pageId: "synced")])
    }

    /// An open editor keeps adding updates that only make sense on top of the stored state.
    @Test func clearingTheCacheKeepsTheStateOfOpenDocuments() async throws {
        let harness = SessionTestHarness(crdtDocumentEngineFactory: SessionTestDocumentEngineFactory()) { _ in
            .list([])
        }
        try await harness.signIn()
        let key = harness.documentKey("open")
        _ = try await harness.documentStore.append(Data("base".utf8), origin: .remote, key: key)
        _ = try await harness.appState.makeDocumentSession(
            pageID: "open", title: "Open", document: NativeEditorDocument()
        )

        try await harness.appState.clearCache()

        #expect(try await harness.documentStore.load(key).updates.map(\.payload) == [Data("base".utf8)])
    }

    @Test func pagesNobodyOpensAreRemovedUnlessTheyHoldUnsentEdits() async throws {
        let harness = SessionTestHarness { _ in .list([]) }
        try await harness.signIn()
        try save(["synced", "edited"], in: harness)
        _ = try await harness.documentStore.append(Data([1]), origin: .remote, key: harness.documentKey("synced"))
        _ = try await harness.documentStore.append(Data([2]), origin: .local, key: harness.documentKey("edited"))

        try await harness.appState.maintainPageCache(now: .now)
        #expect(try harness.storedCache.loadRecentPages(scope: harness.scope()).count == 2)

        try await harness.appState.maintainPageCache(
            now: .now.addingTimeInterval(AppState.cachedPageLifetime + 60)
        )
        #expect(try harness.storedCache.loadRecentPages(scope: harness.scope()).map(\.id) == ["edited"])
        #expect(try harness.storedDocumentPageIDs() == ["edited"])
    }

    @Test func openingAPageMovesItToTheTopOfTheRecentPages() async throws {
        let harness = SessionTestHarness { request in
            let id = request.parameters["pageId"] ?? ""
            return .json(#"{"id":"\#(id)","slugId":"\#(id)","title":"\#(id)","spaceId":"space-1"}"#)
        }
        try await harness.signIn()
        try save(["first", "second"], in: harness)

        _ = try await harness.appState.loadEditablePage(idOrSlugId: "first")
        await harness.appState.flushScheduledCacheWrites()

        #expect(try harness.storedCache.loadRecentPages(scope: harness.scope()).map(\.id) == ["first", "second"])
    }

    @Test func pagesCreatedByTheUserAreListedOffline() async throws {
        let harness = SessionTestHarness { _ in throw URLError(.notConnectedToInternet) }
        try await harness.signIn()
        try save(["mine"], creatorID: "user-1", in: harness)
        // More recent pages by someone else must not push it out of the list.
        try save((0..<10).map { "other-\($0)" }, creatorID: "user-2", in: harness)

        let response = try await harness.appState.loadCreatedByPages(limit: 2)

        #expect(response.items.map(\.id) == ["mine"])
    }

    private func save(_ ids: [String], creatorID: String? = nil, in harness: SessionTestHarness) throws {
        for id in ids {
            try harness.storedCache.saveEditablePage(
                DocmostEditablePage(
                    id: id, slugId: id, title: id, content: ProseMirrorDocument(), icon: nil, spaceId: "space-1",
                    updatedAt: nil, permissions: nil,
                    creator: creatorID.map { DocmostPagePerson(id: $0, name: $0, avatarUrl: nil) },
                    lastUpdatedBy: nil
                ),
                scope: harness.scope()
            )
        }
    }
}
