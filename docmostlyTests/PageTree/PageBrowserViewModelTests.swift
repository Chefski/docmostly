import Foundation
import Testing
@testable import docmostly

@MainActor
struct PageBrowserViewModelTests {
    @Test func loadsRecentlyUpdatedPagesForSelectedSpace() async throws {
        let provider = PageBrowserProviderSpy()
        provider.recentPages = [Self.page(id: "recent-1", title: "Roadmap")]
        let viewModel = PageBrowserViewModel()

        await viewModel.load(space: Self.space, provider: provider)

        #expect(viewModel.items.map(\.title) == ["Roadmap"])
        #expect(provider.recentRequests == [PageBrowserProviderSpy.Request(spaceId: "space-1", userId: nil)])
    }

    @Test func loadsFavoritePagesForSelectedSpace() async throws {
        let provider = PageBrowserProviderSpy()
        provider.favorites = [
            Self.favorite(id: "favorite-1", title: "Launch Plan"),
            Self.favoriteWithoutPage(id: "favorite-2")
        ]
        let viewModel = PageBrowserViewModel()
        viewModel.selectedScope = .favorites

        await viewModel.load(space: Self.space, provider: provider)

        #expect(viewModel.items.map(\.slugId) == ["launch-plan"])
        #expect(viewModel.items.map(\.updatedAt) == [nil])
        #expect(provider.favoriteRequests == [PageBrowserProviderSpy.Request(spaceId: "space-1", userId: nil)])
    }

    @Test func loadsCreatedByMePagesForCurrentUser() async throws {
        let provider = PageBrowserProviderSpy()
        provider.currentPageBrowserUserID = "user-1"
        provider.createdPages = [Self.page(id: "created-1", title: "My Notes")]
        let viewModel = PageBrowserViewModel()
        viewModel.selectedScope = .createdByMe

        await viewModel.load(space: Self.space, provider: provider)

        #expect(viewModel.items.map(\.title) == ["My Notes"])
        #expect(provider.createdRequests == [PageBrowserProviderSpy.Request(spaceId: "space-1", userId: "user-1")])
    }

    @Test func loadsRecentlyUpdatedPagesAcrossAllSpaces() async throws {
        let provider = PageBrowserProviderSpy()
        provider.recentPages = [Self.page(id: "recent-1", title: "Roadmap")]
        let viewModel = PageBrowserViewModel()

        await viewModel.load(spaces: [Self.space], provider: provider)

        #expect(viewModel.items.map(\.title) == ["Roadmap"])
        #expect(viewModel.items.map(\.subtitle) == ["Jumpseat"])
        #expect(provider.recentRequests == [PageBrowserProviderSpy.Request(spaceId: nil, userId: nil)])
    }

    @Test func loadsFavoritePagesAcrossAllSpaces() async throws {
        let provider = PageBrowserProviderSpy()
        provider.favorites = [Self.favorite(id: "favorite-1", title: "Launch Plan")]
        let viewModel = PageBrowserViewModel()
        viewModel.selectedScope = .favorites

        await viewModel.load(spaces: [Self.space], provider: provider)

        #expect(viewModel.items.map(\.subtitle) == ["Jumpseat"])
        #expect(provider.favoriteRequests == [PageBrowserProviderSpy.Request(spaceId: nil, userId: nil)])
    }

    @Test func loadsCreatedByMePagesAcrossAllSpaces() async throws {
        let provider = PageBrowserProviderSpy()
        provider.currentPageBrowserUserID = "user-1"
        provider.createdPages = [Self.page(id: "created-1", title: "My Notes")]
        let viewModel = PageBrowserViewModel()
        viewModel.selectedScope = .createdByMe

        await viewModel.load(spaces: [Self.space], provider: provider)

        #expect(provider.createdRequests == [PageBrowserProviderSpy.Request(spaceId: nil, userId: "user-1")])
    }

    @Test func switchingSpacesHidesThePreviousPagesAtOnce() async throws {
        let provider = PageBrowserProviderSpy()
        provider.recentPages = [Self.page(id: "recent-1", title: "Roadmap")]
        let viewModel = PageBrowserViewModel()
        await viewModel.load(space: Self.space, provider: provider)
        let gate = RequestGate()
        provider.recentsGate = gate

        let refresh = Task { await viewModel.load(space: Self.space, provider: provider) }
        await gate.waitForArrivals(1)
        #expect(viewModel.items.map(\.title) == ["Roadmap"])

        let otherSpace = Self.makeSpace(id: "space-2", name: "Other")
        let switchLoad = Task { await viewModel.load(space: otherSpace, provider: provider) }
        await gate.waitForArrivals(2)
        #expect(viewModel.items.isEmpty)
        #expect(viewModel.isLoading)

        provider.recentPages = []
        await gate.open()
        await refresh.value
        await switchLoad.value
    }

    @Test func switchingScopesHidesThePreviousPagesAtOnce() async throws {
        let provider = PageBrowserProviderSpy()
        let viewModel = PageBrowserViewModel()
        viewModel.selectedScope = .favorites
        provider.favorites = [Self.favorite(id: "favorite-1", title: "Launch Plan")]
        await viewModel.load(space: Self.space, provider: provider)
        let gate = RequestGate()
        provider.recentsGate = gate

        viewModel.selectedScope = .recentlyUpdated
        let load = Task { await viewModel.load(space: Self.space, provider: provider) }
        await gate.waitForArrivals()

        #expect(viewModel.items.isEmpty)
        await gate.open()
        await load.value
    }

