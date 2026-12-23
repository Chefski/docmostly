import Foundation
import Testing
@testable import docmostly

@MainActor
struct AppStateRequestFailureTests {
    /// Every read that falls back to cached content when a request fails.
    nonisolated enum Read: CaseIterable, Sendable {
        case spaces, sidebarPages, editablePage, search, mentionSuggestions, recentPages, createdPages
        case comments, labels, favoriteIDs, pageWatchStatus, spaceWatchStatus

        // swiftlint:disable:next cyclomatic_complexity
        @MainActor func perform(on appState: AppState) async throws {
            switch self {
            case .spaces: await appState.loadSpaces()
            case .sidebarPages: _ = try await appState.loadSidebarPages(spaceId: "space-1")
            case .editablePage: _ = try await appState.loadEditablePage(idOrSlugId: "page-1")
            case .search: _ = try await appState.search(query: "query", spaceId: nil)
            case .mentionSuggestions: _ = try await appState.searchMentionSuggestions(query: "query", spaceId: nil)
            case .recentPages: _ = try await appState.loadRecentPages()
            case .createdPages: _ = try await appState.loadCreatedByPages()
            case .comments: _ = try await appState.loadComments(pageId: "page-1")
            case .labels: _ = try await appState.loadPageLabels(pageId: "page-1")
            case .favoriteIDs: _ = try await appState.loadFavoriteIds(type: .page)
            case .pageWatchStatus: _ = try await appState.loadPageWatchStatus(pageId: "page-1")
            case .spaceWatchStatus: _ = try await appState.loadSpaceWatchStatus(spaceId: "space-1")
            }
        }
    }

    @Test(arguments: Read.allCases)
    func cancelledReadChangesNothing(read: Read) async throws {
        let harness = SessionTestHarness { _ in throw URLError(.cancelled) }
        try await harness.signIn()

        do {
            try await read.perform(on: harness.appState)
            #expect(read == .spaces, "Only loadSpaces reports cancellation without throwing")
        } catch {
            #expect(error is CancellationError)
        }

        #expect(harness.appState.isOffline == false)
        #expect(harness.appState.statusMessage == nil)
    }

    @Test(arguments: Read.allCases)
    func unreachableServerMarksTheAppOffline(read: Read) async throws {
        let harness = SessionTestHarness { _ in throw URLError(.cannotConnectToHost) }
        try await harness.signIn()

        try? await read.perform(on: harness.appState)

        #expect(harness.appState.isOffline)
    }

    @Test(arguments: Read.allCases)
    func serverErrorDoesNotMarkTheAppOffline(read: Read) async throws {
        let harness = SessionTestHarness { _ in .status(500) }
        try await harness.signIn()

        try? await read.perform(on: harness.appState)

        #expect(harness.appState.isOffline == false)
    }

    @Test func serverErrorStillFallsBackToTheCache() async throws {
        let harness = SessionTestHarness { _ in .status(503) }
        try await harness.signIn()
        try harness.storedCache.savePageTree(
            spaceId: "space-1",
            parentPageId: nil,
            pages: harness.pages(["cached"]),
            scope: harness.scope()
        )

        let pages = try await harness.appState.loadSidebarPages(spaceId: "space-1")

        #expect(pages.map(\.id) == ["cached"])
    }

