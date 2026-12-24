import Foundation

/// The run of typing that the newest undo step covers.
nonisolated struct NativeEditorTypingUndoGroup: Equatable, Sendable {
    /// A longer pause than this starts a new undo step.
    static let maximumPause: Duration = .seconds(1)

    let blockID: UUID
    let lastEditAt: ContinuousClock.Instant

    func includes(editTo blockID: UUID, at instant: ContinuousClock.Instant) -> Bool {
        self.blockID == blockID && lastEditAt.duration(to: instant) <= Self.maximumPause
    }
}
