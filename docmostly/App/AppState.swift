import Foundation
import Observation
import SwiftData

@MainActor
@Observable
// swiftlint:disable:next type_body_length
final class AppState {
    var phase: AppPhase = .restoring
    var serverURLString: String
    var currentUser: CurrentUserResponse?
    var spaces: [DocmostSpace] = []
    var selectedSidebarDestination: SidebarDestination? {
        didSet {
            if selectedSidebarDestination != nil {
                isBrowsingSpaces = false
            }
        }
    }
    /// Whether the reader went back to the list of spaces, so that reloading the spaces does not open one again.
    @ObservationIgnored var isBrowsingSpaces = false
    var selectedSpaceID: String?
    /// The page opened from a list. Opening another one leaves the subpages opened from it.
    var selectedPageID: String? {
        didSet {
            if subpagePath.isEmpty == false {
                subpagePath = []
            }
        }
    }
    /// Pages opened from links inside the selected page, in the order they were opened.
    var subpagePath: [PageOpenTarget] = []
    var selectedCommentID: String?
    var favoriteRevision = 0
    private(set) var pageDiscoveryRevision = 0
    var savedServerURLStrings: [String]
    var isOffline = false
    var statusMessage: String?
    /// Set when logout could not remove the persisted session; shown once on the login screen.
    var logoutErrorMessage: String?
    var pendingOfflineMutationCount = 0

    @ObservationIgnored let settingsStore: LocalSettingsStore
    @ObservationIgnored let authService: AuthService
    @ObservationIgnored let cookieJar: SessionCookieJar
    @ObservationIgnored let httpLoader: any HTTPDataLoading
    @ObservationIgnored let crdtDocumentEngineFactory: (any NativeEditorCRDTDocumentEngineFactory)?
    @ObservationIgnored let offlineCRDTSynchronizer: any NativeEditorOfflineCRDTSynchronizing
    @ObservationIgnored var documentSessionRegistry: DocumentSessionRegistry?
    @ObservationIgnored let editorImageCache = NativeEditorImageCache()
    @ObservationIgnored var cacheRepository: CacheRepository?
    @ObservationIgnored var cacheReader: CacheReadRepository?
    @ObservationIgnored var cacheWriter: CacheWriteRepository?
    @ObservationIgnored var offlineQueue: OfflineMutationQueue?
    @ObservationIgnored var offlineQueueRepository: OfflineMutationQueueRepository?
    @ObservationIgnored var cacheScope: CacheScope?
    @ObservationIgnored var apiClient: DocmostAPIClient?
    /// Identifies the signed-in session. It changes on every sign-in, sign-out, and server change, so work that
    /// started in an earlier session can tell that its result no longer belongs to the current account.
    @ObservationIgnored private(set) var sessionGeneration = 0
    @ObservationIgnored var restoreTask: Task<Void, Never>?
    @ObservationIgnored var sessionValidationTask: Task<Void, Never>?
    @ObservationIgnored var credentialWork: Task<Void, Never>?
    @ObservationIgnored private var spacesLoadTask: Task<Bool, Never>?
    @ObservationIgnored private var pendingCacheWrites: [CacheWriteOperation] = []
    @ObservationIgnored private var activeCacheWrites: [CacheWriteOperation] = []
    @ObservationIgnored private var cacheWriteTask: Task<Void, Never>?
    @ObservationIgnored var offlineReplayTask: Task<Void, Never>?
    @ObservationIgnored var pageCommentsByID: [String: [DocmostComment]] = [:]
    @ObservationIgnored var pageLabelsByID: [String: [DocmostLabel]] = [:]
    @ObservationIgnored var favoriteIDsByType: [FavoriteType: Set<String>] = [:]
    @ObservationIgnored var pageWatchStatusByID: [String: Bool] = [:]
    @ObservationIgnored var spaceWatchStatusByID: [String: Bool] = [:]

