import Foundation
import Observation

nonisolated enum DocumentSessionError: LocalizedError, Equatable, Sendable {
    case localEditsStillPending

    var errorDescription: String? {
        "A collaborator's change is waiting for your latest edits to be saved on this device."
    }
}

@MainActor
@Observable
final class DocumentSession {
    let key: DocumentStoreKey
    @ObservationIgnored let kernel: any DocumentKernel
    @ObservationIgnored private let localPeer: DocumentLocalPersistencePeer
    @ObservationIgnored private let indexer: any DocumentUpdateIndexer
    @ObservationIgnored private let compactionPolicy: DocumentCompactionPolicy
    @ObservationIgnored private var snapshotSubscribers: [UUID: SnapshotSubscriber] = [:]
    @ObservationIgnored private var attachedEditors: [UUID: AttachedEditor] = [:]
    @ObservationIgnored private var projectionTask: Task<Void, Never>?
    @ObservationIgnored private var isCompacting = false
    @ObservationIgnored private var updateLog: DocumentUpdateLogCounter?
    /// Remote updates that are in the log but not yet in the engine. A snapshot of the engine must
    /// not claim to cover them.
    @ObservationIgnored private var unappliedRemoteUpdates: [Int64: CommittedDocumentUpdate] = [:]
    @ObservationIgnored private var retainedDraftTitle: String?
    @ObservationIgnored private var retainedDraft: ProseMirrorDocument?
    /// The retained draft cannot be merged into this page without losing content it does not know.
    @ObservationIgnored private var isRetainedDraftBlocked = false
    @ObservationIgnored private(set) var initialSnapshot: NativeEditorCRDTDocumentSnapshot?
    /// Whether the engine holds this page's shared state, restored from disk or received since.
    @ObservationIgnored private(set) var restoredLocalState = false
    @ObservationIgnored private(set) var isOpen = false
    @ObservationIgnored private(set) var syncCoordinator: NativeEditorCRDTSyncCoordinator?

    init(
        key: DocumentStoreKey,
        kernel: any DocumentKernel,
        localPeer: DocumentLocalPersistencePeer,
        indexer: any DocumentUpdateIndexer,
        compactionPolicy: DocumentCompactionPolicy
    ) {
        self.key = key
        self.kernel = kernel
        self.localPeer = localPeer
        self.indexer = indexer
        self.compactionPolicy = compactionPolicy
    }

    var documentEngine: any NativeEditorCRDTDocumentEngine {
        kernel.documentEngine
    }

    func open(title: String) async throws {
        guard isOpen == false else { return }
        try await migrateLegacyStateIfNeeded()
        var storedState = try await localPeer.load(key)
        initialSnapshot = try await restore(storedState)
        retainedDraftTitle = storedState.retainedDraftTitle
        retainedDraft = storedState.retainedDraft
        updateLog = DocumentUpdateLogCounter(state: storedState)
        if let retainedDraft {
            if storedState.hasLocalState {
                initialSnapshot = try await promoteRetainedDraftIfPossible() ?? initialSnapshot
            } else {
                initialSnapshot = NativeEditorCRDTDocumentSnapshot(
                    title: retainedDraftTitle ?? title,
                    document: NativeEditorDocument(proseMirrorDocument: retainedDraft)
                )
            }
            storedState = try await localPeer.load(key)
        }
        restoredLocalState = storedState.hasLocalState
        syncCoordinator = makeSyncCoordinator()
        isOpen = true
    }

    /// Snapshots as they are projected. Pass an attached editor's ID to follow what that editor is
    /// shown, which leaves out its own edits.
    func snapshots(for sourceID: UUID? = nil) -> AsyncStream<NativeEditorCRDTDocumentSnapshot> {
        let id = UUID()
        let pair = AsyncStream.makeStream(of: NativeEditorCRDTDocumentSnapshot.self)
        snapshotSubscribers[id] = SnapshotSubscriber(sourceID: sourceID, continuation: pair.continuation)
        if let initialSnapshot {
            pair.continuation.yield(initialSnapshot)
        }
        pair.continuation.onTermination = { [weak self] _ in
            Task { @MainActor in
                self?.snapshotSubscribers[id] = nil
            }
        }
        return pair.stream
    }

    func markRemoteConnected() async {
        try? await localPeer.markConnected(key)
    }

    func retainDraft(title: String, document: ProseMirrorDocument) async throws {
        try await localPeer.retainDraft(document, title: title, key: key)
        retainedDraftTitle = title
        retainedDraft = document
        isRetainedDraftBlocked = false
    }

