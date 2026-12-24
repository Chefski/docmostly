import Foundation
import Observation

@MainActor
@Observable
final class FavoritesViewModel {
    private static let pageSize = 30

    private var pages = CursorPageAccumulator<DocmostFavorite>()
    @ObservationIgnored private var loadRequestID: UUID?
    @ObservationIgnored private var paginationGeneration: UInt = 0
    /// The value of `AppState.favoriteRevision` that the list matches.
    @ObservationIgnored private var shownRevision: Int?
    @ObservationIgnored private var revisionOfOwnRemoval: Int?
    var isLoading = false
    var isLoadingNextPage = false
    var mutatingFavoriteIDs: Set<String> = []
    var errorMessage: String?
    var nextPageErrorMessage: String?

    var favorites: [DocmostFavorite] {
        pages.items
    }

    var hasNextPage: Bool {
        pages.hasNextPage
    }

    var sections: [FavoriteSectionGroup] {
        FavoriteType.displayOrder.compactMap { type in
            var sectionFavorites = favorites.filter { $0.type == type }
            if type == .space {
                sectionFavorites.sort { lhs, rhs in
                    lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
                }
            }
            guard sectionFavorites.isEmpty == false else { return nil }
            return FavoriteSectionGroup(type: type, favorites: sectionFavorites)
        }
    }

    /// Loads the list when it appears or when favorites change. The list already shows its own removals, and loading
    /// again would drop every page after the first.
    func loadUnlessChangedHere(appState: AppState) async {
        let isOwnRemoval = revisionOfOwnRemoval == appState.favoriteRevision
        revisionOfOwnRemoval = nil
        guard isOwnRemoval == false else { return }
        await load(appState: appState)
    }

    func load(appState: AppState) async {
        let revision = appState.favoriteRevision
        let didLoad = await load {
            try await appState.loadFavorites(limit: Self.pageSize)
        }
        if didLoad {
            shownRevision = revision
        }
    }

    /// Returns whether the list now shows the loaded page.
    @discardableResult
    func load(
        operation: () async throws -> PaginatedResponse<DocmostFavorite>
    ) async -> Bool {
        let requestID = UUID()
        paginationGeneration &+= 1
        isLoadingNextPage = false
        loadRequestID = requestID
        isLoading = true
        errorMessage = nil
        nextPageErrorMessage = nil
        defer {
            if loadRequestID == requestID {
                isLoading = false
            }
        }

        do {
            let response = try await operation()
            guard loadRequestID == requestID, Task.isCancelled == false else { return false }
            applyInitialPage(response)
            return true
        } catch {
            guard loadRequestID == requestID, Task.isCancelled == false else { return false }
            guard Self.isCancelledLoadError(error) == false else { return false }
            errorMessage = error.localizedDescription
            return false
        }
    }

    func loadNextPage(appState: AppState) async {
        await loadNextPage {
            try await appState.loadFavorites(cursor: $0, limit: Self.pageSize)
        }
    }

    func loadNextPage(
        operation: (String) async throws -> PaginatedResponse<DocmostFavorite>
    ) async {
        guard isLoading == false, isLoadingNextPage == false, let cursor = pages.nextCursor else { return }
        let generation = paginationGeneration
        isLoadingNextPage = true
        nextPageErrorMessage = nil
        defer {
            if paginationGeneration == generation {
                isLoadingNextPage = false
            }
        }

        do {
            let response = try await operation(cursor)
            guard paginationGeneration == generation, Task.isCancelled == false else { return }
            applyNextPage(response, requestedCursor: cursor)
        } catch {
            guard paginationGeneration == generation, Task.isCancelled == false else { return }
            guard Self.isCancelledLoadError(error) == false else { return }
            nextPageErrorMessage = error.localizedDescription
        }
    }

    func remove(_ favorite: DocmostFavorite, appState: AppState) async {
        let wasLoading = isLoading
        let generation = paginationGeneration
        await remove(favorite) {
            try await appState.removeFavorite(
                type: favorite.type,
                pageId: favorite.pageId,
                spaceId: favorite.spaceId,
                templateId: favorite.templateId
            )
            // A load that overlapped the removal may have brought the favorite back, and another change to the
            // favorites is not shown yet. Both still need the reload.
            guard wasLoading == false,
                  paginationGeneration == generation,
                  shownRevision == appState.favoriteRevision - 1 else { return }
            shownRevision = appState.favoriteRevision
            revisionOfOwnRemoval = appState.favoriteRevision
        }
    }

    func applyInitialPage(_ response: PaginatedResponse<DocmostFavorite>) {
        pages.replace(with: response)
    }

    func applyNextPage(
        _ response: PaginatedResponse<DocmostFavorite>,
        requestedCursor: String
    ) {
        pages.append(response, requestedCursor: requestedCursor)
    }

    func remove(
        _ favorite: DocmostFavorite,
        operation: () async throws -> Void
    ) async {
        guard mutatingFavoriteIDs.insert(favorite.id).inserted else { return }
        guard let removal = pages.remove(id: favorite.id) else {
            mutatingFavoriteIDs.remove(favorite.id)
            return
        }

        errorMessage = nil
        defer { mutatingFavoriteIDs.remove(favorite.id) }

        do {
            try await operation()
        } catch {
            pages.restore(removal.item, at: removal.index)
            guard Self.isCancelledLoadError(error) == false else { return }
            errorMessage = error.localizedDescription
        }
    }

    static func isCancelledLoadError(_ error: any Error) -> Bool {
        if error is CancellationError {
            return true
        }

        let nsError = error as NSError
        return nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled
    }
}

nonisolated struct FavoriteSectionGroup: Identifiable, Sendable {
    let type: FavoriteType
    let favorites: [DocmostFavorite]

    var id: FavoriteType { type }
}

nonisolated extension FavoriteType {
    static let displayOrder: [FavoriteType] = [.space, .page, .template]

    var sectionTitle: String {
        switch self {
        case .space:
            "Favorite Spaces"
        case .page:
            "Favorite Pages"
        case .template:
            "Favorite Templates"
        }
    }
}
