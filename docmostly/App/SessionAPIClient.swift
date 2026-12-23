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
        try await perform { try await $0.send(endpoint) }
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
    /// change is in flight, a change that failed goes to the queue of the account that made it.
    func sendChange<Value: Sendable>(
        queuedAs payload: OfflineMutationPayload,
        _ request: (DocmostAPIClient) async throws -> Value
    ) async throws -> Value {
        do {
            guard isCurrent else { throw URLError(.cancelled) }
            let value = try await request(client)
            guard isCurrent else { throw CancellationError() }
            return value
        } catch {
            guard isCurrent else {
                if let scope, appState.canQueueOfflineMutation(after: error) {
                    try await appState.enqueueOfflineMutation(payload, scope: scope)
                }
                throw CancellationError()
            }
            await endSessionIfRejected(by: error)
            throw error
        }
    }

    private func perform<Value: Sendable>(
        _ request: (DocmostAPIClient) async throws -> Value
    ) async throws -> Value {
        guard isCurrent else { throw CancellationError() }
        do {
            let value = try await request(client)
            guard isCurrent else { throw CancellationError() }
            return value
        } catch {
            guard isCurrent, AppState.isCancellation(error) == false else { throw CancellationError() }
            await endSessionIfRejected(by: error)
            throw error
        }
    }

    private func endSessionIfRejected(by error: any Error) async {
        guard appState.currentUser != nil, case APIError.httpStatus(401, _) = error else { return }
        await appState.invalidateSession()
    }
}
