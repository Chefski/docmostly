import Foundation
import Observation

@MainActor
@Observable
final class PageBrowserViewModel {
    nonisolated static let defaultPageLimit = 50

    private struct Source: Equatable {
        let spaceID: String?
        let scope: PageBrowserScope
    }

    var selectedScope: PageBrowserScope = .recentlyUpdated
    private(set) var items: [PageBrowserItem] = []
    var isLoading = false
    var errorMessage: String?
    /// Whether a load has started, so an empty list is known to be more than the initial state.
    private(set) var hasStartedLoading = false
    @ObservationIgnored private var activeLoadID = UUID()
    /// Where `items` come from.
    @ObservationIgnored private var itemsSource: Source?
    @ObservationIgnored private let editReloader: EditingPauseReloader

    init(editReloader: EditingPauseReloader = EditingPauseReloader()) {
        self.editReloader = editReloader
    }

    func load(
        space: DocmostSpace,
        provider: any PageBrowserProviding,
        limit: Int = PageBrowserViewModel.defaultPageLimit
    ) async {
        await load(
            spaceID: space.id,
            spaceNamesByID: [space.id: space.name],
            provider: provider,
            limit: limit
        )
    }

    func load(
        spaces: [DocmostSpace],
        provider: any PageBrowserProviding,
        limit: Int = PageBrowserViewModel.defaultPageLimit
    ) async {
        await load(
            spaceID: nil,
            spaceNamesByID: Dictionary(
                spaces.map { ($0.id, $0.name) },
                uniquingKeysWith: { existingName, _ in existingName }
            ),
            provider: provider,
            limit: limit
        )
    }

    /// Calls `reload` once editing pauses if a page was saved since the last load.
    func reloadAfterEdits(provider: any PageBrowserProviding, reload: @MainActor () async -> Void) async {
        await editReloader.reloadIfNeeded(editRevision: { provider.pageEditRevision }, reload: reload)
    }

    private func load(
        spaceID: String?,
        spaceNamesByID: [String: String],
        provider: any PageBrowserProviding,
        limit: Int
    ) async {
        let requestedScope = selectedScope
        let loadID = UUID()
        activeLoadID = loadID
        editReloader.loadStarted(editRevision: provider.pageEditRevision)
        let source = Source(spaceID: spaceID, scope: requestedScope)
        if itemsSource != source {
            itemsSource = source
            items = []
        }
        hasStartedLoading = true
        isLoading = true
        errorMessage = nil
        defer {
            if activeLoadID == loadID {
                isLoading = false
            }
        }

        do {
            let loadedItems: [PageBrowserItem]
            switch requestedScope {
            case .recentlyUpdated:
                let response = try await provider.loadRecentPages(
                    spaceId: spaceID,
                    cursor: nil,
                    limit: limit
                )
                loadedItems = response.items.map {
                    PageBrowserItem(
                        page: $0,
                        fallbackSpaceName: spaceNamesByID[$0.spaceId] ?? "Unknown Space"
                    )
                }
            case .favorites:
                let response = try await provider.loadFavorites(
                    type: .page,
                    spaceId: spaceID,
                    cursor: nil,
                    limit: limit
                )
                loadedItems = response.items.compactMap {
                    PageBrowserItem(
                        favorite: $0,
                        fallbackSpaceName: $0.page.flatMap { spaceNamesByID[$0.spaceId] } ?? "Unknown Space"
                    )
                }
            case .createdByMe:
                let response = try await provider.loadCreatedByPages(
                    userId: provider.currentPageBrowserUserID,
                    spaceId: spaceID,
                    cursor: nil,
                    limit: limit
                )
                loadedItems = response.items.map {
                    PageBrowserItem(
                        page: $0,
                        fallbackSpaceName: spaceNamesByID[$0.spaceId] ?? "Unknown Space"
                    )
                }
            }

            guard activeLoadID == loadID, selectedScope == requestedScope, Task.isCancelled == false else { return }
            items = loadedItems
        } catch is CancellationError {
            return
        } catch {
            guard activeLoadID == loadID, selectedScope == requestedScope, Task.isCancelled == false else { return }
            errorMessage = error.localizedDescription
        }
    }
}
