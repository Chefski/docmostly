import Foundation

extension AppState {
    func validateAndSaveServerURL(_ value: String) async throws {
        let url = try ServerURLValidator.normalizedURL(from: value)
        let client = makeAPIClient(baseURL: url)
        let generation = sessionGeneration
        _ = try await client.send(.workspacePublic, as: PublicWorkspace.self)
        guard generation == sessionGeneration else { throw CancellationError() }

        endSession()
        serverURLString = url.absoluteString
        settingsStore.saveServerURLString(serverURLString)
        savedServerURLStrings = settingsStore.loadSavedServerURLStrings()
        apiClient = client
    }

    /// Signs in, one attempt at a time. On the Mac two windows can both show the login screen, and attempts that
    /// overlap would share their cookies and erase each other's session.
    func login(email: String, password: String) async throws {
        guard let client = apiClient else {
            throw ServerURLValidationError.empty
        }

        // The password is for this server. While this attempt waits, another window can choose a different one.
        let generation = sessionGeneration
        while let loginTask {
            _ = await loginTask.result
        }
        guard generation == sessionGeneration, currentUser == nil else { throw CancellationError() }

        let task = Task {
            // Cleared before the task ends, so an attempt that waits for it never finds it finished but still here.
            defer { loginTask = nil }
            try await performLogin(email: email, password: password, client: client, generation: generation)
        }
        loginTask = task
        try await task.value
    }

    private func performLogin(
        email: String,
        password: String,
        client: DocmostAPIClient,
        generation: Int
    ) async throws {
        // Finish removing the previous account's credentials, so that cannot erase the new ones.
        await credentialWork?.value
        guard generation == sessionGeneration else { throw CancellationError() }
        let response = try await authService.login(
            credentials: AuthCredentials(email: email, password: password),
            client: client
        )
        guard generation == sessionGeneration else {
            await clearCredentials()
            throw CancellationError()
        }
        settingsStore.saveSessionInvalidated(false)
        startSession(for: response)
        phase = .authenticated
        isOffline = false
        await loadSpaces()
    }

    func logout() async {
        // Mark first so a failed Keychain clear can never be resurrected by the offline restore fallback.
        settingsStore.saveSessionInvalidated(true)
        let client = apiClient
        let host = client?.baseURL.host() ?? URL(string: serverURLString)?.host()
        endSession()

        let credentials = await clearCredentials()
        if credentials.isCleared == false {
            logoutErrorMessage = "Signed out, but the saved session couldn't be removed. Sign in and log out again."
        }
        if let host {
            await CookieBridge.removeWebKitCookies(forHost: host)
        }
        if let client {
            await authService.revokeSession(cookies: credentials.cookies, client: client)
        }
    }

    /// Signs out after the server rejected the session, so it is not adopted again on a later launch.
    func invalidateSession() async {
        settingsStore.saveSessionInvalidated(true)
        endSession()
        await clearCredentials()
    }

    /// Saves the session to the Keychain unless it ends first.
    func persistSession(for client: DocmostAPIClient, user: CurrentUserResponse) async {
        let generation = sessionGeneration
        await performCredentialWork {
            guard generation == self.sessionGeneration else { return }
            try? await self.authService.persistSession(for: client, currentUser: user)
        }
    }

    /// Removes the stored credentials and returns the cookies they held. The invalidation marker is only dropped
    /// once that succeeded, so otherwise the next launch retries the removal instead of restoring the session.
    @discardableResult
    func clearCredentials() async -> (cookies: [StoredHTTPCookie], isCleared: Bool) {
        await performCredentialWork {
            let cookies = await self.cookieJar.allCookies()
            do {
                try await self.authService.clearSession()
                self.settingsStore.saveSessionInvalidated(false)
                return (cookies, true)
            } catch {
                return (cookies, false)
            }
        }
    }

    /// Runs credential changes one at a time in the order they were requested, so a save that is still being
    /// written can never land after the logout that followed it.
    private func performCredentialWork<Value: Sendable>(
        _ work: @escaping @MainActor () async -> Value
    ) async -> Value {
        let previousWork = credentialWork
        let task = Task {
            await previousWork?.value
            return await work()
        }
        credentialWork = Task { _ = await task.value }
        return await task.value
    }

    func makeAPIClient(baseURL: URL) -> DocmostAPIClient {
        DocmostAPIClient(baseURL: baseURL, loader: httpLoader, cookieJar: cookieJar)
    }

    /// API access bound to the session that is current now, or nil before a server is chosen.
    var sessionClient: SessionAPIClient? {
        apiClient.map { SessionAPIClient(appState: self, client: $0) }
    }

    nonisolated static func isCancellation(_ error: any Error) -> Bool {
        error is CancellationError || (error as? URLError)?.code == .cancelled
    }

    /// Records why a request failed. Only an unreachable server means the app is offline.
    func recordRequestFailure(_ error: any Error) {
        guard Self.isCancellation(error) == false else { return }
        if Self.isConnectivityFailure(error) {
            isOffline = true
        }
        statusMessage = error.localizedDescription
    }

    /// Records a failed read and rethrows it when cached content must not stand in for the answer.
    func prepareCacheFallback(after error: any Error) throws {
        guard Self.isCancellation(error) == false else { throw error }
        recordRequestFailure(error)
        guard canUseOfflineCache(after: error) else { throw error }
    }
}