    func clearRetainedDraft() async {
        try? await localPeer.clearRetainedDraft(key)
        retainedDraftTitle = nil
        retainedDraft = nil
    }

    func attachEditor(sourceID: UUID, editor: AttachedEditor) {
        attachedEditors[sourceID] = editor
    }

    func detachEditor(sourceID: UUID) {
        attachedEditors[sourceID] = nil
    }

    /// Brings `initialSnapshot` up to date before another editor starts from it. An editor that
    /// started from an older one would send the missing edits back as deletions.
    func refreshInitialSnapshot() async throws {
        guard restoredLocalState else { return }
        // An editor that cannot integrate its own edits does not make the engine's state wrong.
        try? await waitForAttachedEditorsToIntegrateLocalChanges()
        initialSnapshot = try await kernel.snapshot() ?? initialSnapshot
    }

    var hasPromotableRetainedDraft: Bool {
        retainedDraft != nil && isRetainedDraftBlocked == false
    }

    func pendingLocalUpdatePayloads() async throws -> [Data] {
        try await localPeer.pendingLocalUpdates(key).map(\.payload)
    }

    func hasPendingSynchronization() async throws -> Bool {
        if hasPromotableRetainedDraft {
            return true
        }
        return try await pendingLocalUpdatePayloads().isEmpty == false
    }
}

private extension DocumentSession {
    func makeSyncCoordinator() -> NativeEditorCRDTSyncCoordinator {
        NativeEditorCRDTSyncCoordinator(
            documentEngine: kernel.documentEngine,
            remoteUpdateHandler: { [weak self] update in
                guard let self else { return }
                try await self.commitRemoteUpdate(update)
            },
            localUpdateCommitter: { [weak self] update in
                guard let self else { return false }
                return try await self.commitLocalUpdate(update)
            },
            pendingLocalUpdatesProvider: { [weak self] in
                guard let self else { return [] }
                return try await self.pendingLocalUpdatePayloads()
            },
            localUpdatesDidAcknowledge: { [weak self] updates in
                guard let self else { return }
                try await self.localPeer.markPushed(updates, key: self.key)
            },
            localChangeDidCommit: { [weak self] sourceID in
                await self?.localChangeDidCommit(from: sourceID)
            }
        )
    }

    func commitLocalUpdate(_ update: Data) async throws -> Bool {
        let committed = try await localPeer.append(update, origin: .local, key: key)
        guard committed.wasInserted else { return false }
        updateLog?.record(committed)
        restoredLocalState = true
        if retainedDraft != nil {
            try await forgetRetainedDraft()
        }
        await indexer.documentUpdateCommitted(committed)
        await compactIfNeeded()
        return true
    }

    func commitRemoteUpdate(_ update: Data) async throws {
        try await waitForAttachedEditorsToIntegrateLocalChanges()
        try await kernel.validate(update)
        // A draft belongs to the state it was written over. Merged after this update it would undo it.
        if restoredLocalState, try await promoteRetainedDraftIfPossible() != nil {
            localChangeDidCommit(from: nil)
        }
        let committed = try await localPeer.append(update, origin: .remote, key: key)
        if committed.wasInserted {
            updateLog?.record(committed)
        }
        unappliedRemoteUpdates[committed.sequence] = committed

        try await waitForAttachedEditorsToIntegrateLocalChanges()
        // Nothing may suspend between that check and publishing, or the snapshot could be older than
        // what the user has typed by the time an editor receives it.
        var snapshot = try await applyUnappliedRemoteUpdates()
        if restoredLocalState == false {
            snapshot = try await promoteRetainedDraftIfPossible() ?? snapshot
            restoredLocalState = true
        }
        if let snapshot {
            publish(snapshot)
        }

        if committed.wasInserted {
            await indexer.documentUpdateCommitted(committed)
            await compactIfNeeded()
        }
    }

    /// Applies every stored remote update the engine is missing, including any left behind by an
    /// earlier attempt that was interrupted.
    func applyUnappliedRemoteUpdates() async throws -> NativeEditorCRDTDocumentSnapshot? {
        var latestSnapshot: NativeEditorCRDTDocumentSnapshot?
        var changesDocument = false
        for (sequence, update) in unappliedRemoteUpdates.sorted(by: { $0.key < $1.key }) {
            do {
                let snapshot = try await kernel.apply(update.payload)
                changesDocument = changesDocument || snapshot?.changesDocument ?? true
                latestSnapshot = snapshot ?? latestSnapshot
            } catch NativeEditorJSCRDTEngineError.unsupportedContent(let names) {
                // Applied, but the page cannot be shown. Editors still have the old one, and
                // editing that would delete what was just received.
                refuseEditing(of: names)
                latestSnapshot = nil
            }
            unappliedRemoteUpdates[sequence] = nil
        }
        return latestSnapshot?.markingChange(changesDocument)
    }

