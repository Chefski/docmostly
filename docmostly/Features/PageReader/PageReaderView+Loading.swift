import SwiftUI

extension PageReaderView {
    /// Loads the page again in the view's own load task, so switching pages also cancels a retry.
    func retry() {
        loadAttempt += 1
    }

    func loadNativePage() async {
        let requestedPageID = pageID
        let requestedInitialTitle = initialTitle
        let outgoingEditorViewModel = editorViewModel
        var didRequestOutgoingPersistence = false

        let outcome = await PageReaderPageSwitchHandoff.perform(
            requiresInitialOutgoingFlush: outgoingEditorViewModel != nil,
            hasOutgoingChanges: {
                guard let outgoingEditorViewModel else { return false }
                return outgoingEditorViewModel.hasOutgoingChangesRequiringPersistence
            },
            flushOutgoing: {
                guard
                    let outgoingEditorViewModel,
                    let attachedEditorViewModel = self.editorViewModel,
                    attachedEditorViewModel === outgoingEditorViewModel
                else {
                    return .failed
                }

                if didRequestOutgoingPersistence == false {
                    autosaveInlineEdits()
                    didRequestOutgoingPersistence = true
                }
                let didFinishPersistence = await outgoingEditorViewModel.autosaveCoordinator
                    .waitForCurrentPersistence(timeout: .seconds(2))
                guard Task.isCancelled == false else { return .retry }
                guard didFinishPersistence else { return .retry }

                didRequestOutgoingPersistence = false
                return outgoingEditorViewModel.saveErrorMessage == nil ? .completed : .failed
            },
            detachOutgoing: {
                if let outgoingEditorViewModel {
                    guard
                        let attachedEditorViewModel = self.editorViewModel,
                        attachedEditorViewModel === outgoingEditorViewModel
                    else {
                        return false
                    }
                } else {
                    guard self.editorViewModel == nil else { return false }
                }

                editorFocusedField = nil
                realtimePageID = nil
                editorViewModel = nil
                if outgoingEditorViewModel?.isPage(requestedPageID) != true {
                    viewModel.showCompanions(of: requestedPageID)
                }
                return true
            },
            loadIncoming: {
                await loadNativePage(
                    requestedPageID: requestedPageID,
                    initialTitle: requestedInitialTitle
                )
            }
        )

        if outcome == .outgoingFlushFailed,
           Task.isCancelled == false,
           let outgoingEditorViewModel,
           let attachedEditorViewModel = self.editorViewModel,
           attachedEditorViewModel === outgoingEditorViewModel {
            pageActionErrorMessage = outgoingEditorViewModel.saveErrorMessage ??
                "Could not finish saving this page. The page switch was paused to keep your edits safe."
        }
    }

    private func loadNativePage(requestedPageID: String, initialTitle: String?) async {
        guard let editorViewModel = await PageReaderPageLoad.editor(
            pageID: requestedPageID,
            initialTitle: initialTitle,
            appState: appState
        ) else { return }

        if editorViewModel.errorMessage == nil {
            await finishNativePageLoad(editorViewModel)
        } else {
            self.editorViewModel = editorViewModel
        }
    }

    private func finishNativePageLoad(_ editorViewModel: NativeRichEditorViewModel) async {
        viewModel.showCompanions(of: editorViewModel.currentPageID)
        async let loadCompanions: Void = viewModel.loadCompanions(
            pageID: editorViewModel.currentPageID,
            appState: appState
        )

        await NativeEditorCRDTDocumentEngineAttachment.attachIfAvailable(
            to: editorViewModel,
            appState: appState
        )
        guard Task.isCancelled == false else {
            await loadCompanions
            return
        }

        self.editorViewModel = editorViewModel
        if let currentSpaceID = editorViewModel.currentSpaceID {
            pageLoaded(editorViewModel.currentPageSlugID, currentSpaceID, editorViewModel.title)
        }
        if editorViewModel.canEdit == false {
            readerMode = .read
        }
        if focusesEditorOnLoad, editorViewModel.canEdit {
            await Task.yield()
            editorFocusedField = .title
            editorViewModel.focusTitle()
        }

        realtimePageID = editorViewModel.currentPageID
        await loadCompanions
    }
}
