import Foundation
import Testing
@testable import docmostly

@MainActor
struct AppStateCachedLaunchTests {
    @Test func cachedSessionOpensWhileTheServerHasNotAnswered() async throws {
        let gate = RequestGate()
        let harness = SessionTestHarness { request in
            await gate.pass()
            return request.path == "/api/spaces" ? .list([ScriptedHTTPResponse.space("fresh")]) : .user("user-1")
        }
        try await harness.sessionStore.save(harness.storedSession())
        try harness.cacheSpaces(["cached"])

        // The gate stays closed, so this only returns if launch does not wait for the network.
        await harness.appState.restore()

        #expect(harness.appState.phase == .authenticated)
        #expect(harness.appState.currentUser?.user.id == "user-1")
        #expect(harness.appState.spaces.map(\.id) == ["cached"])

        await gate.open()
        await harness.appState.sessionValidationTask?.value

        #expect(harness.appState.phase == .authenticated)
        #expect(harness.appState.isOffline == false)
        #expect(harness.appState.spaces.map(\.id) == ["fresh"])
    }

    @Test(arguments: [401, 403])
    func rejectedCachedSessionSignsOut(status: Int) async throws {
        let harness = SessionTestHarness { request in
            request.path == "/api/users/me" ? .status(status) : .list([ScriptedHTTPResponse.space("space-1")])
        }
        try await harness.sessionStore.save(harness.storedSession())
        try harness.cacheSpaces(["cached"])

        await harness.appState.restore()
        await harness.appState.sessionValidationTask?.value
        await harness.appState.credentialWork?.value

        #expect(harness.appState.phase == .unauthenticated)
        #expect(harness.appState.currentUser == nil)
        #expect(harness.appState.cacheScope == nil)
        #expect(harness.appState.spaces.isEmpty)
        #expect(try await harness.sessionStore.load() == nil)
        #expect(await harness.cookieJar.allCookies().isEmpty)
    }

    @Test func unreachableServerKeepsTheCachedSessionOffline() async throws {
        let harness = SessionTestHarness { _ in throw URLError(.timedOut) }
        try await harness.sessionStore.save(harness.storedSession())
        try harness.cacheSpaces(["cached"])

        await harness.appState.restore()
        await harness.appState.sessionValidationTask?.value

        #expect(harness.appState.phase == .authenticated)
        #expect(harness.appState.isOffline)
        #expect(harness.appState.spaces.map(\.id) == ["cached"])
        #expect(try await harness.sessionStore.load() != nil)
    }

    @Test func serverErrorKeepsTheCachedSessionWithoutClaimingToBeOffline() async throws {
        let harness = SessionTestHarness { _ in .status(502) }
        try await harness.sessionStore.save(harness.storedSession())
        try harness.cacheSpaces(["cached"])

        await harness.appState.restore()
        await harness.appState.sessionValidationTask?.value

        #expect(harness.appState.phase == .authenticated)
        #expect(harness.appState.isOffline == false)
        #expect(harness.appState.spaces.map(\.id) == ["cached"])
    }

    @Test func expiredSessionIsCheckedBeforeItsCacheIsShown() async throws {
        let harness = SessionTestHarness { _ in .status(401) }
        try await harness.sessionStore.save(harness.storedSession(expiresAt: .distantPast))
        try harness.cacheSpaces(["cached"])

        await harness.appState.restore()

        #expect(harness.appState.phase == .unauthenticated)
        #expect(await harness.loader.requestedPaths == ["/api/users/me"])
    }

    @Test func logoutDuringBackgroundValidationIsNotUndoneByItsSave() async throws {
        let saveGate = RequestGate()
        let harness = SessionTestHarness { request in
            request.path == "/api/users/me" ? .user("user-1") : .list([])
        }
        try await harness.sessionStore.save(harness.storedSession())
        await harness.sessionStore.holdSaves(at: saveGate)

        await harness.appState.restore()
        await saveGate.waitForArrivals()
        let logout = Task { await harness.appState.logout() }
        while harness.appState.phase == .authenticated {
            await Task.yield()
        }
        // Give the removal every chance to overtake the save that is still being written.
        for _ in 0..<1_000 where await harness.sessionStore.clearCount == 0 {
            await Task.yield()
        }
        #expect(await harness.sessionStore.clearCount == 0)
        await saveGate.open()
        await logout.value

        #expect(try await harness.sessionStore.load() == nil)
        #expect(harness.appState.settingsStore.loadSessionInvalidated() == false)
    }
}
