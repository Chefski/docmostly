import Foundation
@preconcurrency import JavaScriptCore

nonisolated enum NativeEditorJSCRDTEngineError: Error, LocalizedError, Equatable {
    case contextUnavailable
    case scriptEvaluationFailed(String)
    case missingRuntimeFactory
    case documentCreationFailed
    case missingFunction(String)
    case invalidDataResult(String)
    case invalidJSONResult(String)
    case invalidDate(String)
    case remotePayloadTooLarge
    case unsupportedContent([String])

    var errorDescription: String? {
        switch self {
        case .contextUnavailable:
            "The JavaScript collaboration runtime could not be created."
        case .scriptEvaluationFailed(let message):
            "The JavaScript collaboration runtime failed: \(message)"
        case .missingRuntimeFactory:
            "The JavaScript collaboration runtime did not expose docmostlyCRDT.createDocument."
        case .documentCreationFailed:
            "The JavaScript collaboration runtime did not create a document engine."
        case .missingFunction(let function):
            "The JavaScript collaboration runtime is missing \(function)."
        case .invalidDataResult(let function):
            "The JavaScript collaboration runtime returned invalid update data from \(function)."
        case .invalidJSONResult(let function):
            "The JavaScript collaboration runtime returned invalid JSON from \(function)."
        case .invalidDate(let value):
            "The JavaScript collaboration runtime returned an invalid date: \(value)."
        case .remotePayloadTooLarge:
            "The remote collaboration update is too large."
        case .unsupportedContent(let names):
            NativeEditorUnsupportedContent(names: names).message
        }
    }
}

@MainActor
final class NativeEditorJSCRDTDocumentEngine: NativeEditorCRDTDocumentEngine {
    nonisolated let requiresInitialRemoteSnapshot = true
    let runtime: NativeEditorJSCRDTRuntime
    private let runtimeDocument: JSValue
    private let localUpdateStream: AsyncStream<Data>
    private let localUpdateContinuation: AsyncStream<Data>.Continuation
    private let snapshotStream: AsyncStream<NativeEditorCRDTDocumentSnapshot>
    private let snapshotContinuation: AsyncStream<NativeEditorCRDTDocumentSnapshot>.Continuation

    convenience init(
        pageID: String,
        title: String,
        document: NativeEditorDocument,
        runtimeSource: String
    ) throws {
        try self.init(
            pageID: pageID,
            title: title,
            document: document,
            runtime: NativeEditorJSCRDTRuntime(source: runtimeSource)
        )
    }

    init(
        pageID: String,
        title: String,
        document: NativeEditorDocument,
        runtime: NativeEditorJSCRDTRuntime
    ) throws {
        let localUpdates = AsyncStream.makeStream(of: Data.self)
        let snapshots = AsyncStream.makeStream(of: NativeEditorCRDTDocumentSnapshot.self)
        self.runtime = runtime
        localUpdateStream = localUpdates.stream
        localUpdateContinuation = localUpdates.continuation
        snapshotStream = snapshots.stream
        snapshotContinuation = snapshots.continuation
        runtimeDocument = try runtime.makeDocument(seed: RuntimeSeed(
            pageID: pageID,
            title: title,
            document: document.proseMirrorDocument
        ))
        try validateRequiredRuntimeFunctions()
    }

    isolated deinit {
        localUpdateContinuation.finish()
        snapshotContinuation.finish()
    }

    func encodeStateVector() async throws -> Data {
        try dataResult(from: callRequired("encodeStateVector"), function: "encodeStateVector")
    }

    func encodeStateAsUpdate(for stateVector: Data) async throws -> Data {
        try Self.validateRemotePayload(stateVector)
        return try dataResult(
            from: callRequired("encodeStateAsUpdate", arguments: [stateVector.base64EncodedString()]),
            function: "encodeStateAsUpdate"
        )
    }

    func validateUpdate(_ update: Data) async throws {
        try Self.validateRemotePayload(update)
        let result = try callRequired("validateUpdate", arguments: [update.base64EncodedString()])
        guard result.toBool() else {
            throw NativeEditorJSCRDTEngineError.invalidDataResult("validateUpdate")
        }
    }

    func applyRemoteUpdate(_ update: Data) async throws {
        for snapshot in try applyRemoteUpdateCapturingSnapshots(update) {
            snapshotContinuation.yield(snapshot)
        }
    }

    func applyRemoteUpdateCapturingSnapshot(_ update: Data) async throws -> NativeEditorCRDTDocumentSnapshot? {
        try applyRemoteUpdateAndCaptureSnapshotSynchronously(update)
    }

    func currentDocumentSnapshot() async throws -> NativeEditorCRDTDocumentSnapshot? {
        let value = try callRequired("currentSnapshot")
        return try readingPage {
            try decode(
                NativeEditorJSCRDTRuntimeSnapshot.self,
                from: value,
                function: "currentSnapshot"
            ).crdtSnapshot()
        }
    }

