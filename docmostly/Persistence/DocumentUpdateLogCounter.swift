import Foundation

/// Counts the updates a session has committed since its last snapshot, so deciding whether to
/// compact does not mean reading the log back on every keystroke.
nonisolated struct DocumentUpdateLogCounter: Equatable, Sendable {
    /// Every update up to here is known to this session. A gap means some other commit has not been
    /// reported yet, and a snapshot taken now could be missing it.
    private(set) var contiguousSequence: Int64
    private var byteCountsBySequence: [Int64: Int]

    init(state: DocumentStoredState) {
        contiguousSequence = state.lastCommittedSequence
        byteCountsBySequence = state.updates.reduce(into: [:]) { result, update in
            guard update.sequence > state.snapshotSequence else { return }
            result[update.sequence] = update.payload.count
        }
    }

    var metrics: DocumentStoreMetrics {
        DocumentStoreMetrics(
            uncompactedUpdateCount: byteCountsBySequence.count,
            uncompactedByteCount: byteCountsBySequence.values.reduce(0, +),
            lastCommittedSequence: contiguousSequence
        )
    }

    mutating func record(_ update: CommittedDocumentUpdate) {
        byteCountsBySequence[update.sequence] = update.payload.count
        while byteCountsBySequence[contiguousSequence + 1] != nil {
            contiguousSequence += 1
        }
    }

    mutating func removeUpdates(through sequence: Int64) {
        byteCountsBySequence = byteCountsBySequence.filter { $0.key > sequence }
    }
}
