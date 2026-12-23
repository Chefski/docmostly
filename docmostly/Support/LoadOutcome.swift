import Foundation

/// The result of one of several requests that load a screen together, so a failure does not hide the others.
nonisolated struct LoadOutcome<Value: Sendable>: Sendable {
    let value: Value?
    /// Nil when the request succeeded or was cancelled.
    let errorMessage: String?

    @MainActor
    static func capture(_ operation: () async throws -> Value) async -> LoadOutcome {
        do {
            return LoadOutcome(value: try await operation(), errorMessage: nil)
        } catch {
            let message = AppState.isCancellation(error) ? nil : error.localizedDescription
            return LoadOutcome(value: nil, errorMessage: message)
        }
    }
}