    func refuseEditing(of names: [String]) {
        for editor in attachedEditors.values {
            editor.refuseEditing(names)
        }
    }

    func compactIfNeeded() async {
        guard isCompacting == false, unappliedRemoteUpdates.isEmpty, let updateLog else { return }
        let metrics = updateLog.metrics
        guard compactionPolicy.shouldCompact(metrics) else { return }

        isCompacting = true
        defer { isCompacting = false }
        do {
            let snapshot = try await kernel.encodeState()
            try await kernel.validate(snapshot)
            try await localPeer.compact(key, snapshot: snapshot, through: metrics.lastCommittedSequence)
            self.updateLog?.removeUpdates(through: metrics.lastCommittedSequence)
        } catch {
            // The log still holds everything, so the next commit tries again. Failing here would
            // report an update that is already stored as lost.
        }
    }

    func restore(_ state: DocumentStoredState) async throws -> NativeEditorCRDTDocumentSnapshot? {
        var latestSnapshot: NativeEditorCRDTDocumentSnapshot?
        var restoredThroughSequence: Int64 = 0
        if let snapshot = state.snapshot {
            do {
                try await kernel.validate(snapshot)
                latestSnapshot = try await kernel.apply(snapshot)
                restoredThroughSequence = state.snapshotSequence
            } catch {
                if let recoverySnapshot = state.recoverySnapshot {
                    try await kernel.validate(recoverySnapshot)
                    latestSnapshot = try await kernel.apply(recoverySnapshot)
                    restoredThroughSequence = state.recoverySnapshotSequence
                }
            }
        } else if let recoverySnapshot = state.recoverySnapshot {
            try await kernel.validate(recoverySnapshot)
            latestSnapshot = try await kernel.apply(recoverySnapshot)
            restoredThroughSequence = state.recoverySnapshotSequence
        }

        for update in state.updates
            .filter({ $0.sequence > restoredThroughSequence })
            .sorted(by: { $0.sequence < $1.sequence }) {
            try await kernel.validate(update.payload)
            latestSnapshot = try await kernel.apply(update.payload) ?? latestSnapshot
        }
        return latestSnapshot
    }

    func migrateLegacyStateIfNeeded() async throws {
        guard let candidate = try await localPeer.legacyMigrationCandidate(key) else { return }
        let snapshot: Data?
        let pendingLocalUpdate: Data?
        let retainedDraftTitle: String?
        let retainedDraft: ProseMirrorDocument?
        switch candidate.seed {
        case .queuedCRDT(let stateUpdate):
            snapshot = nil
            pendingLocalUpdate = stateUpdate
            retainedDraftTitle = nil
            retainedDraft = nil
        case .queuedProseMirror(let draftTitle, let proseMirrorDocument, let cachedStateUpdate):
            snapshot = cachedStateUpdate
            pendingLocalUpdate = nil
            retainedDraftTitle = draftTitle
            retainedDraft = proseMirrorDocument
        case .cachedCRDT(let stateUpdate):
            snapshot = stateUpdate
            pendingLocalUpdate = nil
            retainedDraftTitle = nil
            retainedDraft = nil
        case .none:
            snapshot = nil
            pendingLocalUpdate = nil
            retainedDraftTitle = nil
            retainedDraft = nil
        }

        _ = try await localPeer.commitLegacyMigration(
            key,
            migration: DocumentLegacyMigrationCommit(
                snapshot: snapshot,
                pendingLocalUpdate: pendingLocalUpdate,
                retainedDraftTitle: retainedDraftTitle,
                retainedDraft: retainedDraft,
                metadataTitle: candidate.metadataTitle,
                metadataBaseTitle: candidate.metadataBaseTitle
            )
        )
    }

    func forgetRetainedDraft() async throws {
        try await localPeer.clearRetainedDraft(key)
        retainedDraftTitle = nil
        retainedDraft = nil
    }

    /// Leaves the draft on disk when merging it would remove content the runtime does not know.
    func promoteRetainedDraftIfPossible() async throws -> NativeEditorCRDTDocumentSnapshot? {
        guard isRetainedDraftBlocked == false else { return nil }
        do {
            return try await promoteRetainedDraft()
        } catch NativeEditorJSCRDTEngineError.unsupportedContent {
            isRetainedDraftBlocked = true
            return nil
        }
    }

