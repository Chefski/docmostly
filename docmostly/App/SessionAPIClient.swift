import Foundation

/// API access for the session that was current when this value was created.
///
/// Requests throw `CancellationError` when that session has ended, so code after an `await` can write its result
/// without mixing accounts. A 401 signs the user out.
@MainActor
struct SessionAPIClient {
    /// Stops runaway pagination. At 100 items per page this allows 20,000 items.
    static let maximumPages = 200

    private let appState: AppState
    private let client: DocmostAPIClient
    private let generation: Int
    private let scope: CacheScope?

    init(appState: AppState, client: DocmostAPIClient) {
        self.appState = appState
        self.client = client
        generation = appState.sessionGeneration
        scope = appState.cacheScope
    }

    var isCurrent: Bool {
        generation == appState.sessionGeneration
    }

    func send<Value: Decodable & Sendable>(
        _ endpoint: Endpoint,
        as type: Value.Type = Value.self
    ) async throws -> Value {
        try await perform(changesServer: endpoint.isRead == false) { try await $0.send(endpoint) }
    }

    func sendVoid(_ endpoint: Endpoint) async throws {
        try await perform { try await $0.sendVoid(endpoint) }
    }

    /// Loads every page of a list. Throws instead of returning a partial list when a page fails.
    func sendAllPages<Item: Decodable & Identifiable & Sendable>(
        _ endpoint: (_ cursor: String?) -> Endpoint
    ) async throws -> [Item] where Item.ID: Hashable & Sendable {
        var pages = CursorPageAccumulator<Item>()
        pages.replace(with: try await send(endpoint(nil)))

        var requestedCursors: Set<String> = []
        while let cursor = pages.nextCursor, requestedCursors.insert(cursor).inserted {
            guard requestedCursors.count < Self.maximumPages else {
                throw APIError.responseTooLarge
            }
            pages.append(try await send(endpoint(cursor)), requestedCursor: cursor)
        }
        return pages.items
    }

    /// Sends a change that the caller queues for later when the server cannot take it.
    ///
    /// Cancellation is reported as it is, because a cancelled change is still queued. If the session ends while the
    /// change is in flight, a change that failed goes to the queue of the account that made it. So does something the
    /// user wrote when the server rejects the session, because the screen it was written on closes.
    ///
    /// `deliveryCheck` is stored with a comment that may have arrived although its answer did not.
    func sendChange<Value: Sendable>(
        queuedAs payload: OfflineMutationPayload,
        deliveryCheck: CommentDeliveryCheck? = nil,
        _ request: (DocmostAPIClient) async throws -> Value
    ) async throws -> Value {
        do {
            guard isCurrent else { throw URLError(.cancelled) }
            do {
                try await appState.confirmIdentity()
            } catch where isCurrent == false {
                // The cookies belonged to another account. The change still belongs to this one.
                throw URLError(.cancelled)
            }
            let value = try await request(client)
            guard isCurrent else { throw CancellationError() }
            await forgetChangesReplaced(by: payload)
            guard isCurrent else { throw CancellationError() }
            return value
        } catch {
            let isUnauthorizedContent = Self.isUnauthorized(error) && !payload.canDropAfterPermanentClientFailure
            guard isCurrent else {
                if let scope, isUnauthorizedContent || appState.canQueueOfflineMutation(after: error) {
                    try await appState.enqueueOfflineMutation(
                        payload,
                        scope: scope,
                        deliveryCheck: RequestDelivery.mayHaveReachedServer(error) ? deliveryCheck : nil
                    )
                }
                throw CancellationError()
            }
            if isUnauthorizedContent, let scope {
                _ = try? await appState.enqueueOfflineMutation(payload, scope: scope)
            }
            await endSessionIfRejected(by: error)
            throw error
        }
    }

    /// Drops an older queued change to the same thing, which would undo the one the server just took.
    private func forgetChangesReplaced(by payload: OfflineMutationPayload) async {
        // A queued page update also stands for body edits, which a new title does not replace.
        guard payload.kind != .updatePage, payload.coalescingKey != nil,
              let scope, appState.pendingOfflineMutationCount > 0 else { return }
        try? await appState.removeCoalescedOfflineMutations(for: payload, scope: scope)
        await appState.refreshOfflineMutationCount()
    }

    /// Runs a request that is not described by an `Endpoint`.
    ///
    /// Pass `isSessionRequest: false` when the request goes to another server, whose 401 says nothing about ours.
    ///
    /// While a restored session is being checked, a request that only reads is sent at once and its result held back.
    /// Any other request waits, because it must not be made with another account's cookies.
    func perform<Value: Sendable>(
        isSessionRequest: Bool = true,
        changesServer: Bool = true,
        _ request: (DocmostAPIClient) async throws -> Value
    ) async throws -> Value {
        guard isCurrent else { throw CancellationError() }
        do {
            if isSessionRequest, changesServer {
                try await appState.confirmIdentity()
                guard isCurrent else { throw CancellationError() }
            }
            let value = try await request(client)
            guard isCurrent else { throw CancellationError() }
            if isSessionRequest {
                try await appState.confirmIdentity()
                guard isCurrent else { throw CancellationError() }
            }
            return value
        } catch {
            guard isCurrent, AppState.isCancellation(error) == false else { throw CancellationError() }
            if isSessionRequest {
                await endSessionIfRejected(by: error)
            }
            throw error
        }
    }

    private func endSessionIfRejected(by error: any Error) async {
        guard isCurrent, appState.currentUser != nil, Self.isUnauthorized(error) else { return }
        await appState.invalidateSession()
    }

    private static func isUnauthorized(_ error: any Error) -> Bool {
        if case APIError.httpStatus(401, _) = error { true } else { false }
    }
}
