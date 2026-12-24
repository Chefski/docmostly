import Foundation

extension AppState {
    func restoreIfNeeded() async {
        if let restoreTask {
            await restoreTask.value
            return
        }

        guard phase == .restoring else { return }

        let task = Task { [weak self] in
            guard let self else { return }
            await self.restore()
        }
        restoreTask = task
        await task.value
        restoreTask = nil
    }

    func restore() async {
        var restoredSession: StoredSession?
        do {
            guard serverURLString.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false else {
                phase = .needsServer
                return
            }

            let serverURL = try ServerURLValidator.normalizedURL(from: serverURLString)
            apiClient = makeAPIClient(baseURL: serverURL)
            serverURLString = serverURL.absoluteString

            // A session that was rejected or logged out is never adopted again, even when offline.
            if settingsStore.loadSessionInvalidated() {
                await invalidateSession()
                return
            }

            restoredSession = try await authService.restoreSession()
            if let restoredSession {
                apiClient = makeAPIClient(baseURL: restoredSession.serverBaseURL)
                serverURLString = restoredSession.serverBaseURL.absoluteString

                if let cachedUser = restoredSession.currentUser,
                   restoredSession.cookies.contains(where: { $0.isExpired == false }) {
                    await showCachedContent(for: cachedUser)
                    startSessionValidation()
                    return
                }
            }

            guard let sessionClient, let apiClient else {
                phase = .needsServer
                return
            }

            let user: CurrentUserResponse = try await sessionClient.send(.currentUser)
            startSession(for: user)
            phase = .authenticated
            // Refresh the stored user and any rotated cookies; a failure here must not block sign-in.
            await persistSession(for: apiClient, user: user)
            await loadSpaces()
        } catch {
            // A stored session that only failed to reach the server stays signed in on the offline cache.
            if Self.isConnectivityFailure(error),
               let cachedUser = restoredSession?.currentUser {
                // The server was just unreachable, so read the cache instead of repeating the failed request.
                await showCachedContent(for: cachedUser)
                isOffline = true
                return
            }

            if canUseOfflineCache(after: error) == false {
                // The server rejected the session (401/403), so it must not be re-adopted on a later offline launch.
                await invalidateSession()
            }
            phase = serverURLString.isEmpty ? .needsServer : .unauthenticated
        }
    }

    private func showCachedContent(for cachedUser: CurrentUserResponse) async {
        startSession(for: cachedUser, needsIdentityCheck: true)
        await loadCachedSpaces()
        phase = .authenticated
    }

    /// Checks the restored session with the server and refreshes the spaces while the cached content is on screen.
    private func startSessionValidation() {
        sessionValidationTask = Task { [weak self] in
            guard let self else { return }
            async let spacesLoad: Bool = loadSpaces()
            do {
                try await confirmIdentity()
                if let apiClient, let currentUser {
                    await persistSession(for: apiClient, user: currentUser)
                }
            } catch {
                // Signed out, or still usable offline. Requests repeat the check once the server answers.
            }
            _ = await spacesLoad
        }
    }

    /// Makes sure that the restored cookies belong to the account on screen, asking the server at most once.
    ///
    /// Until then `SessionAPIClient` sends no changes and holds back what it loads, because the cookies could belong
    /// to somebody else. Signs out if they do, or if the server no longer accepts them.
    func confirmIdentity() async throws {
        guard needsIdentityCheck else { return }

        let check = identityCheck ?? Task { try await checkIdentity() }
        identityCheck = check
        try await check.value
    }

    private func checkIdentity() async throws {
        guard let apiClient, let cachedUser = currentUser else { throw CancellationError() }
        let generation = sessionGeneration

        let user: CurrentUserResponse
        do {
            user = try await apiClient.send(.currentUser)
        } catch {
            guard generation == sessionGeneration else { throw CancellationError() }
            // The next request asks again.
            identityCheck = nil
            guard Self.isCancellation(error) == false else { throw CancellationError() }
            if case APIError.httpStatus(401...403, _) = error {
                await invalidateSession()
                throw CancellationError()
            }
            recordRequestFailure(error)
            throw error
        }

        guard generation == sessionGeneration else { throw CancellationError() }
        guard user.user.id == cachedUser.user.id else {
            await invalidateSession()
            throw CancellationError()
        }
        currentUser = user
        isOffline = false
        needsIdentityCheck = false
        identityCheck = nil
    }

    /// Whether `error` means the server could not be reached, as opposed to it answering badly or rejecting us.
    static func isConnectivityFailure(_ error: Error) -> Bool {
        if let urlError = error as? URLError {
            switch urlError.code {
            case .notConnectedToInternet, .networkConnectionLost, .timedOut, .cannotFindHost,
                 .cannotConnectToHost, .dnsLookupFailed, .internationalRoamingOff, .dataNotAllowed:
                return true
            default:
                return false
            }
        }
        if let apiError = error as? APIError, case .connectionFailed = apiError {
            return true
        }
        return false
    }
}
