import Foundation

/// The edits one offline synchronization has to get acknowledged. Edits typed after it started are
/// left to the autosave that follows them. Waiting for those too would never end while the user types.
struct NativeEditorOfflineCRDTSyncGoal: Sendable {
    private let session: DocumentSession
    private let updates: Set<Data>
    private let includesRetainedDraft: Bool

    init(session: DocumentSession) async throws {
        self.session = session
        updates = Set(try await session.pendingLocalUpdatePayloads())
        includesRetainedDraft = session.hasPromotableRetainedDraft
    }

    func isReached() async throws -> Bool {
        // A draft only becomes updates once the page's shared state arrives, so they are not known yet.
        if includesRetainedDraft {
            return try await session.hasPendingSynchronization() == false
        }
        return updates.isDisjoint(with: try await session.pendingLocalUpdatePayloads())
    }
}
