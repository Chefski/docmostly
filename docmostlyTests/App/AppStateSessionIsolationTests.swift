import Foundation
import Testing
@testable import docmostly

@MainActor
struct AppStateSessionIsolationTests {
    @Test func logoutClearsThisDeviceBeforeTellingTheServer() async throws {
        let gate = RequestGate()
        let harness = SessionTestHarness { _ in
            await gate.pass()
            return .empty
        }
        try await harness.signIn()

        let logout = Task { await harness.appState.logout() }
        await gate.waitForArrivals()

        #expect(harness.appState.phase == .unauthenticated)
        #expect(harness.appState.currentUser == nil)
        #expect(try await harness.sessionStore.load() == nil)
        #expect(await harness.cookieJar.allCookies().isEmpty)
        let request = try #require(await harness.loader.requests.first)
        #expect(request.path == "/api/auth/logout")
        #expect(request.cookieHeader == "authToken=user-1-token")
        #expect(request.timeoutInterval == DocmostRequestTimeout.logout)

        await gate.open()
        await logout.value
    }

    @Test func lateSpacesFromThePreviousAccountAreDiscarded() async throws {
        let gate = RequestGate()
        let harness = SessionTestHarness { request in
            switch request.path {
            case "/api/spaces" where request.cookieHeader == "authToken=user-1-token":
                await gate.pass()
                return .list([ScriptedHTTPResponse.space("private-to-user-1")])
            case "/api/spaces":
                return .list([ScriptedHTTPResponse.space("space-of-user-2")])
            case "/api/users/me":
                return .user("user-2")
            default:
                return .empty
            }
        }
        try await harness.signIn()
        let staleLoad = Task { await harness.appState.loadSpaces() }
        await gate.waitForArrivals()

        await harness.appState.logout()
        try await harness.appState.login(email: "two@example.com", password: "secret")
        #expect(harness.appState.spaces.map(\.id) == ["space-of-user-2"])

        await gate.open()
        #expect(await staleLoad.value == false)
        await harness.appState.flushScheduledCacheWrites()

        #expect(harness.appState.spaces.map(\.id) == ["space-of-user-2"])
        #expect(try harness.storedCache.loadSpaces(scope: harness.scope(userID: "user-2")).map(\.id)
            == ["space-of-user-2"])
    }

    @Test func latePagesFromThePreviousAccountAreNotCachedForTheNext() async throws {
        let gate = RequestGate()
        let harness = SessionTestHarness { request in
            guard request.path == "/api/pages/sidebar-pages" else { return .empty }
            await gate.pass()
            return .list([ScriptedHTTPResponse.page("private-page")])
        }
        try await harness.signIn()
        let staleLoad = Task { try await harness.appState.loadSidebarPages(spaceId: "space-1") }
        await gate.waitForArrivals()

        await harness.appState.logout()
        try await harness.signIn(userID: "user-2")
        await gate.open()

        await #expect(throws: CancellationError.self) { try await staleLoad.value }
        await harness.appState.flushScheduledCacheWrites()
        let nextAccountPages = try harness.storedCache.loadEntirePageTree(
            spaceId: "space-1",
            scope: harness.scope(userID: "user-2")
        )
        #expect(nextAccountPages.isEmpty)
    }

    @Test func loginWaitsUntilThePreviousCredentialsAreRemoved() async throws {
        let clearGate = RequestGate()
        let harness = SessionTestHarness { request in
            switch request.path {
            case "/api/auth/login":
                ScriptedHTTPResponse(headerFields: ["Set-Cookie": "authToken=user-2-token; Path=/; Secure"])
            case "/api/users/me":
                .user("user-2")
            default:
                .list([])
            }
        }
        try await harness.signIn()
        await harness.sessionStore.holdClears(at: clearGate)

        let logout = Task { await harness.appState.logout() }
        await clearGate.waitForArrivals()
        let login = Task { try await harness.appState.login(email: "two@example.com", password: "secret") }
        for _ in 0..<100 {
            await Task.yield()
        }
        #expect(await harness.loader.requestedPaths.contains("/api/auth/login") == false)

        await clearGate.open()
        await logout.value
        try await login.value

        #expect(harness.appState.currentUser?.user.id == "user-2")
        let storedSession = try await harness.sessionStore.load()
        #expect(storedSession?.currentUser?.user.id == "user-2")
        #expect(storedSession?.cookies.map(\.value) == ["user-2-token"])
    }

    /// Two Mac windows can both show the login screen.
    @Test func overlappingLoginsDoNotEraseTheSessionOfTheFirst() async throws {
        let gate = RequestGate()
        let harness = SessionTestHarness { request in
            switch request.path {
            case "/api/auth/login":
                await gate.pass()
                return ScriptedHTTPResponse(headerFields: ["Set-Cookie": "authToken=first-token; Path=/; Secure"])
            case "/api/users/me":
                return .user("user-1")
            default:
                return .list([])
            }
        }
        harness.appState.apiClient = harness.appState.makeAPIClient(baseURL: SessionTestHarness.baseURL)

        let first = Task { try await harness.appState.login(email: "one@example.com", password: "secret") }
        await gate.waitForArrivals()
        let second = Task { try await harness.appState.login(email: "two@example.com", password: "secret") }
        for _ in 0..<100 {
            await Task.yield()
        }
        await gate.open()
        try await first.value
        await #expect(throws: CancellationError.self) { try await second.value }

        #expect(harness.appState.currentUser?.user.id == "user-1")
        #expect(await harness.cookieJar.allCookies().map(\.value) == ["first-token"])
        #expect(try await harness.sessionStore.load()?.currentUser?.user.id == "user-1")
        #expect(await harness.loader.requestedPaths.filter { $0 == "/api/auth/login" }.count == 1)
    }

    @Test func aWaitingLoginIsNotSentToAnotherServerChosenMeanwhile() async throws {
        let gate = RequestGate()
        let harness = SessionTestHarness { request in
            if request.path == "/api/auth/login" {
                await gate.pass()
            }
            return request.path == "/api/users/me" ? .user("user-1") : .empty
        }
        harness.appState.apiClient = harness.appState.makeAPIClient(baseURL: SessionTestHarness.baseURL)

        let first = Task { try await harness.appState.login(email: "one@example.com", password: "secret") }
        await gate.waitForArrivals()
        let second = Task { try await harness.appState.login(email: "one@example.com", password: "secret") }
        for _ in 0..<100 {
            await Task.yield()
        }
        // What choosing another server in a third window does.
        harness.appState.endSession()
        let otherServer = try #require(URL(string: "https://other.example.com"))
        harness.appState.apiClient = harness.appState.makeAPIClient(baseURL: otherServer)
        await gate.open()

        await #expect(throws: CancellationError.self) { try await first.value }
        await #expect(throws: CancellationError.self) { try await second.value }
        #expect(await harness.loader.requestedPaths.filter { $0 == "/api/auth/login" }.count == 1)
        #expect(harness.appState.currentUser == nil)
    }

    @Test func lateResponseCannotReplaceTheNextSessionsCookies() async throws {
        let gate = RequestGate()
        let harness = SessionTestHarness { _ in
            await gate.pass()
            return .user("user-1", headerFields: ["Set-Cookie": "authToken=late-token; Path=/; Secure"])
        }
        try await harness.signIn()
        let client = try #require(harness.appState.apiClient)
        let staleRequest = Task { try await client.send(.currentUser, as: CurrentUserResponse.self) }
        await gate.waitForArrivals()

        await harness.cookieJar.replaceAll(try harness.storedSession(userID: "user-2").cookies)
        await gate.open()
        _ = try await staleRequest.value

        #expect(await harness.cookieJar.allCookies().map(\.value) == ["user-2-token"])
    }

    @Test func queuedChangesSurviveLogout() async throws {
        let harness = SessionTestHarness { _ in .empty }
        try await harness.signIn()
        try await harness.appState.queueOfflineMutation(.watchPage(pageId: "page-1"))

        await harness.appState.logout()

        #expect(harness.appState.pendingOfflineMutationCount == 0)
        #expect(try await harness.pendingChanges() == [.watchPage(pageId: "page-1")])
    }

    @Test func changeStillInFlightAtLogoutIsQueuedForTheAccountThatMadeIt() async throws {
        let gate = RequestGate()
        let harness = SessionTestHarness { request in
            guard request.path == "/api/pages/move" else { return .empty }
            await gate.pass()
            throw URLError(.timedOut)
        }
        try await harness.signIn()
        let move = Task {
            try await harness.appState.movePage(
                PageTreeMovePayload(pageId: "page-1", parentPageId: nil, position: "a1")
            )
        }
        await gate.waitForArrivals()

        await harness.appState.logout()
        try await harness.signIn(userID: "user-2")
        await gate.open()

        await #expect(throws: CancellationError.self) { try await move.value }
        #expect(try await harness.pendingChanges(userID: "user-1")
            == [.movePage(pageId: "page-1", parentPageId: nil, position: "a1")])
        #expect(try await harness.pendingChanges(userID: "user-2").isEmpty)
        #expect(harness.appState.isOffline == false)
    }

    @Test func expiredSessionDuringUseSignsOut() async throws {
        let harness = SessionTestHarness { _ in .status(401) }
        try await harness.signIn()

        await #expect(throws: APIError.httpStatus(401, nil)) {
            try await harness.appState.loadSidebarPages(spaceId: "space-1")
        }

        #expect(harness.appState.phase == .unauthenticated)
        #expect(harness.appState.isOffline == false)
        #expect(try await harness.sessionStore.load() == nil)
    }

    @Test func missingPermissionDuringUseKeepsTheSession() async throws {
        let harness = SessionTestHarness { _ in .status(403) }
        try await harness.signIn()

        await #expect(throws: APIError.httpStatus(403, nil)) {
            try await harness.appState.loadSidebarPages(spaceId: "space-1")
        }

        #expect(harness.appState.phase == .authenticated)
        #expect(harness.appState.isOffline == false)
        #expect(try await harness.sessionStore.load() != nil)
    }

    @Test func titleChangeRejectedByAnExpiredSessionStaysQueued() async throws {
        let harness = SessionTestHarness { _ in .status(401) }
        try await harness.signIn()

        await #expect(throws: APIError.self) {
            try await harness.appState.updateCollaborativePageTitle(
                pageId: "page-1",
                title: "New title",
                documentSnapshot: ProseMirrorDocument(),
                baseTitle: "Old title"
            )
        }

        #expect(harness.appState.phase == .unauthenticated)
        #expect(try await harness.pendingChanges()
            == [.updatePageMetadata(pageId: "page-1", title: "New title", baseTitle: "Old title")])
    }
}