    @Test func savesReloadTheListOnceEditingPauses() async throws {
        let pause = RequestGate()
        let provider = PageBrowserProviderSpy()
        let viewModel = PageBrowserViewModel(editReloader: EditingPauseReloader(waitForPause: {
            await pause.pass()
            try Task.checkCancellation()
        }))
        let reload: @MainActor () async -> Void = { await viewModel.load(space: Self.space, provider: provider) }
        await viewModel.load(space: Self.space, provider: provider)

        // Nothing was saved since the list loaded.
        await viewModel.reloadAfterEdits(provider: provider, reload: reload)
        #expect(await pause.arrivals == 0)

        provider.pageEditRevision += 1
        let firstSave = Task { await viewModel.reloadAfterEdits(provider: provider, reload: reload) }
        await pause.waitForArrivals(1)
        // The view restarts its task on the next save.
        firstSave.cancel()
        provider.pageEditRevision += 1
        let secondSave = Task { await viewModel.reloadAfterEdits(provider: provider, reload: reload) }
        await pause.waitForArrivals(2)
        #expect(provider.recentRequests.count == 1)

        await pause.open()
        await firstSave.value
        await secondSave.value
        #expect(provider.recentRequests.count == 2)
    }

    @Test func savesBeforeTheFirstLoadDoNotLoadTheList() async throws {
        let provider = PageBrowserProviderSpy()
        provider.pageEditRevision = 3
        let viewModel = PageBrowserViewModel(editReloader: EditingPauseReloader(waitForPause: { }))

        await viewModel.reloadAfterEdits(provider: provider) {
            await viewModel.load(space: Self.space, provider: provider)
        }

        #expect(provider.recentRequests.isEmpty)
    }

    private static let space = makeSpace(id: "space-1", name: "Jumpseat")

    private static func makeSpace(id: String, name: String) -> DocmostSpace {
        DocmostSpace(
            id: id,
            name: name,
            description: nil,
            logo: nil,
            slug: id,
            hostname: nil,
            creatorId: nil,
            createdAt: nil,
            updatedAt: nil,
            memberCount: nil,
            membership: nil,
            settings: nil
        )
    }

    private static func page(id: String, title: String) -> DocmostPage {
        DocmostPage(
            id: id,
            slugId: "\(id)-slug",
            title: title,
            content: nil,
            icon: nil,
            coverPhoto: nil,
            parentPageId: nil,
            creatorId: "user-1",
            spaceId: "space-1",
            workspaceId: "workspace-1",
            isLocked: nil,
            lastUpdatedById: nil,
            createdAt: nil,
            updatedAt: Date(timeIntervalSince1970: 0),
            deletedAt: nil,
            position: nil,
            hasChildren: false,
            permissions: nil,
            creator: nil,
            lastUpdatedBy: nil,
            contributors: nil,
            space: DocmostPageSpace(id: "space-1", name: "Jumpseat", slug: "jumpseat", logo: nil)
        )
    }

    private static func favorite(id: String, title: String) -> DocmostFavorite {
        DocmostFavorite(
            id: id,
            userId: "user-1",
            pageId: "page-1",
            spaceId: nil,
            templateId: nil,
            type: .page,
            workspaceId: "workspace-1",
            createdAt: Date(timeIntervalSince1970: 0),
            page: DocmostFavoritePage(
                id: "page-1",
                slugId: "launch-plan",
                title: title,
                icon: nil,
                spaceId: "space-1"
            ),
            space: nil,
            template: nil
        )
    }

    private static func favoriteWithoutPage(id: String) -> DocmostFavorite {
        DocmostFavorite(
            id: id,
            userId: "user-1",
            pageId: "page-2",
            spaceId: nil,
            templateId: nil,
            type: .page,
            workspaceId: "workspace-1",
            createdAt: Date(timeIntervalSince1970: 0),
            page: nil,
            space: nil,
            template: nil
        )
    }
}

@MainActor
private final class PageBrowserProviderSpy: PageBrowserProviding {
    struct Request: Equatable {
        let spaceId: String?
        let userId: String?
    }

    var currentPageBrowserUserID: String?
    var pageEditRevision = 0
    var recentsGate: RequestGate?
    var recentPages: [DocmostPage] = []
    var createdPages: [DocmostPage] = []
    var favorites: [DocmostFavorite] = []
    private(set) var recentRequests: [Request] = []
    private(set) var createdRequests: [Request] = []
    private(set) var favoriteRequests: [Request] = []

    func loadRecentPages(
        spaceId: String?,
        cursor: String?,
        limit: Int
    ) async throws -> PaginatedResponse<DocmostPage> {
        recentRequests.append(Request(spaceId: spaceId, userId: nil))
        let pages = recentPages
        await recentsGate?.pass()
        return Self.response(items: pages, limit: limit)
    }

    func loadCreatedByPages(
        userId: String?,
        spaceId: String?,
        cursor: String?,
        limit: Int
    ) async throws -> PaginatedResponse<DocmostPage> {
        createdRequests.append(Request(spaceId: spaceId, userId: userId))
        return Self.response(items: createdPages, limit: limit)
    }

    func loadFavorites(
        type: FavoriteType?,
        spaceId: String?,
        cursor: String?,
        limit: Int
    ) async throws -> PaginatedResponse<DocmostFavorite> {
        favoriteRequests.append(Request(spaceId: spaceId, userId: nil))
        return Self.response(items: favorites, limit: limit)
    }

    private static func response<Item: Decodable & Sendable>(
        items: [Item],
        limit: Int
    ) -> PaginatedResponse<Item> {
        PaginatedResponse(
            items: items,
            meta: PaginationMeta(
                limit: limit,
                hasNextPage: false,
                hasPrevPage: false,
                nextCursor: nil,
                prevCursor: nil
            )
        )
    }
}
