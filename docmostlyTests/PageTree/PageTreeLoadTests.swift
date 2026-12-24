import Foundation
import Testing
@testable import docmostly

@MainActor
struct PageTreeLoadTests {
    private let viewModel = PageTreeViewModel()

    @Test func expandedNodesReloadSixAtATimeInsteadOfOneByOne() async throws {
        let parentIDs = (10..<40).map { "parent-\($0)" }
        let server = PageTreeServer(parentIDs.flatMap { id in
            [.init(id: id, position: id), .init(id: "child-of-\(id)", parentID: id)]
        })
        let harness = try await SessionTestHarness.signedIn(with: server)
        await viewModel.loadRoot(spaceId: "space-1", appState: harness.appState)
        for node in viewModel.nodes {
            viewModel.toggleExpansion(node: node)
        }
        let gate = RequestGate()
        for id in parentIDs {
            await server.hold("sidebar-pages", id: id, at: gate)
        }

        let reload = Task { await viewModel.loadRoot(spaceId: "space-1", appState: harness.appState) }
        await gate.waitForArrivals(6)
        await drainReadyWork()
        #expect(await gate.arrivals == 6)

        await gate.open()
        await reload.value
        #expect(await gate.arrivals == 30)
        #expect(viewModel.nodes.map(\.id) == parentIDs)
        #expect(viewModel.nodes.allSatisfy { $0.isChildrenLoaded && $0.children.map(\.id) == ["child-of-\($0.id)"] })
        #expect(viewModel.visibleNodes.count == 60)
    }

    @Test func nestedExpandedNodesReloadLevelByLevel() async throws {
        let server = PageTreeServer([
            .init(id: "a"), .init(id: "b", parentID: "a"), .init(id: "c", parentID: "b"), .init(id: "collapsed"),
            .init(id: "hidden", parentID: "collapsed")
        ])
        let harness = try await SessionTestHarness.signedIn(with: server)
        await viewModel.loadRoot(spaceId: "space-1", appState: harness.appState)
        await viewModel.toggle(node: try node("a"), appState: harness.appState)
        await viewModel.toggle(node: try node("b"), appState: harness.appState)
        await server.add(.init(id: "new", parentID: "b", position: "a1"))
        let earlierRequests = await harness.sidebarRequests().count

        await viewModel.loadRoot(spaceId: "space-1", appState: harness.appState)

        #expect(await Array(harness.sidebarRequests().dropFirst(earlierRequests)) == ["space-1", "a", "b"])
        #expect(viewModel.visibleNodes.map(\.id) == ["a", "b", "c", "new", "collapsed"])
    }

    @Test func oneFailingNodeKeepsItsSubpagesAndDoesNotStopTheOthers() async throws {
        let server = PageTreeServer(["a", "b", "c"].flatMap { id in
            [.init(id: id, position: id), .init(id: "old-\(id)", parentID: id)]
        })
        let harness = try await SessionTestHarness.signedIn(with: server)
        await viewModel.loadRoot(spaceId: "space-1", appState: harness.appState)
        for id in ["a", "b", "c"] {
            await viewModel.toggle(node: try node(id), appState: harness.appState)
            await server.add(.init(id: "new-\(id)", parentID: id, position: "a1"))
        }
        await server.fail("sidebar-pages", id: "b", status: 403)

        await viewModel.loadRoot(spaceId: "space-1", appState: harness.appState)

        #expect(try node("a").children.map(\.id) == ["old-a", "new-a"])
        #expect(try node("c").children.map(\.id) == ["old-c", "new-c"])
        #expect(try node("b").children.map(\.id) == ["old-b"])
        #expect(try node("b").isChildrenLoaded == false)
        #expect(viewModel.errorMessage != nil)

        await server.fail("sidebar-pages", id: "b", status: nil)
        await viewModel.toggle(node: try node("b"), appState: harness.appState)
        await viewModel.toggle(node: try node("b"), appState: harness.appState)
        #expect(try node("b").children.map(\.id) == ["old-b", "new-b"])
    }

    @Test func switchingSpacesHidesThePreviousTreeAtOnce() async throws {
        let server = PageTreeServer([.init(id: "first"), .init(id: "second", spaceID: "space-2")])
        let harness = try await SessionTestHarness.signedIn(with: server)
        await viewModel.loadRoot(spaceId: "space-1", appState: harness.appState)
        let gate = RequestGate()
        await server.hold("sidebar-pages", id: "space-2", at: gate)

        let load = Task { await viewModel.loadRoot(spaceId: "space-2", appState: harness.appState) }
        await gate.waitForArrivals()
        #expect(viewModel.nodes.isEmpty)
        #expect(viewModel.visibleNodes.isEmpty)

        await gate.open()
        await load.value
        #expect(viewModel.nodes.map(\.id) == ["second"])
    }

