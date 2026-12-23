import Foundation
import Observation

@MainActor
@Observable
final class RecentPagesViewModel {
    var pages: [DocmostPage] = []
    var isLoading = false
    var errorMessage: String?
    @ObservationIgnored private let editReloader = EditingPauseReloader()

    func reloadAfterEdits(appState: AppState) async {
        await editReloader.reloadIfNeeded(editRevision: { appState.pageEditRevision }, reload: {
            await load(appState: appState)
        })
    }

    func load(appState: AppState) async {
        editReloader.loadStarted(editRevision: appState.pageEditRevision)
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            let response = try await appState.loadRecentPages(limit: 30)
            pages = response.items
        } catch is CancellationError {
            return
        } catch {
            errorMessage = error.localizedDescription
            pages = await appState.recentCachedPages(limit: 30)
        }
    }
}
