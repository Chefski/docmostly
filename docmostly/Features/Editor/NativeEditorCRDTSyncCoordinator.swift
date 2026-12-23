import Foundation

nonisolated enum NativeEditorCRDTSyncCoordinatorError: Error, Equatable, Sendable {
    case remotePayloadTooLarge
}

actor NativeEditorCRDTSyncCoordinator {
    nonisolated static let maximumRemoteSyncPayloadBytes = NativeEditorLib0Decoder.maximumDecodedPayloadBytes
    nonisolated static let maximumRemoteSyncSessionBytes = 10_000_000

    private let documentEngine: any NativeEditorCRDTDocumentEngine
    private let remoteUpdateHandler: (@Sendable (Data) async throws -> Void)?
    private let localUpdateCommitter: @Sendable (Data) async throws -> Bool
    private let pendingLocalUpdatesProvider: @Sendable () async throws -> [Data]
    private let localUpdatesDidAcknowledge: @Sendable ([Data]) async throws -> Void
    private let localChangeDidCommit: @Sendable (UUID?) async -> Void
    private var liveConnectionIDs: Set<UUID> = []
    private var committedLocalUpdateContinuations: [UUID: AsyncStream<Data>.Continuation] = [:]
    private var rawLocalUpdateTask: Task<Void, Never>?
    private var pendingLocalEchoCounts: [Data: Int] = [:]
    private var remoteSyncSessionBytes = 0

    init(
        documentEngine: any NativeEditorCRDTDocumentEngine,
        remoteUpdateHandler: (@Sendable (Data) async throws -> Void)? = nil,
        localUpdateCommitter: @escaping @Sendable (Data) async throws -> Bool = { _ in true },
        pendingLocalUpdatesProvider: @escaping @Sendable () async throws -> [Data] = { [] },
        localUpdatesDidAcknowledge: @escaping @Sendable ([Data]) async throws -> Void = { _ in },
        localChangeDidCommit: @escaping @Sendable (UUID?) async -> Void = { _ in }
    ) {
        self.documentEngine = documentEngine
        self.remoteUpdateHandler = remoteUpdateHandler
        self.localUpdateCommitter = localUpdateCommitter
        self.pendingLocalUpdatesProvider = pendingLocalUpdatesProvider
        self.localUpdatesDidAcknowledge = localUpdatesDidAcknowledge
        self.localChangeDidCommit = localChangeDidCommit
    }

    deinit {
        rawLocalUpdateTask?.cancel()
        for continuation in committedLocalUpdateContinuations.values {
            continuation.finish()
        }
    }

    /// The byte budget covers one connection. The coordinator outlives many of them.
    func beginRemoteSyncSession() {
        remoteSyncSessionBytes = 0
    }

    func makeInitialSyncMessage() async throws -> NativeEditorYjsSyncMessage {
        .stepOne(try await documentEngine.encodeStateVector())
    }

    func receive(_ message: NativeEditorYjsSyncMessage) async throws -> [NativeEditorYjsSyncMessage] {
        switch message {
        case .stepOne(let stateVector):
            try validateRemotePayload(stateVector)
            try recordRemotePayload(stateVector)
            return [.stepTwo(try await documentEngine.encodeStateAsUpdate(for: stateVector))]
        case .stepTwo(let update), .update(let update):
            try validateRemotePayload(update)
            try recordRemotePayload(update)
            if consumeLocalEcho(for: update) {
                if case .update = message {
                    // The server sent back exactly what it received, so it has this edit. If storing
                    // that fails, the next sync acknowledgement covers it.
                    try? await localUpdatesDidAcknowledge([update])
                }
                return []
            }
            if let remoteUpdateHandler {
                try await remoteUpdateHandler(update)
            } else {
                try await documentEngine.applyRemoteUpdate(update)
            }
            return []
        }
    }

    func broadcastLocalUpdate(_ update: Data) -> NativeEditorYjsSyncMessage {
        pendingLocalEchoCounts[update, default: 0] += 1
        return .update(update)
    }

    func pendingLocalUpdates() async throws -> [Data] {
        try await pendingLocalUpdatesProvider()
    }

    func recordLocalUpdatesAcknowledged(_ updates: [Data]) async throws {
        try await localUpdatesDidAcknowledge(updates)
    }

    /// Whether some connection is already sending this document's local edits as they happen.
    var hasLiveConnection: Bool {
        liveConnectionIDs.isEmpty == false
    }

    func connectionDidOpen(_ id: UUID) {
        liveConnectionIDs.insert(id)
    }

    func connectionDidClose(_ id: UUID) {
        liveConnectionIDs.remove(id)
    }

    func encodeLocalAwarenessCursor(for selection: NativeEditorLocalTextSelection) async throws
        -> NativeEditorAwarenessCursor? {
        try await documentEngine.encodeLocalAwarenessCursor(for: selection)
    }

    func localUpdates() async -> AsyncStream<Data> {
        localUpdateSubscription().updates
    }

    func localUpdateSubscription() -> (
        updates: AsyncStream<Data>,
        cancel: @Sendable () async -> Void
    ) {
        startRawLocalUpdateForwardingIfNeeded()
        let id = UUID()
        let pair = AsyncStream.makeStream(of: Data.self)
        let cancel: @Sendable () async -> Void = { [weak self] in
            await self?.removeCommittedLocalUpdateContinuation(id)
        }
        committedLocalUpdateContinuations[id] = pair.continuation
        pair.continuation.onTermination = { _ in
            Task { await cancel() }
        }
        return (pair.stream, cancel)
    }

    /// `sourceID` names the editor the change came from, so it is not shown its own edit again.
    func integrateLocalChange(_ change: NativeEditorCRDTLocalChange, from sourceID: UUID? = nil) async throws {
        let updates = try await documentEngine.integrateLocalChangeForCommit(change)
        for update in updates {
            try await commitAndPublishLocalUpdate(update)
        }
        await localChangeDidCommit(sourceID)
    }

    func flushPendingLocalChanges(
        title: String,
        document: NativeEditorDocument,
        from sourceID: UUID? = nil
    ) async throws -> NativeEditorCRDTSaveResult {
        let committed = try await documentEngine.flushPendingLocalChangesForCommit(
            title: title,
            document: document
        )
        for update in committed.updates {
            try await commitAndPublishLocalUpdate(update)
        }
        await localChangeDidCommit(sourceID)
        return committed.result
    }

    private func consumeLocalEcho(for update: Data) -> Bool {
        guard let count = pendingLocalEchoCounts[update] else { return false }

        if count == 1 {
            pendingLocalEchoCounts[update] = nil
        } else {
            pendingLocalEchoCounts[update] = count - 1
        }

        return true
    }

    private func commitAndPublishLocalUpdate(_ update: Data) async throws {
        if try await localUpdateCommitter(update) {
            for continuation in committedLocalUpdateContinuations.values {
                continuation.yield(update)
            }
        }
    }

    private func removeCommittedLocalUpdateContinuation(_ id: UUID) {
        committedLocalUpdateContinuations.removeValue(forKey: id)?.finish()
    }

    private func startRawLocalUpdateForwardingIfNeeded() {
        guard rawLocalUpdateTask == nil else { return }
        rawLocalUpdateTask = Task { [weak self, documentEngine] in
            let updates = await documentEngine.localUpdates()
            for await update in updates {
                guard Task.isCancelled == false else { return }
                try? await self?.commitAndPublishLocalUpdate(update)
                await self?.localChangeDidCommit(nil)
            }
        }
    }

    private func validateRemotePayload(_ data: Data) throws {
        guard data.count <= Self.maximumRemoteSyncPayloadBytes else {
            throw NativeEditorCRDTSyncCoordinatorError.remotePayloadTooLarge
        }
    }

    private func recordRemotePayload(_ data: Data) throws {
        remoteSyncSessionBytes += data.count
        guard remoteSyncSessionBytes <= Self.maximumRemoteSyncSessionBytes else {
            throw NativeEditorCRDTSyncCoordinatorError.remotePayloadTooLarge
        }
    }
}
