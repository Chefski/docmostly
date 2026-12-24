import Foundation

extension NativeRichEditorViewModel {
    func resetEditingHistory() {
        endTypingRun()
        undoStack.removeAll()
        redoStack.removeAll()
        lastKnownSnapshot = makeHistorySnapshot()
        updateHistoryAvailability()
    }

    func applyServerHistorySnapshot(title: String, document: ProseMirrorDocument) {
        guard canEdit else { return }

        isApplyingHistory = true
        self.title = title
        self.document = NativeEditorDocument(proseMirrorDocument: document)
        clearAuthoringState()
        isApplyingHistory = false
        resetEditingHistory()
        recalculateDirty()
        recordLocalEditForAutosave()
        notifyLocalAwarenessChanged()
    }

    func restoreEditingSnapshot(_ snapshot: NativeEditorHistorySnapshot) {
        applyHistorySnapshot(snapshot)
    }

    func handleDocumentChanged() {
        guard canEdit else {
            restoreRetainedReadOnlyDraft()
            return
        }

        commitExternalChange(applyingInputRules: true)
        notifyLocalAwarenessChanged()
    }

    func handleTitleChanged() {
        guard canEdit else {
            restoreRetainedReadOnlyDraft()
            return
        }

        commitExternalChange(applyingInputRules: false)
        notifyLocalAwarenessChanged()
    }

    func undo() {
        guard canEdit else { return }
        guard let previousSnapshot = undoStack.popLast() else { return }
        let currentSnapshot = makeHistorySnapshot()
        redoStack.append(currentSnapshot)
        applyHistorySnapshot(previousSnapshot)
        queueCRDTLocalChange(before: currentSnapshot, after: previousSnapshot)
        recordLocalEditForAutosave()
    }

    func redo() {
        guard canEdit else { return }
        guard let nextSnapshot = redoStack.popLast() else { return }
        let currentSnapshot = makeHistorySnapshot()
        undoStack.append(currentSnapshot)
        applyHistorySnapshot(nextSnapshot)
        queueCRDTLocalChange(before: currentSnapshot, after: nextSnapshot)
        recordLocalEditForAutosave()
    }

    func performUndoableEdit(_ edit: () -> Void) {
        guard canEdit else { return }

        typingUndoGroup = nil
        let before = makeHistorySnapshot()
        batchDocumentChanges(edit)
        let after = makeHistorySnapshot()
        guard after != before else { return }

        appendUndoSnapshot(before)
        redoStack.removeAll()
        lastKnownSnapshot = after
        updateHistoryAvailability()
        recalculateDirty()
        queueCRDTLocalChange(before: before, after: after)
        recordLocalEditForAutosave()
        notifyLocalAwarenessChanged()
    }

    /// Runs several document writes as one change, so state derived from `document` is rebuilt once instead of once per
    /// write. Search matches and the presence projection are out of date until `changes` returns.
    func batchDocumentChanges(_ changes: () -> Void) {
        documentBatchDepth += 1
        changes()
        documentBatchDepth -= 1

        guard documentBatchDepth == 0, hasStaleDerivedDocumentState else { return }
        refreshDerivedDocumentState()
    }

    func refreshDerivedDocumentState() {
        guard documentBatchDepth == 0 else {
            hasStaleDerivedDocumentState = true
            return
        }
        hasStaleDerivedDocumentState = false
        rebuildRemotePresenceProjection()
        refreshSearchMatches()
    }

    /// The next edit starts a new undo step, and no longer continues a block shortcut.
    func endTypingRun() {
        typingUndoGroup = nil
        consumedShortcutPrefix = nil
    }

    func makeHistorySnapshot() -> NativeEditorHistorySnapshot {
        NativeEditorHistorySnapshot(
            title: title,
            document: document,
            activeBlockID: activeBlockID,
            selectedBlockID: selectedBlockID,
            visibleBlockControlsID: visibleBlockControlsID,
            isTitleFocused: isTitleFocused
        )
    }

