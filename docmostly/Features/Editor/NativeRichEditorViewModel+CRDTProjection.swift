import Foundation

extension NativeRichEditorViewModel {
    /// Whether the user has typed something the shared document does not hold yet.
    var hasUnintegratedLocalEdits: Bool {
        integratedLocalEditRevision < localEditRevision || hasUnrecordedLocalEdit
    }

    /// Whether showing a newer page now would overwrite the user's typing. A page that is read-only,
    /// still waiting for its shared state or in conflict cannot integrate edits, and handles
    /// snapshots in its own way.
    var isHoldingBackRemoteUpdates: Bool {
        canIntegrateLocalEdits && hasUnintegratedLocalEdits
    }

    private var canIntegrateLocalEdits: Bool {
        canEdit && isCRDTEngineReadyForLocalChanges && pendingRemoteCRDTSnapshot == nil
    }

    /// The text view writes to `document` directly. `handleDocumentChanged` only runs on the next
    /// view update.
    private var hasUnrecordedLocalEdit: Bool {
        guard canEdit, let lastKnownSnapshot else { return false }
        return title != lastKnownSnapshot.title || document != lastKnownSnapshot.document
    }

    func markLocalEditsIntegrated(through revision: UInt) {
        integratedLocalEditRevision = max(integratedLocalEditRevision, min(revision, localEditRevision))
    }

    func integrateLocalEditsBeforeRemoteUpdate() async throws {
        if canIntegrateLocalEdits, hasUnrecordedLocalEdit {
            handleDocumentChanged()
        }
        do {
            try await waitForStableCRDTLocalChangeBarrier()
        } catch let error as CancellationError {
            throw error
        } catch {
            // The full flush below retries what the failed change was carrying.
        }
        // Also covers edits that only autosave would have sent, such as a restored page version.
        if isHoldingBackRemoteUpdates, hasUnrecordedLocalEdit == false {
            _ = enqueueCRDTSnapshotFlush(title: title, document: document)
            try await waitForStableCRDTLocalChangeBarrier()
        }
    }

    /// Collaborators' cursors are anchored to the text, so typing in front of one moves it.
    func moveRemoteCursorsAfterLocalEdit() async {
        guard remoteCursors.isEmpty == false else { return }
        await refreshResolvedRemoteCursors()
    }

    /// Shows a snapshot that holds changes from somewhere other than this editor. The session only
    /// calls this while `isHoldingBackRemoteUpdates` is false.
    func projectCRDTDocumentSnapshot(_ snapshot: NativeEditorCRDTDocumentSnapshot) {
        // Keep showing the edit that was turned down until it is safely stored as a draft.
        guard unsupportedContent?.isRefusedEdit != true else { return }
        if isCRDTEngineReadyForLocalChanges, snapshot.changesDocument == false {
            updateUnsupportedContent(from: snapshot)
            return
        }
        applyCRDTDocumentSnapshot(snapshot)
    }

    /// For the snapshot stream. A session has already shown its snapshots to this editor, in step
    /// with the user's edits, so applying them a second time could only be late.
    func applyStreamedCRDTDocumentSnapshot(_ snapshot: NativeEditorCRDTDocumentSnapshot) {
        guard documentSession == nil else { return }
        applyCRDTDocumentSnapshot(snapshot)
    }

    func updateUnsupportedContent(from snapshot: NativeEditorCRDTDocumentSnapshot?) {
        guard let snapshot, unsupportedContent?.isRefusedEdit != true else { return }
        let content = snapshot.unsupportedContent.isEmpty
            ? nil
            : NativeEditorUnsupportedContent(names: snapshot.unsupportedContent)
        guard unsupportedContent != content else { return }
        unsupportedContent = content
        updateEditAccess()
    }

    func stopEditingIfUnsupported(_ error: any Error) {
        guard case NativeEditorJSCRDTEngineError.unsupportedContent(let names) = error else { return }
        stopEditingUnsupportedContent(names)
    }

    /// Stays in effect until the page is opened again: this editor no longer shows what the shared
    /// document holds, so nothing it sends could be trusted.
    func stopEditingUnsupportedContent(_ names: [String]) {
        unsupportedContent = NativeEditorUnsupportedContent(names: names, isRefusedEdit: true)
        updateEditAccess()
    }
}
