import Foundation

@MainActor
enum PageReaderPageLoad {
    /// Identifies one load of a page. A retry is a new attempt, so SwiftUI cancels the load it replaces.
    nonisolated struct TaskKey: Hashable, Sendable {
        let pageID: String
        let attempt: Int
    }

    /// Loads a page into a new editor, trying once more if the request was interrupted.
    ///
    /// Returns nil when the task was cancelled, because the reader has moved on to another page by then. An editor
    /// that could not load its page has an error message.
    static func editor(
        pageID: String,
        initialTitle: String?,
        appState: AppState
    ) async -> NativeRichEditorViewModel? {
        for attempt in 0..<2 {
            let editorViewModel = NativeRichEditorViewModel(pageID: pageID, initialTitle: initialTitle ?? "")
            let didLoadPage = await editorViewModel.load(appState: appState)
            guard Task.isCancelled == false else { return nil }

            if didLoadPage || editorViewModel.errorMessage != nil {
                return editorViewModel
            }
            guard attempt == 0 else {
                editorViewModel.errorMessage = "Page loading was interrupted."
                return editorViewModel
            }

            do {
                try await Task.sleep(for: .milliseconds(250))
            } catch {
                return nil
            }
        }
        return nil
    }
}

extension NativeRichEditorViewModel {
    /// Whether this editor holds the page with the given ID or slug.
    func isPage(_ idOrSlugID: String) -> Bool {
        [pageID, currentPageID, currentPageSlugID].contains(idOrSlugID)
    }
}
