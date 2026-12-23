import Foundation

actor AuthService {
    private let sessionStore: any SessionStore
    private let cookieJar: SessionCookieJar

    init(
        sessionStore: any SessionStore = KeychainSessionStore(),
        cookieJar: SessionCookieJar = SessionCookieJar()
    ) {
        self.sessionStore = sessionStore
        self.cookieJar = cookieJar
    }

    func restoreSession() async throws -> StoredSession? {
        let session = try await sessionStore.load()
        if let session {
            await cookieJar.replaceAll(session.cookies)
        } else {
            await cookieJar.clear()
        }
        return session
    }

    func persistSession(for client: DocmostAPIClient, currentUser: CurrentUserResponse?) async throws {
        let cookies = await cookieJar.allCookies()
        try await sessionStore.save(StoredSession(
            serverBaseURL: client.baseURL,
            cookies: cookies,
            currentUser: currentUser
        ))
    }

    func login(credentials: AuthCredentials, client: DocmostAPIClient) async throws -> CurrentUserResponse {
        try await client.sendVoid(.login(email: credentials.email, password: credentials.password))
        let currentUser: CurrentUserResponse = try await client.send(.currentUser)
        try await persistSession(for: client, currentUser: currentUser)
        return currentUser
    }

    /// Removes the session from this device.
    func clearSession() async throws {
        await cookieJar.clear()
        try await sessionStore.clear()
    }

    /// Tells the server to end a session this device has already forgotten. `cookies` are the ones it used.
    func revokeSession(cookies: [StoredHTTPCookie], client: DocmostAPIClient) async {
        guard cookies.isEmpty == false else { return }
        try? await client.using(cookies: cookies).sendVoid(.logout)
    }
}
