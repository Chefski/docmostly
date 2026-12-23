import Foundation
import Observation

@MainActor
@Observable
final class NotificationStore {
    /// How many minutes the unread count may go without a request while the socket is connected. A connection that
    /// died silently still looks connected, so events alone are not enough.
    nonisolated static let connectedPollMinutes = 5

    private(set) var unreadCount = 0
    /// Changes whenever an open notification list is out of date.
    private(set) var contentRevision = 0

    @ObservationIgnored private var isSocketConnected = false
    @ObservationIgnored private var unreadCountTask: Task<Void, Never>?
    @ObservationIgnored private var needsAnotherUnreadCount = false
    @ObservationIgnored private let socketClient = NotificationSocketClient()

    /// Refreshes the unread count and any open list.
    func refresh(appState: AppState) async {
        contentRevision &+= 1
        await refreshUnreadCount(appState: appState)
    }

    /// Requests made while one is running are combined into a single request after it, because the running one may
    /// have been answered before the change they ask about.
    func refreshUnreadCount(appState: AppState) async {
        if let unreadCountTask {
            needsAnotherUnreadCount = true
            await unreadCountTask.value
            return
        }

        let task = Task {
            repeat {
                needsAnotherUnreadCount = false
                // The previous count stays when the request fails. The next poll tries again.
                if let count = try? await appState.loadUnreadNotificationCount() {
                    reconcile(unreadCount: count)
                }
            } while needsAnotherUnreadCount
            unreadCountTask = nil
        }
        unreadCountTask = task
        await task.value
    }

    func reconcile(unreadCount: Int) {
        self.unreadCount = max(unreadCount, 0)
    }

    @discardableResult
    func applyOptimisticRead(count: Int = 1) -> Int {
        let previousCount = unreadCount
        unreadCount = max(unreadCount - count, 0)
        return previousCount
    }

    @discardableResult
    func applyOptimisticMarkAllRead() -> Int {
        let previousCount = unreadCount
        unreadCount = 0
        return previousCount
    }

    func restoreUnreadCount(_ count: Int) {
        unreadCount = max(count, 0)
    }

    /// Keeps the count current while no socket does. A successful request also ends offline mode after an outage.
    func pollUnreadCount(
        appState: AppState,
        waitOneMinute: () async throws -> Void = { try await Task.sleep(for: .seconds(60)) }
    ) async {
        await refreshUnreadCount(appState: appState)
        var minutesSinceLastPoll = 0

        while Task.isCancelled == false {
            do {
                try await waitOneMinute()
            } catch {
                return
            }

            minutesSinceLastPoll += 1
            guard isSocketConnected == false
                    || appState.isOffline
                    || minutesSinceLastPoll >= Self.connectedPollMinutes else { continue }
            await refreshUnreadCount(appState: appState)
            minutesSinceLastPoll = 0
        }
    }

    func monitorRealtime(appState: AppState) async {
        await monitorRealtime(appState: appState) {
            let url = try appState.realtimeEventWebSocketURL()
            let cookies = await appState.activeSessionCookies(for: url)
            return await self.socketClient.events(url: url, cookies: cookies)
        }
    }

    func monitorRealtime(
        appState: AppState,
        waitToReconnect: (_ seconds: Int) async throws -> Void = { try await Task.sleep(for: .seconds($0)) },
        connect: () async throws -> AsyncThrowingStream<NotificationSocketEvent, any Error>
    ) async {
        var reconnectPolicy = NativeEditorRealtimeReconnectPolicy()
        var isReconnecting = false
        defer { isSocketConnected = false }

        while Task.isCancelled == false {
            do {
                for try await event in try await connect() {
                    guard Task.isCancelled == false else { return }
                    switch event {
                    case .connected:
                        reconnectPolicy.reset()
                        isSocketConnected = true
                        // Notifications that arrived while the socket was down were not announced.
                        if isReconnecting {
                            await refresh(appState: appState)
                        }
                    case .notification:
                        await refresh(appState: appState)
                    case .disconnected:
                        isSocketConnected = false
                    }
                }
            } catch {
                // Whatever ended the connection, the next one replaces it.
            }
            isSocketConnected = false
            isReconnecting = true

            do {
                try await waitToReconnect(reconnectPolicy.nextDelaySeconds())
            } catch {
                return
            }
        }
    }
}
