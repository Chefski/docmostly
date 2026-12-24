import Foundation

/// Decides whether a connection lasted long enough to forget earlier failures. Authenticating is not
/// enough: a connection that fails right after it would be retried every second without end.
nonisolated struct NativeEditorCollabConnectionStability: Equatable, Sendable {
    static let minimumDuration: Duration = .seconds(30)

    private var authenticatedAt: ContinuousClock.Instant?

    mutating func markAuthenticated(at instant: ContinuousClock.Instant = .now) {
        authenticatedAt = authenticatedAt ?? instant
    }

    func isStable(at instant: ContinuousClock.Instant = .now) -> Bool {
        guard let authenticatedAt else { return false }
        return authenticatedAt.duration(to: instant) >= Self.minimumDuration
    }
}