    @Test func serverErrorIsNotShownAsAPageWithoutComments() async throws {
        let harness = SessionTestHarness { _ in .status(500) }
        try await harness.signIn()

        await #expect(throws: APIError.self) {
            try await harness.appState.loadComments(pageId: "page-1")
        }
    }

    @Test func cancelledChangeIsStillQueuedWithoutGoingOffline() async throws {
        let harness = SessionTestHarness { _ in throw URLError(.cancelled) }
        try await harness.signIn()

        try await harness.appState.movePage(
            PageTreeMovePayload(pageId: "page-1", parentPageId: nil, position: "a1")
        )

        #expect(harness.appState.isOffline == false)
        #expect(try await harness.pendingChanges()
            == [.movePage(pageId: "page-1", parentPageId: nil, position: "a1")])
    }

    @Test func cancelledTreeAndRecentsLoadsShowNoError() async throws {
        let harness = SessionTestHarness { _ in throw URLError(.cancelled) }
        try await harness.signIn()
        let tree = PageTreeViewModel()
        let recents = RecentPagesViewModel()

        await tree.loadRoot(spaceId: "space-1", appState: harness.appState)
        await tree.loadSpaceActionState(spaceId: "space-1", appState: harness.appState)
        await recents.load(appState: harness.appState)

        #expect(tree.errorMessage == nil)
        #expect(tree.spaceActionErrorMessage == nil)
        #expect(recents.errorMessage == nil)
    }

    @Test func offlineRecentPagesStayInsideTheRequestedSpace() async throws {
        let harness = SessionTestHarness { _ in throw URLError(.notConnectedToInternet) }
        try await harness.signIn()
        // Pages opened later sort first, so the other space fills the most recent results.
        for page in try harness.pages(["wanted-1", "wanted-2"]) {
            try harness.storedCache.savePage(page, htmlContent: "", scope: harness.scope())
        }
        for page in try harness.pages((0..<10).map { "other-\($0)" }, spaceID: "space-2") {
            try harness.storedCache.savePage(page, htmlContent: "", scope: harness.scope())
        }

        let response = try await harness.appState.loadRecentPages(spaceId: "space-1", limit: 2)

        #expect(Set(response.items.map(\.id)) == ["wanted-1", "wanted-2"])
    }

    @Test func failedExpandKeepsTheNodeExpandableAndCanBeRetried() async throws {
        let childStatus = StatusBox(500)
        let harness = SessionTestHarness { request in
            guard request.parameters["pageId"] == "parent" else {
                return .list([ScriptedHTTPResponse.page("parent", hasChildren: true)])
            }
            let status = await childStatus.value
            return status == 200 ? .list([ScriptedHTTPResponse.page("child")]) : .status(status)
        }
        try await harness.signIn()
        let viewModel = PageTreeViewModel()
        await viewModel.loadRoot(spaceId: "space-1", appState: harness.appState)

        await viewModel.toggle(node: try #require(viewModel.nodes.first), appState: harness.appState)

        #expect(viewModel.errorMessage != nil)
        #expect(viewModel.nodes.first?.hasChildren == true)
        #expect(viewModel.nodes.first?.isChildrenLoaded == false)

        await childStatus.set(200)
        await viewModel.toggle(node: try #require(viewModel.nodes.first), appState: harness.appState)
        await viewModel.toggle(node: try #require(viewModel.nodes.first), appState: harness.appState)

        #expect(viewModel.nodes.first?.children.map(\.id) == ["child"])
    }

    @Test func clearingTheCacheReloadsSpacesAndKeepsTheSelection() async throws {
        let harness = SessionTestHarness { _ in
            .list([ScriptedHTTPResponse.space("space-1"), ScriptedHTTPResponse.space("space-2")])
        }
        try await harness.signIn()
        await harness.appState.loadSpaces()
        harness.appState.selectSpace(id: "space-2")
        try harness.storedCache.savePageTree(
            spaceId: "space-1",
            parentPageId: nil,
            pages: harness.pages(["cached"]),
            scope: harness.scope()
        )

        try await harness.appState.clearCache()

        #expect(harness.appState.spaces.map(\.id) == ["space-1", "space-2"])
        #expect(harness.appState.selectedSpaceID == "space-2")
        #expect(try harness.storedCache.loadEntirePageTree(spaceId: "space-1", scope: harness.scope()).isEmpty)
    }

    @Test func clearingTheCacheOfflineKeepsTheSpacesOnScreen() async throws {
        let harness = SessionTestHarness { _ in throw URLError(.notConnectedToInternet) }
        try await harness.signIn()
        try harness.cacheSpaces(["space-1"])
        await harness.appState.loadCachedSpaces()

        try await harness.appState.clearCache()

        #expect(harness.appState.spaces.map(\.id) == ["space-1"])
        #expect(harness.appState.selectedSpaceID == "space-1")
        #expect(try harness.storedCache.loadSpaces(scope: harness.scope()).isEmpty)
    }
}

private actor StatusBox {
    private(set) var value: Int

    init(_ value: Int) {
        self.value = value
    }

    func set(_ value: Int) {
        self.value = value
    }
}