    init(
        settingsStore: LocalSettingsStore? = nil,
        authService: AuthService? = nil,
        cookieJar: SessionCookieJar = SessionCookieJar(),
        httpLoader: any HTTPDataLoading = DocmostURLSessionFactory.makeAPIURLSession(),
        crdtDocumentEngineFactory: (any NativeEditorCRDTDocumentEngineFactory)? = nil,
        documentSessionRegistry: DocumentSessionRegistry? = nil,
        offlineCRDTSynchronizer: any NativeEditorOfflineCRDTSynchronizing = NativeEditorOfflineCRDTSynchronizer(),
        apiClient: DocmostAPIClient? = nil
    ) {
        self.settingsStore = settingsStore ?? LocalSettingsStore()
        self.cookieJar = cookieJar
        self.httpLoader = httpLoader
        self.authService = authService ?? AuthService(cookieJar: cookieJar)
        self.crdtDocumentEngineFactory = crdtDocumentEngineFactory
        self.documentSessionRegistry = documentSessionRegistry
        self.offlineCRDTSynchronizer = offlineCRDTSynchronizer
        self.apiClient = apiClient
        serverURLString = self.settingsStore.loadServerURLString()
        savedServerURLStrings = self.settingsStore.loadSavedServerURLStrings()
    }

    static func production(crdtRuntimeBundle: Bundle = .main) -> AppState {
        AppState(
            crdtDocumentEngineFactory: NativeEditorJSCRDTEngineFactory.lazyBundled(in: crdtRuntimeBundle)
        )
    }

    func configure(modelContext: ModelContext, modelContainer: ModelContainer? = nil) {
        if cacheRepository == nil {
            cacheRepository = CacheRepository(context: modelContext)
        }
        if cacheReader == nil, let modelContainer {
            cacheReader = CacheReadRepository(modelContainer: modelContainer)
        }
        if cacheWriter == nil, let modelContainer {
            cacheWriter = CacheWriteRepository(modelContainer: modelContainer)
        }
        if offlineQueue == nil {
            offlineQueue = OfflineMutationQueue(context: modelContext)
        }
        if offlineQueueRepository == nil, let modelContainer {
            offlineQueueRepository = OfflineMutationQueueRepository(modelContainer: modelContainer)
        }
        if documentSessionRegistry == nil,
           let modelContainer,
           let crdtDocumentEngineFactory {
            documentSessionRegistry = DocumentSessionRegistry(
                localPeer: DocumentLocalPersistencePeer(modelContainer: modelContainer),
                engineFactory: crdtDocumentEngineFactory
            )
        }
    }

    #if DEBUG
    func configurePreviewCacheScope(_ scope: CacheScope) {
        cacheScope = scope
    }
    #endif

    func scheduleCacheWrite(_ operation: CacheWriteOperation) {
        pendingCacheWrites.append(operation)
        cacheWriteTask?.cancel()
        cacheWriteTask = Task(priority: .utility) { [weak self] in
            guard let self else { return }

            do {
                try await Task.sleep(for: .milliseconds(750))
            } catch {
                return
            }

            await self.flushScheduledCacheWrites()
        }
    }

    func markPageDiscoveryChanged() {
        pageDiscoveryRevision &+= 1
    }

