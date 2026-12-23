import SwiftUI

extension PageReaderView {
    func autosaveInlineEdits(reloadsCompanions: Bool = false) {
        guard let editorViewModel else { return }
        guard editorViewModel.isDirty || editorViewModel.isSaving else { return }

        editorViewModel.autosaveCoordinator.flush(
            PageReaderSaveOperation.make(
                editorViewModel: editorViewModel,
                appState: appState,
                reloading: reloadsCompanions ? viewModel : nil
            )
        )
    }

    func scheduleInlineAutosave() {
        guard let editorViewModel, editorViewModel.canEdit else { return }
        guard editorViewModel.isLoading == false, editorViewModel.isDirty else { return }

        editorViewModel.autosaveCoordinator.schedule(
            PageReaderSaveOperation.make(editorViewModel: editorViewModel, appState: appState)
        )
    }
}
