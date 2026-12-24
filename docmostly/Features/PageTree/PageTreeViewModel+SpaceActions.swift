import Foundation

extension PageTreeViewModel {
    func loadSpaceActionState(spaceId: String, appState: AppState) async {
        showSpaceActions(of: spaceId)
        spaceActionLoadID &+= 1
        let loadID = spaceActionLoadID
        isLoadingSpaceActions = true
        spaceActionErrorMessage = nil
        defer {
            if loadID == spaceActionLoadID {
                isLoadingSpaceActions = false
            }
        }

        async let favoriteIDsOutcome = captureLoad {
            try await appState.loadFavoriteIds(type: .space)
        }
        async let watchStatusOutcome = captureLoad {
            try await appState.loadSpaceWatchStatus(spaceId: spaceId)
        }

        let favorites = await favoriteIDsOutcome
        let watchStatus = await watchStatusOutcome
        guard loadID == spaceActionLoadID else { return }

        if let favoriteIDs = favorites.value {
            isFavoriteSpace = favoriteIDs.contains(spaceId)
        }
        if let status = watchStatus.value {
            isWatchingSpace = status.watching
        }
        spaceActionErrorMessage = favorites.errorMessage ?? watchStatus.errorMessage
    }

    func toggleSpaceFavorite(spaceId: String, appState: AppState) async {
        showSpaceActions(of: spaceId)
        guard isTogglingSpaceFavorite == false else { return }

        isTogglingSpaceFavorite = true
        spaceActionErrorMessage = nil
        let wasFavorite = isFavoriteSpace
        isFavoriteSpace.toggle()
        defer {
            if spaceActionSpaceID == spaceId {
                isTogglingSpaceFavorite = false
            }
        }

        do {
            if wasFavorite {
                try await appState.removeFavorite(type: .space, spaceId: spaceId)
            } else {
                try await appState.addFavorite(type: .space, spaceId: spaceId)
            }
        } catch {
            guard spaceActionSpaceID == spaceId else { return }
            isFavoriteSpace = wasFavorite
            spaceActionErrorMessage = error.localizedDescription
        }
    }

    func toggleSpaceWatch(spaceId: String, appState: AppState) async {
        showSpaceActions(of: spaceId)
        guard isTogglingSpaceWatch == false else { return }

        isTogglingSpaceWatch = true
        spaceActionErrorMessage = nil
        defer {
            if spaceActionSpaceID == spaceId {
                isTogglingSpaceWatch = false
            }
        }

        do {
            let response = if isWatchingSpace == true {
                try await appState.unwatchSpace(spaceId: spaceId)
            } else {
                try await appState.watchSpace(spaceId: spaceId)
            }
            guard spaceActionSpaceID == spaceId else { return }
            isWatchingSpace = response.watching
        } catch {
            guard spaceActionSpaceID == spaceId else { return }
            spaceActionErrorMessage = error.localizedDescription
        }
    }

    /// Forgets the previous space's state, so nothing is shown or toggled based on it.
    private func showSpaceActions(of spaceID: String) {
        guard spaceActionSpaceID != spaceID else { return }

        spaceActionSpaceID = spaceID
        spaceActionLoadID &+= 1
        isLoadingSpaceActions = false
        isFavoriteSpace = false
        isWatchingSpace = nil
        isTogglingSpaceFavorite = false
        isTogglingSpaceWatch = false
        spaceActionErrorMessage = nil
    }

    private func captureLoad<Value: Sendable>(
        _ operation: () async throws -> Value
    ) async -> PageTreeLoadOutcome<Value> {
        do {
            return PageTreeLoadOutcome(value: try await operation(), errorMessage: nil)
        } catch is CancellationError {
            return PageTreeLoadOutcome(value: nil, errorMessage: nil)
        } catch {
            return PageTreeLoadOutcome(value: nil, errorMessage: error.localizedDescription)
        }
    }
}

private struct PageTreeLoadOutcome<Value: Sendable>: Sendable {
    let value: Value?
    let errorMessage: String?
}