    func flushScheduledCacheWrites() async {
        let operations = pendingCacheWrites
        pendingCacheWrites.removeAll(keepingCapacity: true)
        cacheWriteTask = nil

        guard let cacheWriter else {
            flushScheduledCacheWritesOnMainActor(operations)
            return
        }

        activeCacheWrites = operations
        defer { activeCacheWrites = [] }
        do {
            try await cacheWriter.perform(operations)
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    /// The newest loaded or saved document for a page whose cache row has not been written yet.
    private func documentAwaitingCacheWrite(pageId: String, scope: CacheScope) -> ProseMirrorDocument? {
        for operation in (activeCacheWrites + pendingCacheWrites).reversed() {
            if case .saveEditablePage(let page, scope: scope) = operation, page.id == pageId {
                return page.content
            }
        }
        return nil
    }

    private func flushScheduledCacheWritesOnMainActor(_ operations: [CacheWriteOperation]) {
        guard let cacheRepository else { return }

        for operation in operations {
            do {
                try operation.perform(using: cacheRepository)
            } catch {
                statusMessage = error.localizedDescription
            }
        }
    }

    private func cancelScheduledCacheWrites() {
        cacheWriteTask?.cancel()
        cacheWriteTask = nil
        pendingCacheWrites.removeAll(keepingCapacity: true)
    }

    func startSession(for user: CurrentUserResponse) {
        sessionGeneration &+= 1
        editorImageCache.removeAll()
        currentUser = user
        updateCacheScope()
    }

    /// Forgets the signed-in account. This never suspends, so no other work can see a half-ended session.
    /// Queued offline changes stay in the store for the account's next sign-in.
    func endSession() {
        sessionGeneration &+= 1
        sessionValidationTask?.cancel()
        sessionValidationTask = nil
        spacesLoadTask?.cancel()
        spacesLoadTask = nil
        cancelScheduledCacheWrites()
        cancelOfflineReplay()
        documentSessionRegistry?.removeAll()
        editorImageCache.removeAll()
        currentUser = nil
        cacheScope = nil
        pendingOfflineMutationCount = 0
        clearOfflineProjections()
        spaces = []
        resetNavigationSelection()
        isOffline = false
        phase = .unauthenticated
    }

    @discardableResult func loadSpaces() async -> Bool {
        if let spacesLoadTask {
            return await spacesLoadTask.value
        }

        let generation = sessionGeneration
        let sessionClient = sessionClient
        let task = Task { [weak self] in
            guard let self else { return false }
            return await self.performLoadSpaces(using: sessionClient)
        }
        spacesLoadTask = task
        let loadedFromServer = await task.value
        if generation == sessionGeneration {
            spacesLoadTask = nil
        }
        return loadedFromServer
    }

    private func performLoadSpaces(using apiClient: SessionAPIClient?) async -> Bool {
        guard let apiClient else {
            await loadCachedSpaces()
            return false
        }

        do {
            let loadedSpaces: [DocmostSpace] = try await apiClient.sendAllPages { .spaces(cursor: $0) }
            spaces = loadedSpaces
            selectDefaultSpaceIfNeeded()
            isOffline = false
            if let cacheScope {
                scheduleCacheWrite(.saveSpaces(loadedSpaces, cacheScope))
            }
            await refreshOfflineMutationCount()
            if apiClient.isCurrent {
                scheduleOfflineQueueReconciliation()
            }
            return true
        } catch {
            guard apiClient.isCurrent, Self.isCancellation(error) == false else { return false }
            recordRequestFailure(error)
            guard canUseOfflineCache(after: error) else {
                spaces = []
                return false
            }
            await loadCachedSpaces()
            return false
        }
    }

    func loadSidebarPages(spaceId: String, pageId: String? = nil) async throws -> [DocmostPage] {
        guard let apiClient = sessionClient else {
            return try await loadCachedSidebarPages(spaceId: spaceId, pageId: pageId)
        }

        do {
            let pages: [DocmostPage] = try await apiClient.sendAllPages {
                .sidebarPages(spaceId: pageId == nil ? spaceId : nil, pageId: pageId, cursor: $0)
            }
            isOffline = false
            if let cacheScope {
                scheduleCacheWrite(.savePageTree(
                    spaceId: spaceId,
                    parentPageId: pageId,
                    pages: pages,
                    scope: cacheScope
                ))
            }
            return pages
        } catch {
            try prepareCacheFallback(after: error)
            let cachedPages = try await loadCachedSidebarPages(spaceId: spaceId, pageId: pageId)
            // An empty cache can mean "never loaded", which must not look like a page without children.
            guard cachedPages.isEmpty == false else { throw error }
            return cachedPages
        }
    }

    func loadPage(idOrSlugId: String) async throws -> PageLoadResult {
        guard let apiClient = sessionClient else {
            let cached = try await requireCachedPage(idOrSlugId: idOrSlugId)
            return PageLoadResult(page: cached.page, html: cached.htmlContent, isFromCache: true)
        }

        do {
            let page: DocmostPage = try await apiClient.send(.pageInfo(pageId: idOrSlugId, format: .html))
            let html = page.content ?? ""
            isOffline = false
            if let cacheScope {
                scheduleCacheWrite(.savePage(page, htmlContent: html, scope: cacheScope))
            }
            return PageLoadResult(page: page, html: html, isFromCache: false)
        } catch {
            try prepareCacheFallback(after: error)
            let cached = try await requireCachedPage(idOrSlugId: idOrSlugId)
            if let cacheScope {
                scheduleCacheWrite(.markOpened(idOrSlugId: idOrSlugId, scope: cacheScope))
            }
            return PageLoadResult(page: cached.page, html: cached.htmlContent, isFromCache: true)
        }
    }

    func loadEditablePage(idOrSlugId: String) async throws -> DocmostEditablePage {
        guard let apiClient = sessionClient else {
            return try await requireCachedEditablePage(idOrSlugId: idOrSlugId)
        }

        do {
            let remotePage: DocmostEditablePage = try await apiClient.send(
                .pageInfo(pageId: idOrSlugId, format: .json)
            )
            let page = try await overlayPendingPageUpdate(on: remotePage)
            guard apiClient.isCurrent else { throw CancellationError() }
            isOffline = false
            if let cacheScope {
                scheduleCacheWrite(.saveEditablePage(page, scope: cacheScope))
            }
            return page
        } catch {
            try prepareCacheFallback(after: error)
            return try await requireCachedEditablePage(idOrSlugId: idOrSlugId)
        }
    }

    func search(
        query: String,
        spaceId: String?,
        creatorId: String? = nil,
        limit: Int = 25,
        offset: Int = 0
    ) async throws -> [DocmostSearchResult] {
        guard query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false else {
            return []
        }

        guard let apiClient = sessionClient else {
            return try await searchCachedPages(
                query: query,
                spaceId: spaceId,
                creatorId: creatorId,
                limit: limit,
                offset: offset
            )
        }

        do {
            let response: SearchResponse = try await apiClient.send(.search(
                query: query,
                spaceId: spaceId,
                creatorId: creatorId,
                limit: limit,
                offset: offset
            ))
            isOffline = false
            return response.items
        } catch {
            try prepareCacheFallback(after: error)
            return try await searchCachedPages(
                query: query,
                spaceId: spaceId,
                creatorId: creatorId,
                limit: limit,
                offset: offset
            )
        }
    }

    func searchMentionSuggestions(
        query: String,
        spaceId: String?,
        limit: Int = 10
    ) async throws -> DocmostMentionSuggestionResponse {
        guard query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false else {
            return DocmostMentionSuggestionResponse()
        }

        guard let apiClient = sessionClient else {
            return try await cachedMentionSuggestions(query: query)
        }

        do {
            let response: DocmostMentionSuggestionResponse = try await apiClient.send(.searchSuggestions(
                query: query,
                includeUsers: true,
                includePages: true,
                spaceId: spaceId,
                limit: limit
            ))
            isOffline = false
            return response
        } catch {
            try prepareCacheFallback(after: error)
            return try await cachedMentionSuggestions(query: query)
        }
    }

    func attachmentLinks(pageId: String) async -> [DocmostAttachmentLink] {
        guard let cacheScope else { return [] }
        // The cache lags behind a page that was just opened or edited, so prefer the document it waits for.
        let document = documentAwaitingCacheWrite(pageId: pageId, scope: cacheScope)
        let cachedLinks: [DocmostAttachmentLink] = if let cacheReader {
            (try? await cacheReader.loadAttachmentLinks(pageId: pageId, scope: cacheScope)) ?? []
        } else {
            (try? cacheRepository?.loadAttachmentLinks(pageId: pageId, scope: cacheScope)) ?? []
        }
        guard let document else { return cachedLinks }

        let cachedLinksByID = Dictionary(cachedLinks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return await Self.extractAttachmentLinks(from: document).map { link in
            cachedLinksByID[link.id].map(link.fillingMissingDetails(from:)) ?? link
        }
    }

    @concurrent
    nonisolated private static func extractAttachmentLinks(
        from document: ProseMirrorDocument
    ) async -> [DocmostAttachmentLink] {
        AttachmentExtractor.extractLinks(from: document)
    }

    func recentCachedPages(limit: Int = 20) async -> [DocmostPage] {
        guard let cacheScope else { return [] }
        if let cacheReader {
            return (try? await cacheReader.loadRecentPageValues(limit: limit, scope: cacheScope)) ?? []
        }
        return (try? cacheRepository?.loadRecentPageValues(limit: limit, scope: cacheScope)) ?? []
    }

    func clearCache() async throws {
        cancelScheduledCacheWrites()
        if let cacheWriter {
            try await cacheWriter.perform([.clearAll])
        } else {
            try cacheRepository?.clearAll()
        }
        await loadSpaces()
    }

    func activeSessionCookies(for url: URL) async -> [StoredHTTPCookie] {
        await cookieJar.cookies(for: url)
    }

    func canUseOfflineCache(after error: Error) -> Bool {
        guard let apiError = error as? APIError else {
            return true
        }

        guard case .httpStatus(let status, _) = apiError else {
            return true
        }
        return status != 401 && status != 403
    }

    func loadCachedSpaces() async {
        guard let scope = cacheScope else { return }

        let cached: [DocmostSpace]?
        if let cacheReader {
            cached = try? await cacheReader.loadSpaces(scope: scope)
        } else {
            cached = try? cacheRepository?.loadSpaces(scope: scope)
        }

        guard scope == cacheScope, let cached else { return }
        // An empty cache, such as one that was just cleared, does not replace spaces that are already shown.
        guard cached.isEmpty == false || spaces.isEmpty else { return }
        spaces = cached
        selectDefaultSpaceIfNeeded()
    }

    private func loadCachedSidebarPages(spaceId: String, pageId: String?) async throws -> [DocmostPage] {
        let scope = try requireCacheScope(message: "This page tree is not cached for the active account.")
        if let cacheReader {
            return try await cacheReader.loadPageTree(spaceId: spaceId, parentPageId: pageId, scope: scope)
        }
        return try cacheRepository?.loadPageTree(spaceId: spaceId, parentPageId: pageId, scope: scope) ?? []
    }

    private func requireCachedPage(idOrSlugId: String) async throws -> CachedPageSnapshot {
        let scope = try requireCacheScope(message: "This page is not cached for offline reading.")
        let cached: CachedPageSnapshot?
        if let cacheReader {
            cached = try await cacheReader.loadPageSnapshot(idOrSlugId: idOrSlugId, scope: scope)
        } else {
            cached = try cacheRepository?.loadPageSnapshot(idOrSlugId: idOrSlugId, scope: scope)
        }
        guard let cached else {
            throw APIError.connectionFailed("This page is not cached for offline reading.")
        }
        return cached
    }

    private func requireCachedEditablePage(idOrSlugId: String) async throws -> DocmostEditablePage {
        let scope = try requireCacheScope(message: "This page is not cached for offline native reading.")
        let cached: DocmostEditablePage?
        if let cacheReader {
            cached = try await cacheReader.loadEditablePage(idOrSlugId: idOrSlugId, scope: scope)
        } else {
            cached = try cacheRepository?.loadEditablePage(idOrSlugId: idOrSlugId, scope: scope)
        }
        guard let cached else {
            throw APIError.connectionFailed("This page is not cached for offline native reading.")
        }
        return cached
    }

    private func searchCachedPages(
        query: String,
        spaceId: String? = nil,
        creatorId: String? = nil,
        limit: Int = 100,
        offset: Int = 0
    ) async throws -> [DocmostSearchResult] {
        let scope = try requireCacheScope(message: "Search cache is unavailable until you sign in.")
        let request = CachedSearchRequest(
            query: query,
            spaceId: spaceId,
            creatorId: creatorId,
            limit: limit,
            offset: offset
        )
        if let cacheReader {
            return try await cacheReader.searchCachedPages(request, scope: scope)
        }
        return try cacheRepository?.searchCachedPages(request, scope: scope) ?? []
    }

    private func cachedMentionSuggestions(query: String) async throws -> DocmostMentionSuggestionResponse {
        let pages = try await searchCachedPages(query: query).map(DocmostMentionPageSuggestion.init(searchResult:))
        return DocmostMentionSuggestionResponse(pages: pages)
    }

    func updateCacheScope() {
        guard let currentUser, let apiClient else {
            cacheScope = nil
            return
        }

        cacheScope = CacheScope(serverBaseURL: apiClient.baseURL, userID: currentUser.user.id)
        Task { [weak self] in
            await self?.refreshOfflineMutationCount()
        }
    }

    func requireCacheScope(message: String) throws -> CacheScope {
        guard let cacheScope else {
            throw APIError.connectionFailed(message)
        }
        return cacheScope
    }
}
