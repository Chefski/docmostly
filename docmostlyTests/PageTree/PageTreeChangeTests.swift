import Foundation
import Testing
@testable import docmostly

/// Changes made outside the tree, such as in the page reader, reach it without a reload.
@MainActor
struct PageTreeChangeTests {
    private let viewModel = PageTreeViewModel()

    @Test func changesMadeInTheReaderAreAppliedInPlace() async throws {
        let harness = try await loadedHarness()
        let appState = harness.appState
        let requests = await harness.sidebarRequests()

        appState.recordPageChange(.saved(pageID: "child", title: "Roadmap"))
        viewModel.applyPageChanges(from: appState)
        #expect(viewModel.nodes.node(id: "child")?.title == "Roadmap")

        appState.recordPageChange(.iconChanged(pageID: "child", icon: "🚀"))
        viewModel.applyPageChanges(from: appState)
        #expect(viewModel.nodes.node(id: "child")?.icon == "🚀")

        _ = try await appState.duplicatePage(pageId: "child")
        viewModel.applyPageChanges(from: appState)
        #expect(viewModel.visibleNodes.map(\.id) == ["parent", "child", "copy", "closed"])

        try await appState.deletePage(pageId: "child")
        viewModel.applyPageChanges(from: appState)
        #expect(viewModel.visibleNodes.map(\.id) == ["parent", "copy", "closed"])

        try await appState.movePageToSpace(pageId: "parent", spaceId: "space-2")
        viewModel.applyPageChanges(from: appState)
        #expect(viewModel.visibleNodes.map(\.id) == ["closed"])

        #expect(await harness.sidebarRequests() == requests)
    }

    @Test func everyChangeRefreshesTheRecentsButASaveOnlyMarksAnEdit() async throws {
        let harness = try await loadedHarness()
        let appState = harness.appState
        let discoveryRevision = appState.pageDiscoveryRevision

        _ = try await appState.createPage(spaceId: "space-1")
        _ = try await appState.duplicatePage(pageId: "child")
        try await appState.deletePage(pageId: "child")
        _ = try await appState.restorePage(pageId: "child")
        try await appState.movePage(PageTreeMovePayload(pageId: "child", parentPageId: nil, position: "a5"))
        #expect(appState.pageDiscoveryRevision == discoveryRevision + 5)
        #expect(appState.pageEditRevision == 0)

        appState.recordPageChange(.saved(pageID: "child", title: "Child"))
        #expect(appState.pageDiscoveryRevision == discoveryRevision + 5)
        #expect(appState.pageEditRevision == 1)
    }

    @Test func pageOfAnotherSpaceIsNotInserted() async throws {
        let harness = try await loadedHarness()

        _ = try await harness.appState.createPage(spaceId: "space-2")
        viewModel.applyPageChanges(from: harness.appState)

        #expect(viewModel.nodes.node(id: "created") == nil)
    }

    @Test func pageMovedIntoTheShownSpaceIsNotRemovedFromIt() {
        var tree = [PageTreeNode.stub("page")]

        tree.apply(.movedToSpace(pageID: "page", spaceID: "space-1"), spaceID: "space-1")

        #expect(tree.map(\.id) == ["page"])
    }

    @Test func pageRestoredBelowAnUnloadedParentDoesNotHideItsSiblings() async throws {
        let harness = try await loadedHarness()
        try await harness.appState.deletePage(pageId: "hidden-1")

        let restored = try #require(try harness.pages(["hidden-1"]).first)
        await viewModel.restorePage(restored, appState: harness.appState)
        #expect(viewModel.nodes.node(id: "closed")?.isChildrenLoaded == false)

        await viewModel.toggle(node: try #require(viewModel.nodes.node(id: "closed")), appState: harness.appState)
        #expect(viewModel.nodes.node(id: "closed")?.children.map(\.id) == ["hidden-1", "hidden-2"])
    }

    @Test func onlyTheNewestTitleOfAPageIsKept() {
        var log = PageChangeLog()
        log.record(.saved(pageID: "a", title: "R"))
        log.record(.removed(pageID: "b"))
        log.record(.saved(pageID: "a", title: "Ro"))

        #expect(log.changes(after: 0) == [.removed(pageID: "b"), .saved(pageID: "a", title: "Ro")])
        #expect(log.changes(after: 2) == [.saved(pageID: "a", title: "Ro")])
        #expect(log.changes(after: log.revision).isEmpty)
    }

    @Test func changesAreForgottenWhenTheSessionEnds() async throws {
        let harness = try await loadedHarness()
        harness.appState.recordPageChange(.removed(pageID: "child"))
        let revision = harness.appState.pageChangeLog.revision

        harness.appState.endSession()

        #expect(harness.appState.pageChangeLog.changes(after: 0).isEmpty)
        #expect(harness.appState.pageChangeLog.revision == revision)
    }

    @Test func movingAPageBelowItsOwnSubpageKeepsBoth() {
        let tree = [PageTreeNode.stub("a", children: [.stub("b", parentID: "a")])]
        var updated = tree

        updated.apply(.moved(PageTreeMovePayload(pageId: "a", parentPageId: "b", position: "a0")), spaceID: "space-1")

        #expect(updated == tree)
    }

    /// Shows `parent` with its subpage `child`, and `closed`, whose subpages are not loaded.
    private func loadedHarness() async throws -> SessionTestHarness {
        let server = PageTreeServer([
            .init(id: "parent"), .init(id: "child", parentID: "parent"),
            .init(id: "closed", position: "a1"), .init(id: "hidden-1", parentID: "closed"),
            .init(id: "hidden-2", parentID: "closed", position: "a1")
        ])
        let harness = try await SessionTestHarness.signedIn(with: server)
        await viewModel.loadRoot(spaceId: "space-1", appState: harness.appState)
        await viewModel.toggle(node: try #require(viewModel.nodes.first), appState: harness.appState)
        return harness
    }
}
