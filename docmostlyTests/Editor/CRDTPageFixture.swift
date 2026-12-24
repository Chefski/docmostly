import Foundation
import SwiftData
@testable import docmostly

/// One page opened the way the app opens it, with the shipped runtime and an in-memory store.
@MainActor
struct CRDTPageFixture {
    let shared: SharedCRDTPage
    let factory: InterceptingCRDTEngineFactory
    let peer: DocumentLocalPersistencePeer
    let registry: DocumentSessionRegistry
    let key = DocumentStoreKey(
        serverBaseURL: "https://docs.example.com",
        userID: "user-1",
        workspaceID: "workspace-1",
        pageID: "page-1"
    )

    init(paragraphs: [String]) throws {
        shared = try SharedCRDTPage(paragraphs: paragraphs)
        factory = InterceptingCRDTEngineFactory(
            base: NativeEditorJSCRDTEngineFactory(runtimeSource: try NativeEditorJSCRDTRuntimeSource.bundled())
        )
        peer = DocumentLocalPersistencePeer(
            modelContainer: DocmostlyModelContainer.make(isStoredInMemoryOnly: true)
        )
        registry = DocumentSessionRegistry(localPeer: peer, engineFactory: factory)
    }

    func session() async throws -> DocumentSession {
        try await registry.session(for: key, title: "Page", document: NativeEditorDocument())
    }

    /// An editor attached to the page's session, after receiving what the server has.
    func openEditor() async throws -> NativeRichEditorViewModel {
        let session = try await session()
        let viewModel = NativeRichEditorViewModel(pageID: key.pageID, initialTitle: "Page")
        viewModel.configureDocumentSession(session, restoredLocalState: session.restoredLocalState)
        if session.restoredLocalState == false {
            try await receive(shared.state)
        }
        return viewModel
    }

    func receive(_ update: Data) async throws {
        _ = try await session().syncCoordinator?.receive(.update(update))
    }

    /// Hands the server every edit this device has stored but not had confirmed.
    func sendPendingUpdates() async throws {
        try shared.apply(try await peer.pendingLocalUpdates(key).map(\.payload))
    }
}

extension NativeRichEditorViewModel {
    var blockTexts: [String] {
        document.blocks.map { String($0.text.characters) }
    }

    /// What the text view does for a keystroke: write the text, then report it on the next update.
    func type(_ text: String, inBlock index: Int) {
        document.blocks[index].text = AttributedString(text)
        handleDocumentChanged()
    }

    /// The same, with the caret where the text view leaves it. A text view only edits the active block.
    func type(_ text: String, caret: Int, inBlock index: Int) {
        focus(blockID: document.blocks[index].id)
        document.blocks[index] = NativeEditorTextBlockMutation.updating(
            document.blocks[index],
            authoritativeText: AttributedString(text),
            characterSelection: caret..<caret
        )
        handleDocumentChanged()
    }
}

/// Lets a test act at a chosen point inside the session's work on an update.
@MainActor
final class InterceptingCRDTEngineFactory: NativeEditorCRDTDocumentEngineFactory {
    private let base: any NativeEditorCRDTDocumentEngineFactory
    var willValidate: (@MainActor () -> Void)?

    init(base: any NativeEditorCRDTDocumentEngineFactory) {
        self.base = base
    }

    func makeDocumentEngine(
        pageID: String,
        title: String,
        document: NativeEditorDocument
    ) async throws -> any NativeEditorCRDTDocumentEngine {
        let engine = try await base.makeDocumentEngine(pageID: pageID, title: title, document: document)
        return InterceptingCRDTEngine(base: engine) { [weak self] in
            let action = self?.willValidate
            self?.willValidate = nil
            action?()
        }
    }
}

@MainActor
private final class InterceptingCRDTEngine: NativeEditorCRDTDocumentEngine {
    nonisolated let requiresInitialRemoteSnapshot = true
    private let base: any NativeEditorCRDTDocumentEngine
    private let willValidate: @MainActor () -> Void

    init(base: any NativeEditorCRDTDocumentEngine, willValidate: @escaping @MainActor () -> Void) {
        self.base = base
        self.willValidate = willValidate
    }

    func encodeStateVector() async throws -> Data { try await base.encodeStateVector() }

    func encodeStateAsUpdate(for stateVector: Data) async throws -> Data {
        try await base.encodeStateAsUpdate(for: stateVector)
    }

    func validateUpdate(_ update: Data) async throws {
        willValidate()
        try await base.validateUpdate(update)
    }

    func applyRemoteUpdate(_ update: Data) async throws { try await base.applyRemoteUpdate(update) }

    func applyRemoteUpdateCapturingSnapshot(_ update: Data) async throws -> NativeEditorCRDTDocumentSnapshot? {
        try await base.applyRemoteUpdateCapturingSnapshot(update)
    }

    func currentDocumentSnapshot() async throws -> NativeEditorCRDTDocumentSnapshot? {
        try await base.currentDocumentSnapshot()
    }

    func integrateLocalChangeForCommit(_ change: NativeEditorCRDTLocalChange) async throws -> [Data] {
        try await base.integrateLocalChangeForCommit(change)
    }

    func encodeLocalAwarenessCursor(
        for selection: NativeEditorLocalTextSelection
    ) async throws -> NativeEditorAwarenessCursor? {
        try await base.encodeLocalAwarenessCursor(for: selection)
    }

    func resolveRemoteCursor(
        _ cursor: NativeEditorRemoteCursor
    ) async throws -> NativeEditorResolvedRemoteCursor? {
        try await base.resolveRemoteCursor(cursor)
    }

    func flushPendingLocalChanges(
        title: String,
        document: NativeEditorDocument
    ) async throws -> NativeEditorCRDTSaveResult {
        try await base.flushPendingLocalChanges(title: title, document: document)
    }

    func flushPendingLocalChangesForCommit(
        title: String,
        document: NativeEditorDocument
    ) async throws -> NativeEditorCRDTCommittedSave {
        try await base.flushPendingLocalChangesForCommit(title: title, document: document)
    }
}