    private func commitExternalChange(applyingInputRules: Bool) {
        guard isApplyingHistory == false else { return }

        guard let before = lastKnownSnapshot else {
            lastKnownSnapshot = makeHistorySnapshot()
            isDirty = true
            recordLocalEditForAutosave()
            return
        }

        let didApplyInputRule = applyingInputRules && applyInputRules(since: before.document)
        let after = makeHistorySnapshot()
        guard after != before else {
            recalculateDirty()
            return
        }

        let typedBlockID = didApplyInputRule ? nil : Self.typedBlockID(from: before, to: after)
        if continueTypingUndoGroup(in: typedBlockID) == false {
            appendUndoSnapshot(Self.undoSnapshot(from: before, to: after, typedIn: typedBlockID))
        }
        redoStack.removeAll()
        lastKnownSnapshot = after
        updateHistoryAvailability()
        isDirty = true
        queueCRDTLocalChange(before: before, after: after, typedBlockID: typedBlockID)
        recordLocalEditForAutosave()
    }

    /// Records typing in `blockID` and returns whether the newest undo step already covers it.
    private func continueTypingUndoGroup(in blockID: UUID?) -> Bool {
        guard let blockID else {
            typingUndoGroup = nil
            return false
        }

        let instant = now()
        let continuesGroup = typingUndoGroup?.includes(editTo: blockID, at: instant) == true &&
            undoStack.isEmpty == false
        typingUndoGroup = NativeEditorTypingUndoGroup(blockID: blockID, lastEditAt: instant)
        return continuesGroup
    }

    /// The active block, when its text is the only thing that changed.
    private static func typedBlockID(
        from before: NativeEditorHistorySnapshot,
        to after: NativeEditorHistorySnapshot
    ) -> UUID? {
        guard
            before.title == after.title,
            before.document.blocks.count == after.document.blocks.count,
            let index = after.document.blocks.firstIndex(where: { $0.id == after.activeBlockID })
        else {
            return nil
        }

        var expectedDocument = before.document
        expectedDocument.blocks[index].text = after.document.blocks[index].text
        return expectedDocument == after.document ? after.activeBlockID : nil
    }

    /// Undoing a run of typing returns to the block it was typed in, with the caret where the typing started.
    private static func undoSnapshot(
        from before: NativeEditorHistorySnapshot,
        to after: NativeEditorHistorySnapshot,
        typedIn blockID: UUID?
    ) -> NativeEditorHistorySnapshot {
        guard
            let index = before.document.blocks.firstIndex(where: { $0.id == blockID }),
            after.document.blocks.indices.contains(index),
            let delta = NativeEditorTextDelta(
                previousText: String(before.document.blocks[index].text.characters),
                updatedText: String(after.document.blocks[index].text.characters)
            )
        else {
            return before
        }

        // Comparing the texts cannot tell which "t" is new in "tthree". The caret can.
        let typedBlock = after.document.blocks[index]
        var caret = delta.replacedCharacterRange.upperBound
        if delta.replacedCharacterRange.isEmpty,
           let typedCaret = NativeEditorCharacterRange.characterRange(
               for: typedBlock.selection,
               in: typedBlock.text
           )?.upperBound,
           typedCaret >= delta.replacement.count {
            caret = typedCaret - delta.replacement.count
        }

        var snapshot = before
        snapshot.document.blocks[index].selection = NativeEditorCharacterRange.attributedSelection(
            for: caret..<caret,
            in: snapshot.document.blocks[index].text
        )
        snapshot.activeBlockID = after.activeBlockID
        snapshot.selectedBlockID = after.selectedBlockID
        snapshot.visibleBlockControlsID = after.visibleBlockControlsID
        snapshot.isTitleFocused = after.isTitleFocused
        return snapshot
    }

    private func appendUndoSnapshot(_ snapshot: NativeEditorHistorySnapshot) {
        if undoStack.last != snapshot {
            undoStack.append(snapshot)
        }

        if undoStack.count > 100 {
            undoStack.removeFirst(undoStack.count - 100)
        }
    }

    private func applyHistorySnapshot(_ snapshot: NativeEditorHistorySnapshot) {
        endTypingRun()
        textRestorationToken &+= 1
        isApplyingHistory = true
        title = snapshot.title
        document = snapshot.document
        activeBlockID = snapshot.activeBlockID
        selectedBlockID = snapshot.selectedBlockID
        visibleBlockControlsID = snapshot.visibleBlockControlsID
        isTitleFocused = snapshot.isTitleFocused
        isApplyingHistory = false
        lastKnownSnapshot = snapshot
        updateHistoryAvailability()
        recalculateDirty()
        notifyLocalAwarenessChanged()
    }

    private func updateHistoryAvailability() {
        canUndo = undoStack.isEmpty == false
        canRedo = redoStack.isEmpty == false
    }

    private func recordLocalEditForAutosave() {
        localEditRevision += 1
        hasDurablyPersistedLocalCRDTDraft = false
    }