    func applyRemoteUpdateAndCaptureSnapshotSynchronously(
        _ update: Data
    ) throws -> NativeEditorCRDTDocumentSnapshot? {
        try applyRemoteUpdateCapturingSnapshots(update).last
    }

    func integrateLocalChange(_ change: NativeEditorCRDTLocalChange) async throws {
        _ = try integrateLocalChangeAndCaptureUpdates(change, publishUpdates: true)
    }

    func integrateLocalChangeForCommit(_ change: NativeEditorCRDTLocalChange) async throws -> [Data] {
        try integrateLocalChangeAndCaptureUpdates(change, publishUpdates: false)
    }

    private func integrateLocalChangeAndCaptureUpdates(
        _ change: NativeEditorCRDTLocalChange,
        publishUpdates: Bool
    ) throws -> [Data] {
        let payload = RuntimeLocalChange(
            after: RuntimeHistorySnapshot(snapshot: change.after),
            edit: NativeEditorCRDTEditDetails(change: change)
        )
        _ = try callRequired("integrateLocalChange", arguments: [runtime.value(from: payload)])
        return try drainRuntimeOutputs(publishUpdates: publishUpdates)
    }

    func flushPendingLocalChanges(
        title: String,
        document: NativeEditorDocument
    ) async throws -> NativeEditorCRDTSaveResult {
        let committed = try await flushPendingLocalChangesAndCaptureUpdates(
            title: title,
            document: document,
            publishUpdates: true
        )
        return committed.result
    }

    func flushPendingLocalChangesForCommit(
        title: String,
        document: NativeEditorDocument
    ) async throws -> NativeEditorCRDTCommittedSave {
        try await flushPendingLocalChangesAndCaptureUpdates(
            title: title,
            document: document,
            publishUpdates: false
        )
    }

    private func flushPendingLocalChangesAndCaptureUpdates(
        title: String,
        document: NativeEditorDocument,
        publishUpdates: Bool
    ) async throws -> NativeEditorCRDTCommittedSave {
        let result = try decode(
            NativeEditorJSCRDTRuntimeSaveResult.self,
            from: callRequired(
                "flushPendingLocalChanges",
                arguments: [title, runtime.value(from: document.proseMirrorDocument)]
            ),
            function: "flushPendingLocalChanges"
        )
        let updates = try drainRuntimeOutputs(publishUpdates: publishUpdates)

        return NativeEditorCRDTCommittedSave(
            result: NativeEditorCRDTSaveResult(
                title: result.title,
                updatedAt: try NativeEditorJSCRDTDateParser.date(from: result.updatedAt)
            ),
            updates: updates
        )
    }

    func localUpdates() async -> AsyncStream<Data> {
        localUpdateStream
    }

    func documentSnapshots() async -> AsyncStream<NativeEditorCRDTDocumentSnapshot> {
        snapshotStream
    }

    private func drainRuntimeOutputs(publishUpdates: Bool) throws -> [Data] {
        let updates = try drainLocalUpdates(publish: publishUpdates)
        for snapshot in try takeDocumentSnapshots() {
            snapshotContinuation.yield(snapshot)
        }
        return updates
    }

    private func applyRemoteUpdateCapturingSnapshots(
        _ update: Data
    ) throws -> [NativeEditorCRDTDocumentSnapshot] {
        try Self.validateRemotePayload(update)
        _ = try callRequired("applyRemoteUpdate", arguments: [update.base64EncodedString()])
        return try takeDocumentSnapshots()
    }

    private func drainLocalUpdates(publish: Bool) throws -> [Data] {
        guard let value = try callOptional("drainLocalUpdates") else { return [] }
        let updates = try decode([String].self, from: value, function: "drainLocalUpdates")

        return try updates.map { update in
            guard let data = Data(base64Encoded: update) else {
                throw NativeEditorJSCRDTEngineError.invalidDataResult("drainLocalUpdates")
            }
            if publish {
                localUpdateContinuation.yield(data)
            }
            return data
        }
    }

    private func takeDocumentSnapshots() throws -> [NativeEditorCRDTDocumentSnapshot] {
        guard let value = try callOptional("drainDocumentSnapshots") else { return [] }
        return try readingPage {
            try decode(
                [NativeEditorJSCRDTRuntimeSnapshot].self,
                from: value,
                function: "drainDocumentSnapshots"
            ).map { try $0.crdtSnapshot() }
        }
    }

    /// The shared document is intact when its page is too large or too deep to decode, but nobody
    /// here can see it, so it must not be edited.
    private func readingPage<Result>(_ decode: () throws -> Result) throws -> Result {
        do {
            return try decode()
        } catch is DecodingError {
            throw NativeEditorJSCRDTEngineError.unsupportedContent(["a page too large to open"])
        }
    }

    private func callRequired(_ name: String, arguments: [Any] = []) throws -> JSValue {
        guard let result = try callOptional(name, arguments: arguments) else {
            throw NativeEditorJSCRDTEngineError.missingFunction(name)
        }
        return result
    }

