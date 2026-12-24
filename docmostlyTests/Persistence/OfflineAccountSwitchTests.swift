import Foundation
import SwiftData
import Testing
@testable import docmostly

/// Work on the queue that is still going on when another account signs in, with edits to the same page.
@MainActor
struct OfflineAccountSwitchTests {
    private static let edit = OfflineMutationPayload.updatePageMetadata(
        pageId: "page-1",
        title: "Page",
        baseTitle: "Page"
    )

    @Test func discardingDoesNotReachTheNextAccountsDocument() async throws {
        let (harness, gate) = try await harnessWithAPassInFlight()
        let change = try #require(try harness.queue.pending(scope: harness.scope()).last)

        let discard = Task { try await harness.appState.discardUnsentChange(id: change.id) }
        try await switchAccount(of: harness, whileHeldAt: gate)
        _ = await discard.result

        try await expectBothAccountsKeepTheirEdits(in: harness)
    }

    @Test func resolvingAConflictDoesNotReachTheNextAccountsQueue() async throws {
        let (harness, gate) = try await harnessWithAPassInFlight()

        let resolution = Task {
            try await harness.appState.discardPendingCollaborativeDraft(pageId: "page-1", through: .distantFuture)
        }
        try await switchAccount(of: harness, whileHeldAt: gate)
        _ = await resolution.result

        try await expectBothAccountsKeepTheirEdits(in: harness)
    }

    @Test func keepingALocalDraftDoesNotReachTheNextAccountsQueue() async throws {
        let (harness, gate) = try await harnessWithAPassInFlight()

        let resolution = Task {
            try await harness.appState.keepPendingCollaborativeDraft(
                pageId: "page-1",
                title: "Belongs to user-1",
                document: ProseMirrorDocument(),
                remoteBaseTitle: "Remote",
                replacingThrough: .distantFuture
            )
        }
        try await switchAccount(of: harness, whileHeldAt: gate)
        _ = await resolution.result

        try await expectBothAccountsKeepTheirEdits(in: harness)
        let scope = harness.scope(userID: "user-2")
        let page = try harness.storedCache.loadEditablePage(idOrSlugId: "page-1", scope: scope)
        #expect(page?.title == "Page")
    }

    /// Signed in as user-1, with a pass that waits for the server's answer to an unrelated change.
    private func harnessWithAPassInFlight() async throws -> (SessionTestHarness, RequestGate) {
        let gate = RequestGate()
        let harness = SessionTestHarness(
            crdtDocumentEngineFactory: SessionTestDocumentEngineFactory()
        ) { request in
            guard request.path == "/api/pages/move" else { return .empty }
            await gate.pass()
            return .empty
        }
        for userID in ["user-1", "user-2"] {
            _ = try await harness.documentStore.append(
                Data("edit by \(userID)".utf8),
                origin: .local,
                key: harness.documentKey("page-1", userID: userID)
            )
            try harness.storedCache.saveEditablePage(
                DocmostEditablePage(
                    id: "page-1", slugId: "page-1", title: "Page", content: ProseMirrorDocument(), icon: nil,
                    spaceId: "space-1", updatedAt: nil, permissions: nil, lastUpdatedBy: nil
                ),
                scope: harness.scope(userID: userID)
            )
        }
        try harness.queue.enqueue(
            .movePage(pageId: "other", parentPageId: nil, position: "a1"),
            scope: harness.scope()
        )
        try harness.queue.enqueue(Self.edit, scope: harness.scope())
        try harness.queue.enqueue(Self.edit, scope: harness.scope(userID: "user-2"))
        try await harness.signIn()
        harness.appState.scheduleOfflineQueueReconciliation()
        await gate.waitForArrivals()
        return (harness, gate)
    }

    private func switchAccount(of harness: SessionTestHarness, whileHeldAt gate: RequestGate) async throws {
        for _ in 0..<100 {
            await Task.yield()
        }
        await harness.appState.logout()
        try await harness.signIn(userID: "user-2")
        await gate.open()
    }

    private func expectBothAccountsKeepTheirEdits(in harness: SessionTestHarness) async throws {
        for userID in ["user-1", "user-2"] {
            let key = harness.documentKey("page-1", userID: userID)
            #expect(try await harness.documentStore.hasUnsentChanges(key), "\(userID)")
            let scope = harness.scope(userID: userID)
            #expect(try harness.storedCache.loadEditablePage(idOrSlugId: "page-1", scope: scope) != nil, "\(userID)")
            #expect(try await harness.pendingChanges(userID: userID).contains(Self.edit), "\(userID)")
        }
    }
}
