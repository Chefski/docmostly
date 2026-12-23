import Foundation

extension PageTreeViewModel {
    func loadTrash(spaceId: String, appState: AppState) async {
        if trashSpaceID != spaceId {
            clearTrash()
            trashSpaceID = spaceId
        }
        isLoadingTrash = true
        trashErrorMessage = nil
        defer {
            if trashSpaceID == spaceId {
                isLoadingTrash = false
            }
        }

        do {
            let pages = try await appState.loadDeletedPages(spaceId: spaceId)
            guard trashSpaceID == spaceId else { return }
            trashPages = pages
        } catch is CancellationError {
            return
        } catch {
            guard trashSpaceID == spaceId else { return }
            trashErrorMessage = error.localizedDescription
        }
    }

    func restorePage(_ page: DocmostPage, appState: AppState) async {
        await changeTrash(of: page) {
            _ = try await appState.restorePage(pageId: page.id)
            applyPageChanges(from: appState)
        }
    }

    func permanentlyDeletePage(_ page: DocmostPage, appState: AppState) async {
        await changeTrash(of: page) {
            try await appState.deletePage(pageId: page.id, permanentlyDelete: true)
        }
    }

    func clearTrash() {
        trashSpaceID = nil
        trashPages = []
        trashErrorMessage = nil
        isLoadingTrash = false
    }

    private func changeTrash(of page: DocmostPage, _ change: () async throws -> Void) async {
        isPerformingAction = true
        trashErrorMessage = nil
        defer { isPerformingAction = false }

        do {
            try await change()
            trashPages.removeAll { $0.id == page.id }
        } catch is CancellationError {
            return
        } catch {
            guard trashSpaceID == nil || trashSpaceID == page.spaceId else { return }
            trashErrorMessage = error.localizedDescription
        }
    }
}