    @Test func lateTreeOfThePreviousSpaceIsDropped() async throws {
        let server = PageTreeServer([.init(id: "first"), .init(id: "second", spaceID: "space-2")])
        let harness = try await SessionTestHarness.signedIn(with: server)
        let gate = RequestGate()
        await server.hold("sidebar-pages", id: "space-1", at: gate)

        let lateLoad = Task { await viewModel.loadRoot(spaceId: "space-1", appState: harness.appState) }
        await gate.waitForArrivals()
        await viewModel.loadRoot(spaceId: "space-2", appState: harness.appState)
        await gate.open()
        await lateLoad.value

        #expect(viewModel.nodes.map(\.id) == ["second"])
        #expect(viewModel.isLoading == false)
    }

    @Test func pageCreatedDuringAColdLoadDoesNotReplaceTheTree() async throws {
        let server = PageTreeServer([.init(id: "a", position: "a0"), .init(id: "b", position: "a1")])
        let harness = try await SessionTestHarness.signedIn(with: server)
        let gate = RequestGate()
        await server.hold("sidebar-pages", id: "space-1", at: gate)

        let load = Task { await viewModel.loadRoot(spaceId: "space-1", appState: harness.appState) }
        await gate.waitForArrivals()
        _ = await viewModel.createPage(title: "", parentPageId: nil, spaceId: "space-1", appState: harness.appState)
        #expect(viewModel.nodes.map(\.id) == ["created"])
        await gate.open()
        await load.value

        #expect(viewModel.nodes.map(\.id) == ["a", "b", "created"])
    }

    @Test func changesMadeDuringALoadSurviveItsOlderAnswer() async throws {
        let server = PageTreeServer([.init(id: "renamed", title: "Untitled"), .init(id: "trashed", position: "a1")])
        let harness = try await SessionTestHarness.signedIn(with: server)
        let gate = RequestGate()
        await server.hold("sidebar-pages", id: "space-1", at: gate)

        let load = Task { await viewModel.loadRoot(spaceId: "space-1", appState: harness.appState) }
        await gate.waitForArrivals()
        harness.appState.recordPageChange(.saved(pageID: "renamed", title: "Roadmap"))
        try await harness.appState.deletePage(pageId: "trashed")
        await gate.open()
        await load.value

        #expect(viewModel.nodes.map(\.title) == ["Roadmap"])
    }

    @Test func editingThePageTreeDoesNotDropSubpagesThatAreLoading() async throws {
        let server = PageTreeServer([
            .init(id: "parent"), .init(id: "child", parentID: "parent"), .init(id: "other", position: "a1")
        ])
        let harness = try await SessionTestHarness.signedIn(with: server)
        await viewModel.loadRoot(spaceId: "space-1", appState: harness.appState)
        let gate = RequestGate()
        await server.hold("sidebar-pages", id: "parent", at: gate)

        let parent = try node("parent")
        let expansion = Task { await viewModel.toggle(node: parent, appState: harness.appState) }
        await gate.waitForArrivals()
        await viewModel.deletePage(try node("other"), appState: harness.appState)
        await gate.open()
        await expansion.value

        #expect(viewModel.visibleNodes.map(\.id) == ["parent", "child"])
    }

    @Test func pageThatMovedOnTheServerIsShownOnlyAtItsNewPlace() {
        let tree = [
            PageTreeNode.stub("old-parent", children: [.stub("page", parentID: "old-parent")]),
            PageTreeNode.stub("new-parent", hasChildren: true)
        ]

        let updated = tree.replacingChildren(["new-parent": [.stub("page", parentID: "new-parent")]])

        #expect(updated.node(id: "old-parent")?.children.isEmpty == true)
        #expect(updated.node(id: "new-parent")?.children.map(\.id) == ["page"])
    }

    @Test func answerThatPutsAPageBelowItsOwnSubpageDoesNotHideBoth() {
        let tree = [PageTreeNode.stub("a", children: [.stub("b", parentID: "a", hasChildren: true)])]

        let updated = tree.replacingChildren(["b": [.stub("a", hasChildren: true), .stub("c")]])

        #expect(updated.visibleNodes(expandedIDs: ["a", "b"]).map(\.id) == ["a", "b", "c"])
    }

    private func node(_ id: String) throws -> PageTreeNode {
        try #require(viewModel.nodes.node(id: id))
    }
}

extension PageTreeNode {
    static func stub(
        _ id: String,
        parentID: String? = nil,
        position: String = "a0",
        hasChildren: Bool = false,
        children: [PageTreeNode] = []
    ) -> PageTreeNode {
        PageTreeNode(
            id: id,
            slugId: id,
            title: id,
            icon: nil,
            spaceId: "space-1",
            parentPageId: parentID,
            position: position,
            hasChildren: hasChildren || children.isEmpty == false,
            children: children,
            isChildrenLoaded: children.isEmpty == false
        )
    }
}
