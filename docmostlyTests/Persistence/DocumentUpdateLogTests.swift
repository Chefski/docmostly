import Foundation
import SwiftData
import Testing
@testable import docmostly

@MainActor
struct DocumentUpdateLogTests {
    private let container = DocmostlyModelContainer.make(isStoredInMemoryOnly: true)
    private let key = DocumentStoreKey(
        serverBaseURL: "https://docs.example.com",
        userID: "user-1",
        workspaceID: "workspace-1",
        pageID: "page-1"
    )
    private var peer: DocumentLocalPersistencePeer { DocumentLocalPersistencePeer(modelContainer: container) }

    @Test func compactionDeletesOnlyConfirmedRowsThatBothSnapshotsCover() async throws {
        let peer = peer
        for (text, origin) in [
            ("remote-1", StoredDocumentUpdateOrigin.remote), ("local-2", .local), ("pushed-3", .local),
            ("remote-4", .remote)
        ] {
            _ = try await peer.append(Data(text.utf8), origin: origin, key: key)
        }
        try await peer.markPushed([Data("pushed-3".utf8)], key: key)

        try await peer.compact(key, snapshot: Data("one".utf8), through: 3)
        #expect(try storedSequences() == [2, 4])
        try await peer.compact(key, snapshot: Data("two".utf8), through: 4)

        // The recovery snapshot only reaches 3, so 4 has to stay.
        #expect(try storedSequences() == [2, 4])
        #expect(try await peer.pendingLocalUpdates(key).map(\.payload) == [Data("local-2".utf8)])
    }

    @Test func confirmingABatchDeletesWhatBothSnapshotsAlreadyCover() async throws {
        let peer = peer
        let updates = (1...4).map { Data("local-\($0)".utf8) }
        for update in updates {
            _ = try await peer.append(update, origin: .local, key: key)
        }
        try await peer.compact(key, snapshot: Data("one".utf8), through: 2)

        try await peer.markPushed(Array(updates.prefix(3)), key: key)

        #expect(try storedSequences() == [3, 4])
        #expect(try await peer.pendingLocalUpdates(key).map(\.payload) == [updates[3]])
    }

    @Test func compactionNeverCoversARemoteUpdateThatIsStoredButNotApplied() async throws {
        let factory = SessionTestDocumentEngineFactory()
        let registry = DocumentSessionRegistry(
            localPeer: peer,
            engineFactory: factory,
            compactionPolicy: DocumentCompactionPolicy(updateCount: 1, byteCount: .max)
        )
        let session = try await registry.session(for: key, title: "Page", document: NativeEditorDocument())
        let coordinator = try #require(session.syncCoordinator)
        let remote = Data("remote".utf8)
        let peer = peer
        let observed = ObservedState()
        session.attachEditor(sourceID: UUID(), editor: .init(
            integrateLocalEdits: {
                observed.pass += 1
                // The second pass runs after the update is stored and before the engine has it.
                if observed.pass == 2 {
                    try await coordinator.integrateLocalChange(change())
                    observed.stateWhileUnapplied = try await peer.load(key)
                }
                return true
            },
            hasUnintegratedLocalEdits: { false },
            project: { _ in true },
            refuseEditing: { _ in }
        ))

        _ = try await coordinator.receive(.update(remote))

        let state = try #require(observed.stateWhileUnapplied)
        #expect(state.snapshot == nil)
        #expect(state.updates.map(\.payload) == [remote, Data("local-1".utf8)])
        // With both applied, the same commit is free to compact.
        #expect(try await peer.load(key).snapshot == Data("state-1-1".utf8))
    }

    @Test func aFailedCompactionDoesNotFailTheCommit() async throws {
        let failingPeer = DocumentLocalPersistencePeer(
            modelContainer: container,
            compactionFaultInjector: FailingDocumentCompactionFaultInjector()
        )
        let registry = DocumentSessionRegistry(
            localPeer: failingPeer,
            engineFactory: SessionTestDocumentEngineFactory(),
            compactionPolicy: DocumentCompactionPolicy(updateCount: 1, byteCount: .max)
        )
        let session = try await registry.session(for: key, title: "Page", document: NativeEditorDocument())

        try await #require(session.syncCoordinator).integrateLocalChange(change())

        #expect(try await failingPeer.pendingLocalUpdates(key).count == 1)
    }

    @Test func theCounterStopsAtAGapUntilItIsFilled() {
        var counter = DocumentUpdateLogCounter(state: storedState(lastCommittedSequence: 4))

        counter.record(committed(sequence: 6, byteCount: 10))
        #expect(counter.metrics == DocumentStoreMetrics(
            uncompactedUpdateCount: 1, uncompactedByteCount: 10, lastCommittedSequence: 4
        ))
        counter.record(committed(sequence: 5, byteCount: 5))
        #expect(counter.metrics == DocumentStoreMetrics(
            uncompactedUpdateCount: 2, uncompactedByteCount: 15, lastCommittedSequence: 6
        ))

        counter.record(committed(sequence: 7, byteCount: 1))
        counter.removeUpdates(through: 6)
        #expect(counter.metrics == DocumentStoreMetrics(
            uncompactedUpdateCount: 1, uncompactedByteCount: 1, lastCommittedSequence: 7
        ))
    }

    @Test func unsentChangesAreFoundWithoutOpeningASession() async throws {
        let factory = SessionTestDocumentEngineFactory()
        let registry = DocumentSessionRegistry(localPeer: peer, engineFactory: factory)
        let update = Data("offline".utf8)
        #expect(try await registry.hasUnsentChanges(for: key) == false)

        _ = try await peer.append(Data("remote".utf8), origin: .remote, key: key)
        #expect(try await registry.hasUnsentChanges(for: key) == false)
        _ = try await peer.append(update, origin: .local, key: key)
        #expect(try await registry.hasUnsentChanges(for: key))
        try await peer.markPushed([update], key: key)
        #expect(try await registry.hasUnsentChanges(for: key) == false)

        try await peer.retainDraft(ProseMirrorDocument(), title: "Draft", key: key)
        #expect(try await registry.hasUnsentChanges(for: key))

        #expect(registry.existingSession(for: key) == nil)
        #expect(factory.engines.isEmpty)
    }

    private func storedSequences() throws -> [Int64] {
        try ModelContext(container).fetch(
            FetchDescriptor<StoredDocumentUpdate>(sortBy: [SortDescriptor(\.sequence)])
        ).map(\.sequence)
    }

    private func change() -> NativeEditorCRDTLocalChange {
        let snapshot = NativeEditorHistorySnapshot(
            title: "Page",
            document: NativeEditorDocument(),
            isTitleFocused: false
        )
        return NativeEditorCRDTLocalChange(before: snapshot, after: snapshot)
    }

    private func committed(sequence: Int64, byteCount: Int) -> CommittedDocumentUpdate {
        CommittedDocumentUpdate(
            key: key, sequence: sequence, clock: sequence, origin: .local, digest: "\(sequence)",
            payload: Data(count: byteCount), wasInserted: true
        )
    }

    private func storedState(lastCommittedSequence: Int64) -> DocumentStoredState {
        DocumentStoredState(
            snapshot: Data([1]), recoverySnapshot: nil, snapshotSequence: lastCommittedSequence,
            recoverySnapshotSequence: 0, updates: [], lastCommittedSequence: lastCommittedSequence,
            localClock: 0, remoteClock: 0, migrationVersion: 1, retainedDraftTitle: nil, retainedDraft: nil
        )
    }
}

@MainActor
private final class ObservedState {
    var pass = 0
    var stateWhileUnapplied: DocumentStoredState?
}
