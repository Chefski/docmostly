import Foundation
import SwiftData
@testable import docmostly

/// An app state wired to an in-memory store, isolated settings, and a scripted server.
@MainActor
final class SessionTestHarness {
    static let baseURL = URL(string: "https://docs.example.com") ?? URL.temporaryDirectory

    let appState: AppState
    let loader: ScriptedHTTPDataLoader
    let sessionStore: GatedSessionStore
    let cookieJar = SessionCookieJar()
    let container = DocmostlyModelContainer.make(isStoredInMemoryOnly: true)

    init(handler: @escaping ScriptedHTTPDataLoader.Handler) {
        let suiteName = "Docmostly.SessionTestHarness.\(UUID().uuidString)"
        let userDefaults = UserDefaults(suiteName: suiteName) ?? .standard
        userDefaults.removePersistentDomain(forName: suiteName)
        let settingsStore = LocalSettingsStore(userDefaults: userDefaults)
        settingsStore.saveServerURLString(Self.baseURL.absoluteString)

        loader = ScriptedHTTPDataLoader(handler: handler)
        sessionStore = GatedSessionStore()
        appState = AppState(
            settingsStore: settingsStore,
            authService: AuthService(sessionStore: sessionStore, cookieJar: cookieJar),
            cookieJar: cookieJar,
            httpLoader: loader
        )
        appState.configure(modelContext: ModelContext(container), modelContainer: container)
    }

    func scope(userID: String = "user-1") -> CacheScope {
        CacheScope(serverBaseURL: Self.baseURL, userID: userID)
    }

    /// Puts the app in the state it has after `userID` signed in.
    func signIn(userID: String = "user-1") async throws {
        let session = try storedSession(userID: userID)
        try await sessionStore.save(session)
        await cookieJar.replaceAll(session.cookies)
        appState.apiClient = appState.makeAPIClient(baseURL: Self.baseURL)
        appState.startSession(for: try user(userID))
        appState.phase = .authenticated
        await appState.refreshOfflineMutationCount()
    }

    func storedSession(userID: String = "user-1", expiresAt: Date? = nil) throws -> StoredSession {
        StoredSession(
            serverBaseURL: Self.baseURL,
            cookies: [
                StoredHTTPCookie(
                    name: "authToken",
                    value: "\(userID)-token",
                    domain: "docs.example.com",
                    path: "/",
                    expiresAt: expiresAt,
                    isSecure: true,
                    isHTTPOnly: true
                )
            ],
            currentUser: try user(userID)
        )
    }

    func user(_ id: String) throws -> CurrentUserResponse {
        try DocmostJSONDecoder.make()
            .decode(APIEnvelope<CurrentUserResponse>.self, from: ScriptedHTTPResponse.user(id).data)
            .data
    }

    func pages(_ ids: [String], spaceID: String = "space-1") throws -> [DocmostPage] {
        let items = ids.map { ScriptedHTTPResponse.page($0, spaceID: spaceID) }
        return try DocmostJSONDecoder.make()
            .decode(APIEnvelope<PaginatedResponse<DocmostPage>>.self, from: ScriptedHTTPResponse.list(items).data)
            .data.items
    }

    func cacheSpaces(_ ids: [String], userID: String = "user-1") throws {
        let items = ids.map(ScriptedHTTPResponse.space)
        let spaces = try DocmostJSONDecoder.make()
            .decode(APIEnvelope<PaginatedResponse<DocmostSpace>>.self, from: ScriptedHTTPResponse.list(items).data)
            .data.items
        try CacheRepository(context: ModelContext(container)).saveSpaces(spaces, scope: scope(userID: userID))
    }

    /// Reads through a new context, so it sees exactly what was written to the store.
    var storedCache: CacheRepository {
        CacheRepository(context: ModelContext(container))
    }

    func pendingChanges(userID: String = "user-1") async throws -> [OfflineMutationPayload] {
        try await OfflineMutationQueueRepository(modelContainer: container)
            .pending(scope: scope(userID: userID), limit: nil)
            .map(\.payload)
    }
}

/// An in-memory session store whose writes can be held open.
actor GatedSessionStore: SessionStore {
    private var session: StoredSession?
    private var saveGate: RequestGate?
    private var clearGate: RequestGate?
    private(set) var clearCount = 0

    func holdSaves(at gate: RequestGate) {
        saveGate = gate
    }

    func holdClears(at gate: RequestGate) {
        clearGate = gate
    }

    func save(_ session: StoredSession) async throws {
        await saveGate?.pass()
        self.session = session
    }

    func load() async throws -> StoredSession? {
        session
    }

    func clear() async throws {
        clearCount += 1
        await clearGate?.pass()
        session = nil
    }
}
