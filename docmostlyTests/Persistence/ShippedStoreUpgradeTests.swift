import Foundation
import SwiftData
import Testing
@testable import docmostly

/// Opens a store that the version on the App Store wrote, and checks that nothing in it is lost.
///
/// `ShippedStore.sqlite` was written by the code of commit e3a43a7 and holds only made-up content.
@MainActor
struct ShippedStoreUpgradeTests {
    private let scope = CacheScope(serverBaseURL: "https://docs.example.com", userID: "user-1")
    private let otherScope = CacheScope(serverBaseURL: "https://docs.example.com", userID: "user-2")

    @Test func everyQueuedChangeSurvivesInOrder() throws {
        let store = try UpgradedStore()

        let contents = try OfflineMutationQueue(context: ModelContext(store.container)).contents(scope: scope)

        #expect(contents.unreadable.isEmpty)
        #expect(contents.records.map(\.payload).map(Self.comparable) == Self.queuedPayloads.map(Self.comparable))
        #expect(contents.records.allSatisfy { $0.nextAttemptAt == nil && $0.deliveryCheck == nil })
        #expect(contents.records.first?.attemptCount == 2)
        #expect(contents.records.first?.lastErrorMessage == "HTTP 500")
        #expect(contents.nextReplayDate(at: .now) == .distantPast)
        // Nothing the shipped version queued counts as refused before this version has tried it.
        #expect(contents.unsentChanges.isEmpty)
        #expect(try OfflineMutationQueue(context: ModelContext(store.container)).pending(scope: otherScope)
            .map(\.payload) == [.watchPage(pageId: "other-user")])
    }

    @Test func cachedContentSurvives() throws {
        let store = try UpgradedStore()
        let cache = CacheRepository(context: ModelContext(store.container))

        #expect(try cache.loadSpaces(scope: scope).map(\.id) == ["space-1"])
        #expect(try cache.loadEntirePageTree(spaceId: "space-1", scope: scope).map(\.id) == ["stranded"])
        #expect(try cache.loadAttachmentLinks(pageId: "synced", scope: scope).map(\.fileName) == ["Plan.pdf"])
        for (pageID, text) in [
            ("stranded", "Tangerine harvest notes"), ("synced", "Lighthouse inventory"), ("queued", "Base body")
        ] {
            let page = try #require(try cache.loadEditablePage(idOrSlugId: pageID, scope: scope))
            #expect(page.title == "Title of \(pageID)")
            #expect(page.content == Self.document(text))
            #expect(page.permissions?.canEdit == true)
        }
        #expect(try cache.loadEditablePage(idOrSlugId: "other-user", scope: otherScope) != nil)
    }

    @Test func documentUpdatesAndDraftsSurvive() async throws {
        let store = try UpgradedStore()
        let peer = DocumentLocalPersistencePeer(modelContainer: store.container)

        let stranded = try await peer.load(key("stranded"))
        #expect(stranded.snapshot == Data([11]))
        #expect(stranded.updates.map(\.payload) == [Data([12]), Data([13])])
        #expect(stranded.updates.allSatisfy { $0.isPushed == false })
        #expect(try await peer.hasUnsentChanges(key("stranded")))
        #expect(try await peer.hasUnsentChanges(key("synced")) == false)

        let draft = try await peer.load(key("draft"))
        #expect(draft.retainedDraftTitle == "Draft title")
        #expect(draft.retainedDraft == Self.document("Kept draft"))
    }

    @Test func legacyBodiesInTheQueueAreStillMigrated() async throws {
        let store = try UpgradedStore()
        let peer = DocumentLocalPersistencePeer(modelContainer: store.container)

        #expect(try await peer.legacyMigrationCandidate(key("legacy-body"))?.seed == .queuedProseMirror(
            title: "Legacy title",
            document: Self.document("Legacy body"),
            cachedStateUpdate: Data([1, 2, 3])
        ))
        #expect(try await peer.legacyMigrationCandidate(key("legacy-crdt"))?.seed
            == .queuedCRDT(stateUpdate: Data([4, 5, 6])))
        #expect(try await peer.legacyMigrationCandidate(key("first-release"))?.seed == .queuedProseMirror(
            title: "First release",
            document: Self.document("First release body"),
            cachedStateUpdate: nil
        ))
    }

    @Test func pagesCachedByTheShippedVersionBecomeSearchable() throws {
        let store = try UpgradedStore()
        let cache = CacheRepository(context: ModelContext(store.container))
        let request = CachedSearchRequest(query: "tangerine", spaceId: nil, creatorId: nil, limit: 10, offset: 0)
        #expect(try cache.searchCachedPages(request, scope: scope).isEmpty)

        while try cache.indexPagesForSearch(limit: 1) > 0 {}

        #expect(try cache.searchCachedPages(request, scope: scope).map(\.id) == ["stranded"])
    }

    @Test func upgradingDoesNotCountPagesAsUnused() throws {
        let store = try UpgradedStore()
        let cache = CacheRepository(context: ModelContext(store.container))
        let longAfterTheShippedVersionSavedThem = Date.distantFuture

        // Rows this version has not indexed yet are never old enough.
        #expect(try cache.removePages(
            unusedSince: longAfterTheShippedVersionSavedThem,
            keeping: [],
            scope: scope
        ).isEmpty)
        while try cache.indexPagesForSearch(limit: 10) > 0 {}
        #expect(try cache.removePages(
            unusedSince: Date.now.addingTimeInterval(-60),
            keeping: [],
            scope: scope
        ).isEmpty)
    }

    /// Edits the shipped version dropped from its queue are queued again, and only those.
    @Test func strandedEditsAreQueuedAgain() async throws {
        let store = try UpgradedStore()
        let peer = DocumentLocalPersistencePeer(modelContainer: store.container)

        #expect(try await peer.queueStrandedEdits(scope: scope, workspaceID: "workspace-1") == ["draft", "stranded"])
        #expect(try await peer.queueStrandedEdits(scope: scope, workspaceID: "workspace-1").isEmpty)

        let payloads = try OfflineMutationQueue(context: ModelContext(store.container)).pending(scope: scope)
            .map(\.payload)
        #expect(payloads.count == Self.queuedPayloads.count + 2)
        #expect(payloads.suffix(2) == [
            .updatePageMetadata(pageId: "draft", title: "", baseTitle: ""),
            .updatePageMetadata(pageId: "stranded", title: "Title of stranded", baseTitle: "Title of stranded")
        ])
    }

    private func key(_ pageID: String) -> DocumentStoreKey {
        DocumentStoreKey(
            serverBaseURL: scope.serverBaseURL,
            userID: scope.userID,
            workspaceID: "workspace-1",
            pageID: pageID
        )
    }

    private static func document(_ text: String) -> ProseMirrorDocument {
        ProseMirrorDocument(content: [
            ProseMirrorNode(type: "paragraph", content: [ProseMirrorNode(type: "text", text: text)])
        ])
    }

    /// Replaces the JSON of a comment with its text, because the order of JSON keys differs between launches.
    private static func comparable(_ payload: OfflineMutationPayload) -> OfflineMutationPayload {
        guard case .createComment(
            let localId, let pageId, let content, let plainText, let type, let selection, let yjsSelection
        ) = payload else {
            return payload
        }
        return .createComment(
            localId: localId,
            pageId: pageId,
            content: CommentBody(jsonString: content)?.plainText ?? "Unreadable: \(content)",
            plainText: plainText,
            type: type,
            selection: selection,
            yjsSelection: yjsSelection
        )
    }

    private static func comment(
        _ number: Int,
        text: String,
        type: DocmostCommentType,
        selection: String?
    ) -> OfflineMutationPayload {
        .createComment(
            localId: "offline-comment-\(number)",
            pageId: "queued",
            content: CommentBody(plainText: text).jsonString,
            plainText: text,
            type: type,
            selection: selection,
            yjsSelection: nil
        )
    }

    private static let queuedPayloads: [OfflineMutationPayload] = [
        .updatePageMetadata(pageId: "queued", title: "New title", baseTitle: "Title of queued"),
        .updatePage(
            pageId: "legacy-body",
            title: "Legacy title",
            document: document("Legacy body"),
            baseTitle: "Legacy base",
            baseDocument: document("Legacy base body")
        ),
        .updatePageCRDT(
            pageId: "legacy-crdt",
            title: "CRDT title",
            document: document("CRDT body"),
            stateUpdate: Data([4, 5, 6]),
            baseTitle: "CRDT base"
        ),
        comment(1, text: "Queued comment", type: .page, selection: nil),
        comment(2, text: "Queued inline comment", type: .inline, selection: "Base"),
        .resolveComment(commentId: "comment-1", pageId: "queued", resolved: true),
        .addPageLabels(pageId: "queued", labels: [OfflinePageLabel(pageId: "queued", name: "harvest")]),
        .removePageLabel(pageId: "queued", labelId: "label-1"),
        .addFavorite(type: .page, pageId: "queued", spaceId: nil, templateId: nil),
        .removeFavorite(type: .space, pageId: nil, spaceId: "space-1", templateId: nil),
        .watchPage(pageId: "queued"),
        .unwatchPage(pageId: "synced"),
        .watchSpace(spaceId: "space-1"),
        .unwatchSpace(spaceId: "space-2"),
        .movePage(pageId: "queued", parentPageId: "synced", position: "a1"),
        .movePageToSpace(pageId: "synced", spaceId: "space-2"),
        // As the first version with a queue wrote them.
        .updatePage(pageId: "first-release", title: "First release", document: document("First release body")),
        .createComment(
            localId: OfflineMutationPayload.legacyCommentID(
                pageId: "first-release",
                content: #"{"type":"doc","content":[]}"#,
                type: .page,
                selection: nil
            ),
            pageId: "first-release",
            content: #"{"type":"doc","content":[]}"#,
            plainText: #"{"type":"doc","content":[]}"#,
            type: .page,
            selection: nil,
            yjsSelection: nil
        ),
        .addPageLabels(pageId: "first-release", labels: [OfflinePageLabel(pageId: "first-release", name: "ios")])
    ]
}

/// A private copy of the shipped store, opened the way the app opens its own.
@MainActor
private final class UpgradedStore {
    let container: ModelContainer
    private let directory: URL

    init() throws {
        let fixture = try #require(
            Bundle(for: Self.self).url(forResource: "ShippedStore", withExtension: "sqlite")
        )
        directory = URL.temporaryDirectory.appending(path: "ShippedStoreUpgradeTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let storeURL = directory.appending(path: "default.store")
        try FileManager.default.copyItem(at: fixture, to: storeURL)
        container = try DocmostlyModelContainer.open(storeAt: storeURL)
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }
}