    func promoteRetainedDraft() async throws -> NativeEditorCRDTDocumentSnapshot? {
        guard let retainedDraft else { return nil }
        let title = retainedDraftTitle ?? initialSnapshot?.title ?? ""
        let committed = try await kernel.documentEngine.flushPendingLocalChangesForCommit(
            title: title,
            document: NativeEditorDocument(proseMirrorDocument: retainedDraft)
        )
        for update in committed.updates {
            _ = try await commitLocalUpdate(update)
        }
        try await forgetRetainedDraft()
        return try await kernel.snapshot()
    }

    /// Returns once every attached editor's edits are in the engine. The caller can rely on that
    /// until it next suspends.
    func waitForAttachedEditorsToIntegrateLocalChanges() async throws {
        for _ in 0..<Self.maximumIntegrationPasses {
            for (sourceID, editor) in attachedEditors {
                guard try await editor.integrateLocalEdits() else {
                    detachEditor(sourceID: sourceID)
                    continue
                }
            }
            if attachedEditors.values.contains(where: { $0.hasUnintegratedLocalEdits() }) == false {
                return
            }
        }
        throw DocumentSessionError.localEditsStillPending
    }

    /// Shows a local edit to everyone except the editor it came from, which already has it.
    func localChangeDidCommit(from sourceID: UUID?) {
        for id in attachedEditors.keys where id != sourceID {
            attachedEditors[id]?.needsProjection = true
        }
        for id in snapshotSubscribers.keys where snapshotSubscribers[id]?.isFollowing(sourceID) == false {
            snapshotSubscribers[id]?.needsProjection = true
        }
        guard projectionTask == nil, isAwaitingProjection else { return }
        projectionTask = Task { [weak self] in
            await self?.projectLocalChanges()
        }
    }

    var isAwaitingProjection: Bool {
        attachedEditors.values.contains(where: \.needsProjection) ||
            snapshotSubscribers.values.contains(where: \.needsProjection)
    }

    func projectLocalChanges() async {
        defer { projectionTask = nil }
        do {
            try await waitForAttachedEditorsToIntegrateLocalChanges()
            guard let snapshot = try await kernel.snapshot() else { return }
            publish(snapshot, onlyWhereNeeded: true)
        } catch NativeEditorJSCRDTEngineError.unsupportedContent(let names) {
            refuseEditing(of: names)
        } catch {
            // The next commit or remote update projects again.
        }
    }

    func publish(_ snapshot: NativeEditorCRDTDocumentSnapshot, onlyWhereNeeded: Bool = false) {
        initialSnapshot = snapshot
        for (sourceID, editor) in attachedEditors where onlyWhereNeeded == false || editor.needsProjection {
            attachedEditors[sourceID]?.needsProjection = false
            // This editor is behind, even if the latest update by itself changed nothing.
            if editor.project(editor.needsProjection ? snapshot.markingChange(true) : snapshot) == false {
                detachEditor(sourceID: sourceID)
            }
        }
        for (id, subscriber) in snapshotSubscribers where onlyWhereNeeded == false || subscriber.needsProjection {
            snapshotSubscribers[id]?.needsProjection = false
            subscriber.continuation.yield(snapshot)
        }
    }

    static var maximumIntegrationPasses: Int { 20 }
}

extension DocumentSession {
    /// An editor showing this document. Each closure reports `false` once the editor is gone.
    struct AttachedEditor {
        let integrateLocalEdits: @MainActor () async throws -> Bool
        let hasUnintegratedLocalEdits: @MainActor () -> Bool
        let project: @MainActor (NativeEditorCRDTDocumentSnapshot) -> Bool
        let refuseEditing: @MainActor ([String]) -> Void
        fileprivate var needsProjection = false

        init(
            integrateLocalEdits: @escaping @MainActor () async throws -> Bool,
            hasUnintegratedLocalEdits: @escaping @MainActor () -> Bool,
            project: @escaping @MainActor (NativeEditorCRDTDocumentSnapshot) -> Bool,
            refuseEditing: @escaping @MainActor ([String]) -> Void
        ) {
            self.integrateLocalEdits = integrateLocalEdits
            self.hasUnintegratedLocalEdits = hasUnintegratedLocalEdits
            self.project = project
            self.refuseEditing = refuseEditing
        }
    }

    private struct SnapshotSubscriber {
        let sourceID: UUID?
        let continuation: AsyncStream<NativeEditorCRDTDocumentSnapshot>.Continuation
        var needsProjection = false

        func isFollowing(_ editorID: UUID?) -> Bool {
            sourceID != nil && sourceID == editorID
        }
    }
}