    private func callOptional(_ name: String, arguments: [Any] = []) throws -> JSValue? {
        guard
            let function = runtimeDocument.objectForKeyedSubscript(name),
            function.isUndefined == false,
            function.isNull == false
        else {
            return nil
        }

        guard let result = try runtime.invoke(name, on: runtimeDocument, arguments: arguments) else {
            throw NativeEditorJSCRDTEngineError.missingFunction(name)
        }
        return result
    }

    private func dataResult(from value: JSValue, function: String) throws -> Data {
        guard
            value.isUndefined == false,
            value.isNull == false,
            let base64 = value.toString(),
            let data = Data(base64Encoded: base64)
        else {
            throw NativeEditorJSCRDTEngineError.invalidDataResult(function)
        }

        return data
    }

    private func decode<Value: Decodable>(_ type: Value.Type, from value: JSValue, function: String) throws -> Value {
        let data = try runtime.jsonData(from: value, function: function)
        return try JSONDecoder().decode(type, from: data)
    }

    func optionalRuntimeResult<Payload: Encodable, Result: Decodable>(
        function: String,
        payload: Payload,
        as resultType: Result.Type
    ) throws -> Result? {
        guard let value = try callOptional(
            function,
            arguments: [runtime.value(from: payload)]
        ) else { return nil }

        return try optionalDecoded(resultType, from: value, function: function)
    }

    private func optionalDecoded<Value: Decodable>(
        _ type: Value.Type,
        from value: JSValue,
        function: String
    ) throws -> Value? {
        guard value.isUndefined == false, value.isNull == false else { return nil }

        return try decode(type, from: value, function: function)
    }

    private static func validateRemotePayload(_ data: Data) throws {
        guard data.count <= NativeEditorCRDTSyncCoordinator.maximumRemoteSyncPayloadBytes else {
            throw NativeEditorJSCRDTEngineError.remotePayloadTooLarge
        }
    }
}

private extension NativeEditorJSCRDTDocumentEngine {
    func validateRequiredRuntimeFunctions() throws {
        for name in Self.requiredRuntimeFunctions {
            try validateRequiredRuntimeFunction(name)
        }
    }

    func validateRequiredRuntimeFunction(_ name: String) throws {
        guard
            let function = runtimeDocument.objectForKeyedSubscript(name),
            function.isUndefined == false,
            function.isNull == false
        else {
            throw NativeEditorJSCRDTEngineError.missingFunction(name)
        }

        let context = runtime.context
        context.exception = nil
        let validatorScript = "(function(document, name) { return typeof document[name] === 'function'; })"
        guard
            let validator = context.evaluateScript(validatorScript),
            let isCallable = validator.call(withArguments: [runtimeDocument, name])?.toBool(),
            isCallable
        else {
            try NativeEditorJSCRDTRuntime.throwIfException(in: context)
            throw NativeEditorJSCRDTEngineError.missingFunction(name)
        }
        try NativeEditorJSCRDTRuntime.throwIfException(in: context)
    }

    static var requiredRuntimeFunctions: [String] {
        [
            "encodeStateVector",
            "encodeStateAsUpdate",
            "validateUpdate",
            "applyRemoteUpdate",
            "currentSnapshot",
            "integrateLocalChange",
            "flushPendingLocalChanges",
            "resolveRemoteCursor",
            "encodeLocalAwarenessCursor",
            "encodeInlineCommentSelection",
            "drainLocalUpdates",
            "drainDocumentSnapshots"
        ]
    }
}

@MainActor
final class NativeEditorJSCRDTEngineFactory: NativeEditorCRDTDocumentEngineFactory {
    private let runtimeSource: String
    private var sharedRuntime: NativeEditorJSCRDTRuntime?

    init(runtimeSource: String) {
        self.runtimeSource = runtimeSource
    }

    func makeDocumentEngine(
        pageID: String,
        title: String,
        document: NativeEditorDocument
    ) async throws -> any NativeEditorCRDTDocumentEngine {
        try NativeEditorJSCRDTDocumentEngine(
            pageID: pageID,
            title: title,
            document: document,
            runtime: runtime()
        )
    }

    private func runtime() throws -> NativeEditorJSCRDTRuntime {
        if let sharedRuntime {
            return sharedRuntime
        }
        let runtime = try NativeEditorJSCRDTRuntime(source: runtimeSource)
        sharedRuntime = runtime
        return runtime
    }
}

private struct RuntimeSeed: Encodable {
    let pageID: String
    let title: String
    let document: ProseMirrorDocument
}

private struct RuntimeLocalChange: Encodable {
    let after: RuntimeHistorySnapshot
    let edit: NativeEditorCRDTEditDetails
}

private struct RuntimeHistorySnapshot: Encodable {
    let title: String
    let document: ProseMirrorDocument

    init(snapshot: NativeEditorHistorySnapshot) {
        title = snapshot.title
        document = snapshot.document.proseMirrorDocument
    }
}
