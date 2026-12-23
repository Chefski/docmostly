import Foundation
import Testing
@testable import docmostly

@MainActor
struct NativeEditorCRDTAcknowledgementTests {
    @Test func aMatchingEchoConfirmsALiveUpdate() async throws {
        let session = try await session(pending: ["live"])
        let coordinator = try #require(session.syncCoordinator)
        let update = Data("live".utf8)
        _ = await coordinator.broadcastLocalUpdate(update)

        // A state reply is not an echo, even when it happens to hold the same bytes.
        _ = try await coordinator.receive(.stepTwo(update))
        #expect(try await session.pendingLocalUpdatePayloads() == [update])

        _ = await coordinator.broadcastLocalUpdate(update)
        _ = try await coordinator.receive(.update(update))
        #expect(try await session.pendingLocalUpdatePayloads().isEmpty)
    }

    @Test func aNewConnectionStartsWithAFreshByteBudget() async throws {
        let session = try await session(pending: [])
        let coordinator = try #require(session.syncCoordinator)
        let driver = NativeEditorCollaborationSyncDriver(documentName: "page.page-1", coordinator: coordinator)
        let payload = Data(repeating: 1, count: NativeEditorCRDTSyncCoordinator.maximumRemoteSyncSessionBytes * 2 / 5)
        _ = try await coordinator.receive(.stepOne(payload))
        _ = try await coordinator.receive(.stepOne(payload))
        await #expect(throws: NativeEditorCRDTSyncCoordinatorError.remotePayloadTooLarge) {
            _ = try await coordinator.receive(.stepOne(payload))
        }

        _ = try await driver.outboundFramesAfterAuthentication()

        _ = try await coordinator.receive(.stepOne(payload))
    }

    @Test func reconciliationWaitsOnTheOpenConnectionInsteadOfOpeningAnother() async throws {
        let session = try await session(pending: ["saved"])
        let coordinator = try #require(session.syncCoordinator)
        await coordinator.connectionDidOpen(UUID())
        let synchronizer = NativeEditorOfflineCRDTSynchronizer(liveConnectionTimeout: .seconds(60))
        // Nothing listens here, so opening a second connection would throw.
        let url = try #require(URL(string: "ws://127.0.0.1:1/collab"))

        async let synchronization: Void = synchronizer.synchronize(
            pageID: "page-1", session: session, url: url, token: "token", user: nil
        )
        _ = await coordinator.broadcastLocalUpdate(Data("saved".utf8))
        _ = try await coordinator.receive(.update(Data("saved".utf8)))

        try await synchronization
    }

    @Test func reconciliationDoesNotWaitForEditsTypedAfterItStarted() async throws {
        let session = try await session(pending: ["saved"])
        let goal = try await NativeEditorOfflineCRDTSyncGoal(session: session)
        let later = Data("typed later".utf8)

        _ = try await peer.append(later, origin: .local, key: key)
        #expect(try await goal.isReached() == false)
        try await peer.markPushed([Data("saved".utf8)], key: key)

        #expect(try await goal.isReached())
        #expect(try await session.pendingLocalUpdatePayloads() == [later])
    }

    @Test func aGoalWithADraftWaitsForEverythingTheDraftBecomes() async throws {
        let session = try await session(pending: ["saved"])
        try await session.retainDraft(title: "Page", document: ProseMirrorDocument())
        let goal = try await NativeEditorOfflineCRDTSyncGoal(session: session)

        try await peer.markPushed([Data("saved".utf8)], key: key)
        #expect(try await goal.isReached() == false)
        _ = try await #require(session.syncCoordinator).receive(.update(Data("remote".utf8)))
        #expect(try await goal.isReached() == false)

        try await peer.markPushed(session.pendingLocalUpdatePayloads(), key: key)
        #expect(try await goal.isReached())
    }

    @Test func onlyAConnectionThatLastedResetsTheBackoff() {
        let start = ContinuousClock.now
        var stability = NativeEditorCollabConnectionStability()
        #expect(stability.isStable(at: start + .seconds(3600)) == false)

        stability.markAuthenticated(at: start)
        stability.markAuthenticated(at: start + .seconds(20))

        #expect(stability.isStable(at: start + .seconds(29)) == false)
        #expect(stability.isStable(at: start + .seconds(30)))
    }

    private let peer = DocumentLocalPersistencePeer(
        modelContainer: DocmostlyModelContainer.make(isStoredInMemoryOnly: true)
    )
    private let key = DocumentStoreKey(
        serverBaseURL: "https://docs.example.com",
        userID: "user-1",
        workspaceID: "workspace-1",
        pageID: "page-1"
    )

    private func session(pending: [String]) async throws -> DocumentSession {
        for update in pending {
            _ = try await peer.append(Data(update.utf8), origin: .local, key: key)
        }
        let registry = DocumentSessionRegistry(localPeer: peer, engineFactory: SessionTestDocumentEngineFactory())
        return try await registry.session(for: key, title: "Page", document: NativeEditorDocument())
    }
}
