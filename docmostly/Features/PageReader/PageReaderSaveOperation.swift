import Foundation

@MainActor
enum PageReaderSaveOperation {
    /// Saves the page in `editorViewModel`.
    ///
    /// A page switch waits for this operation, so it must only do what keeps edits safe. Companions reload after it
    /// has ended, and only if their page is still on screen.
    static func make(
        editorViewModel: NativeRichEditorViewModel,
        appState: AppState,
        reloading companionViewModel: PageReaderViewModel? = nil
    ) -> NativeEditorAutosaveCoordinator.Operation {
        { [editorViewModel, appState, weak companionViewModel] in
            let didSave: Bool
            if editorViewModel.canEdit, editorViewModel.isDirty || editorViewModel.isSaving {
                didSave = await editorViewModel.save(appState: appState)
            } else if editorViewModel.canEdit == false, editorViewModel.isDirty {
                didSave = await editorViewModel.persistRetainedReadOnlyDraft(appState: appState)
            } else {
                didSave = true
            }

            guard didSave, let companionViewModel else { return }
            Task {
                await companionViewModel.loadCompanions(pageID: editorViewModel.currentPageID, appState: appState)
            }
        }
    }
}
