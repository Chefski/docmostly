import Foundation
import Testing
@testable import docmostly

@MainActor
struct PageTreeMoveTests {
    private let viewModel = PageTreeViewModel()
    private let server = PageTreeServer([
        .init(id: "a", position: "a0"), .init(id: "a1", parentID: "a", position: "a0"),
        .init(id: "b", position: "a1"), .init(id: "b1", parentID: "b", position: "a0"),
        .init(id: "b2", parentID: "b", position: "a1"), .init(id: "c", position: "a2")
    ])

    @Test func failedMoveOnlyMovesThatPageBack() async throws {
        let harness = try await loadedHarness()
        let gate = RequestGate()
        await server.hold("move", at: gate)
        await server.fail("move", status: 400)

        let move = startMove(of: "c", .reorderBefore(targetID: "a"), in: harness)
        await gate.waitForArrivals()
        #expect(viewModel.nodes.map(\.id) == ["c", "a", "b"])
        await viewModel.toggle(node: try node("a"), appState: harness.appState)
        await gate.open()
        await move.value

        #expect(viewModel.nodes.map(\.id) == ["a", "b", "c"])
        #expect(try node("c").position == "a2")
        #expect(try node("a").children.map(\.id) == ["a1"])
        #expect(viewModel.errorMessage != nil)
    }

    @Test func pageDroppedOnAnUnloadedParentFollowsItsLastSubpage() async throws {
        let harness = try await loadedHarness()

        await viewModel.movePage(sourceID: "c", operation: .makeChild(targetID: "b"), appState: harness.appState)

        let request = try #require(await harness.loader.requests.last { $0.path.hasSuffix("pages/move") })
        #expect(request.parameters["parentPageId"] == "b")
        #expect(request.parameters["position"] == "a2")
        #expect(try node("b").children.map(\.id) == ["b1", "b2", "c"])
    }

    @Test func offlineDropOnAnUnloadedParentIsStillQueued() async throws {
        let harness = SessionTestHarness { _ in throw URLError(.notConnectedToInternet) }
        try await harness.signIn()
        try harness.storedCache.savePageTree(
            spaceId: "space-1",
            parentPageId: nil,
            pages: harness.pages(["b", "c"]).map { $0.withChildren($0.id == "b") },
            scope: harness.scope()
        )
        await viewModel.loadRoot(spaceId: "space-1", appState: harness.appState)

        await viewModel.movePage(sourceID: "c", operation: .makeChild(targetID: "b"), appState: harness.appState)

        #expect(try await harness.pendingChanges() == [.movePage(pageId: "c", parentPageId: "b", position: "a0")])
        #expect(viewModel.errorMessage == nil)

        // The cache still has the old place, which must not come back while the move is queued.
        await viewModel.loadRoot(spaceId: "space-1", appState: harness.appState)
        #expect(viewModel.nodes.map(\.id) == ["b"])
    }

    @Test func failedMovesOfTheSamePageEndWhereItStarted() async throws {
        let harness = try await loadedHarness()
        let gate = RequestGate()
        await server.hold("move", at: gate)
        await server.fail("move", status: 400)

        let firstMove = startMove(of: "c", .reorderBefore(targetID: "a"), in: harness)
        await gate.waitForArrivals(1)
        let secondMove = startMove(of: "c", .reorderAfter(targetID: "a"), in: harness)
        await gate.waitForArrivals(2)
        #expect(viewModel.nodes.map(\.id) == ["a", "c", "b"])
        await gate.open()
        await firstMove.value
        await secondMove.value

        #expect(viewModel.nodes.map(\.id) == ["a", "b", "c"])
        #expect(try node("c").position == "a2")
    }

    @Test func moveInProgressSurvivesAReload() async throws {
        let harness = try await loadedHarness()
        let gate = RequestGate()
        await server.hold("move", at: gate)

        let move = startMove(of: "c", .reorderBefore(targetID: "a"), in: harness)
        await gate.waitForArrivals()
        await viewModel.loadRoot(spaceId: "space-1", appState: harness.appState)
        #expect(viewModel.nodes.map(\.id) == ["c", "a", "b"])
        await gate.open()
        await move.value

        #expect(viewModel.nodes.map(\.id) == ["c", "a", "b"])
    }

    private func startMove(
        of pageID: String,
        _ operation: PageTreeDropOperation,
        in harness: SessionTestHarness
    ) -> Task<Void, Never> {
        Task { await viewModel.movePage(sourceID: pageID, operation: operation, appState: harness.appState) }
    }

    private func loadedHarness() async throws -> SessionTestHarness {
        let harness = try await SessionTestHarness.signedIn(with: server)
        await viewModel.loadRoot(spaceId: "space-1", appState: harness.appState)
        return harness
    }

    private func node(_ id: String) throws -> PageTreeNode {
        try #require(viewModel.nodes.node(id: id))
    }
}

private extension DocmostPage {
    func withChildren(_ hasChildren: Bool) -> DocmostPage {
        DocmostPage(
            id: id, slugId: slugId, title: title, content: nil, icon: nil, coverPhoto: nil, parentPageId: nil,
            creatorId: nil, spaceId: spaceId, workspaceId: nil, isLocked: nil, lastUpdatedById: nil, createdAt: nil,
            updatedAt: nil, deletedAt: nil, position: id, hasChildren: hasChildren, permissions: nil, creator: nil,
            lastUpdatedBy: nil, contributors: nil, space: nil
        )
    }
}
