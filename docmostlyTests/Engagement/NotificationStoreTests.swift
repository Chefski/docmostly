import Foundation
import Testing
@testable import docmostly

@MainActor
@Suite(.timeLimit(.minutes(5)))
struct NotificationStoreTests {
    @Test func countRequestedDuringAnotherIsAskedForOnceMoreAfterIt() async throws {
        let gate = RequestGate()
        let harness = SessionTestHarness { _ in
            await gate.pass()
            return .json(#"{"count":\#(await gate.arrivals)}"#)
        }
        try await harness.signIn()
        let store = NotificationStore()

        let first = Task { await store.refreshUnreadCount(appState: harness.appState) }
        await gate.waitForArrivals()
        let started = EventCounter()
        let others = (1...2).map { _ in
            Task {
                started.increment()
                await store.refreshUnreadCount(appState: harness.appState)
            }
        }
        await started.wait(for: 2)
        await gate.open()
        await first.value
        for other in others {
            await other.value
        }

        #expect(store.unreadCount == 2)
        #expect(await gate.arrivals == 2)
    }

    @Test func eventReloadsOpenListsAndAsksForTheCountOnce() async throws {
        let harness = try await countingHarness()
        let store = NotificationStore()

        await monitor(store, harness: harness, connections: [[.connected, .notification]])

        #expect(store.contentRevision == 1)
        #expect(store.unreadCount == 3)
        #expect(await harness.loader.requests.count == 1)
    }

    @Test func reconnectingReloadsBecauseEventsWereMissed() async throws {
        let harness = try await countingHarness()
        let store = NotificationStore()

        await monitor(store, harness: harness, connections: [[.connected], [.connected]])

        #expect(store.contentRevision == 1)
        #expect(await harness.loader.requests.count == 1)
    }

    @Test func connectingAfterAFailedAttemptReloads() async throws {
        let harness = try await countingHarness()
        let store = NotificationStore()

        await monitor(store, harness: harness, connections: [nil, [.connected]])

        #expect(store.contentRevision == 1)
    }

    @Test func pollsEveryMinuteWithoutASocketAndRarelyWithOne() async throws {
        let harness = try await countingHarness()
        let store = NotificationStore()

        await poll(store, harness: harness, minutes: 5)
        // One request at the start and one for each minute.
        #expect(await harness.loader.requests.count == 6)

        let connected = NotificationStore()
        try await withOpenSocket(connected, harness: harness) {
            let previousCount = await harness.loader.requests.count
            await poll(connected, harness: harness, minutes: NotificationStore.connectedPollMinutes)
            #expect(await harness.loader.requests.count - previousCount == 2)
        }
    }

    @Test func pollEndsOfflineModeWhileTheSocketIsConnected() async throws {
        let harness = try await countingHarness()
        let store = NotificationStore()

        try await withOpenSocket(store, harness: harness) {
            var minutes = 0
            await store.pollUnreadCount(appState: harness.appState) {
                minutes += 1
                guard minutes == 1 else { throw CancellationError() }
                harness.appState.isOffline = true
            }
        }

        #expect(harness.appState.isOffline == false)
    }

    private func countingHarness() async throws -> SessionTestHarness {
        let harness = SessionTestHarness { _ in .json(#"{"count":3}"#) }
        try await harness.signIn()
        return harness
    }

    /// Runs one connection after another. A nil connection fails to open.
    private func monitor(
        _ store: NotificationStore,
        harness: SessionTestHarness,
        connections: [[NotificationSocketEvent]?]
    ) async {
        var remaining = connections[...]
        await store.monitorRealtime(
            appState: harness.appState,
            waitToReconnect: { _ in
                if remaining.isEmpty { throw CancellationError() }
            },
            connect: {
                guard let events = remaining.removeFirst() else { throw URLError(.cannotConnectToHost) }
                let (stream, continuation) = AsyncThrowingStream<NotificationSocketEvent, any Error>.makeStream()
                events.forEach { continuation.yield($0) }
                continuation.finish()
                return stream
            }
        )
    }

    private func poll(_ store: NotificationStore, harness: SessionTestHarness, minutes: Int) async {
        var remaining = minutes
        await store.pollUnreadCount(appState: harness.appState) {
            guard remaining > 0 else { throw CancellationError() }
            remaining -= 1
        }
    }

    private func withOpenSocket(
        _ store: NotificationStore,
        harness: SessionTestHarness,
        _ body: () async throws -> Void
    ) async throws {
        let eventRequests = EventCounter()
        let close = RequestGate()
        let stream = AsyncThrowingStream<NotificationSocketEvent, any Error> { @MainActor in
            eventRequests.increment()
            guard eventRequests.count > 1 else { return .connected }
            await close.pass()
            return nil
        }
        let monitoring = Task {
            await store.monitorRealtime(
                appState: harness.appState,
                waitToReconnect: { _ in throw CancellationError() },
                connect: { stream }
            )
        }
        // Asking for the next event shows that the store has handled the connection.
        await eventRequests.wait(for: 2)

        try await body()

        await close.open()
        await monitoring.value
    }
}