    func recordCRDTProjectionReadyForAutosave() {
        recordLocalEditForAutosave()
    }

    private func restoreRetainedReadOnlyDraft() {
        guard isApplyingHistory == false else { return }

        endTypingRun()
        let retainedSnapshot = retainedReadOnlyDraftSnapshot
        title = retainedSnapshot?.title ?? lastSavedTitle
        document = retainedSnapshot?.document ?? lastSavedDocument
        clearAuthoringState()
        lastKnownSnapshot = makeHistorySnapshot()
        recalculateDirty()
        updateHistoryAvailability()
    }

    func waitForPendingCRDTLocalChange() async throws {
        try await crdtLocalChangeTask?.value
    }

    func waitForStableCRDTLocalChangeBarrier() async throws {
        var stableGeneration = crdtOperationGeneration

        while Task.isCancelled == false {
            try await crdtLocalChangeTask?.value

            guard stableGeneration != crdtOperationGeneration else { return }
            stableGeneration = crdtOperationGeneration
        }
        throw CancellationError()
    }

    func enqueueCRDTSnapshotFlush(
        title: String,
        document: NativeEditorDocument
    ) -> Task<NativeEditorCRDTSaveResult, any Error>? {
        guard canEdit else { return nil }
        guard isCRDTEngineReadyForLocalChanges else { return nil }
        guard let crdtSyncCoordinator else { return nil }

        crdtOperationGeneration += 1
        let previousTask = crdtLocalChangeTask
        let revision = localEditRevision
        let sourceID = crdtSessionAttachmentID
        let flushTask = Task { [weak self, crdtSyncCoordinator, previousTask] in
            do {
                try await previousTask?.value
            } catch is CancellationError {
                try Task.checkCancellation()
            } catch {
                // A full snapshot flush can repair a failed predecessor in the local chain.
            }
            try Task.checkCancellation()
            do {
                let result = try await crdtSyncCoordinator.flushPendingLocalChanges(
                    title: title,
                    document: document,
                    from: sourceID
                )
                self?.markLocalEditsIntegrated(through: revision)
                return result
            } catch {
                self?.stopEditingIfUnsupported(error)
                throw error
            }
        }
        crdtLocalChangeTask = Task { [flushTask] in
            _ = try await flushTask.value
        }
        return flushTask
    }

    private func queueCRDTLocalChange(
        before: NativeEditorHistorySnapshot,
        after: NativeEditorHistorySnapshot,
        typedBlockID: UUID? = nil
    ) {
        guard canEdit else { return }
        guard isCRDTEngineReadyForLocalChanges else { return }
        guard pendingRemoteCRDTSnapshot == nil else { return }
        guard let crdtSyncCoordinator else { return }

        crdtOperationGeneration += 1
        let previousTask = crdtLocalChangeTask
        // Callers record the edit right after queueing it.
        let revision = localEditRevision + 1
        let change = NativeEditorCRDTLocalChange(before: before, after: after, typedBlockID: typedBlockID)
        crdtLocalChangeTask = Task { [weak self, crdtSyncCoordinator, change, previousTask] in
            do {
                try await previousTask?.value
            } catch is CancellationError {
                try Task.checkCancellation()
            } catch {
                // The latest full snapshot can repair a failed predecessor in the local chain.
            }
            try Task.checkCancellation()
            guard let self, self.pendingRemoteCRDTSnapshot == nil else { return }

            do {
                try await crdtSyncCoordinator.integrateLocalChange(change, from: crdtSessionAttachmentID)
                markLocalEditsIntegrated(through: revision)
                await moveRemoteCursorsAfterLocalEdit()
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                realtimeStatus = .failed(error.localizedDescription)
                stopEditingIfUnsupported(error)
                throw error
            }
        }
    }

    func publishKeptLocalDraft(
        over snapshot: NativeEditorCRDTDocumentSnapshot,
        remoteTitle: String
    ) {
        let remoteSnapshot = NativeEditorHistorySnapshot(
            title: remoteTitle,
            document: snapshot.document,
            activeBlockID: nil,
            selectedBlockID: nil,
            visibleBlockControlsID: nil,
            isTitleFocused: false
        )
        let localSnapshot = makeHistorySnapshot()
        queueCRDTLocalChange(before: remoteSnapshot, after: localSnapshot)
        recordLocalEditForAutosave()
        notifyLocalAwarenessChanged()
    }
}
