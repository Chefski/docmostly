import Foundation

/// Reloads a list that is sorted by edit time once editing pauses. A page saves on every typing pause, so reloading
/// on each save would keep fetching the same list.
@MainActor
final class EditingPauseReloader {
    typealias Wait = @MainActor () async throws -> Void

    private let waitForPause: Wait
    private var loadedEditRevision: Int?

    init(waitForPause: @escaping Wait = { try await Task.sleep(for: .seconds(2)) }) {
        self.waitForPause = waitForPause
    }

    /// Call when the list starts loading for any reason, because that load covers the edits made so far.
    func loadStarted(editRevision: Int) {
        loadedEditRevision = editRevision
    }

    /// Call from a task that restarts on every save.
    func reloadIfNeeded(
        editRevision: @MainActor () -> Int,
        reload: @MainActor () async -> Void
    ) async {
        guard hasUnseenEdits(editRevision()) else { return }
        do {
            try await waitForPause()
        } catch {
            return
        }
        guard Task.isCancelled == false, hasUnseenEdits(editRevision()) else { return }
        await reload()
    }

    /// Before the first load there is nothing to bring up to date.
    private func hasUnseenEdits(_ editRevision: Int) -> Bool {
        guard let loadedEditRevision else { return false }
        return loadedEditRevision != editRevision
    }
}
